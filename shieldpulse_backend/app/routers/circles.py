"""Trusted Safety Circles & Zero-Knowledge Key Exchange routes.

Endpoints:
- PUT    /api/v1/users/me/public-key
- POST   /api/v1/circles
- GET    /api/v1/circles
- GET    /api/v1/circles/{circle_id}
- POST   /api/v1/circles/join
- POST   /api/v1/circles/{circle_id}/invite/rotate
- POST   /api/v1/circles/{circle_id}/members/{member_id}/approve
- POST   /api/v1/circles/{circle_id}/members/{member_id}/reject
- DELETE /api/v1/circles/{circle_id}/members/{member_id}
- POST   /api/v1/circles/{circle_id}/leave
- DELETE /api/v1/circles/{circle_id}
"""

import base64
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone
from typing import List

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.core.rate_limit import (
    client_ip_from_request,
    enforce_rate_limit,
    join_rate_limiter,
)
from app.core.realtime import realtime_hub
from app.db.session import get_db
from app.models.circle import Circle, CircleMember
from app.models.location import EncryptedCircleLocation
from app.models.user import User
from app.routers.auth import get_current_user
from app.schemas.auth import UserResponse
from app.schemas.circle import (
    ApproveMemberRequest,
    CircleDetailResponse,
    CircleMemberResponse,
    CircleSummaryResponse,
    CreateCircleRequest,
    JoinCircleRequest,
    PublicKeyUpdateRequest,
    RotateCircleKeyRequest,
)

circles_router = APIRouter(prefix="/circles", tags=["Circles"])
keys_router = APIRouter(prefix="/users", tags=["Users"])

_INVITE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
_INVITE_TTL_HOURS = 72


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _generate_invite_code(db: Session) -> str:
    """Generate a unique, easy-to-type invite code like SP-8F4K-2M9Q."""
    for _ in range(12):
        part1 = "".join(secrets.choice(_INVITE_ALPHABET) for _ in range(4))
        part2 = "".join(secrets.choice(_INVITE_ALPHABET) for _ in range(4))
        code = f"SP-{part1}-{part2}"
        exists = db.scalar(select(Circle.id).where(Circle.invite_code == code))
        if exists is None:
            return code
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        detail="Unable to allocate a unique invite code. Please retry.",
    )


def _build_circle_summary(
    circle: Circle,
    membership: CircleMember,
) -> CircleSummaryResponse:
    active_count = sum(1 for m in circle.members if m.status == "active")
    pending_count = sum(1 for m in circle.members if m.status == "pending")
    is_active = membership.status == "active"
    owner_member = next((m for m in circle.members if m.user_id == circle.owner_id), None)
    owner_public_key = (
        owner_member.user.public_key_b64
        if owner_member is not None and owner_member.user is not None
        else None
    )

    return CircleSummaryResponse(
        id=circle.id,
        name=circle.name,
        description=circle.description,
        owner_id=circle.owner_id,
        owner_public_key_b64=owner_public_key if is_active else None,
        my_role=membership.role,
        my_status=membership.status,
        my_encrypted_key_envelope=membership.encrypted_key_envelope if is_active else None,
        key_version=circle.key_version,
        key_rotation_required=bool(circle.key_rotation_required) if is_active else False,
        invite_code=circle.invite_code if is_active else None,
        invite_expires_at=_as_utc(circle.invite_expires_at) if is_active else None,
        active_member_count=active_count,
        pending_member_count=pending_count,
        created_at=_as_utc(circle.created_at),
    )


def _build_circle_detail(
    db: Session,
    circle: Circle,
    membership: CircleMember,
) -> CircleDetailResponse:
    summary = _build_circle_summary(circle, membership)
    is_owner = membership.role == "owner" and membership.status == "active"
    is_active = membership.status == "active"

    # Location-sharing presence is tracked separately from safety_status via
    # EncryptedCircleLocation rows (zero-knowledge: no plaintext coordinates).
    location_timestamps_by_user: dict[str, datetime] = {}
    if is_active:
        location_rows = db.execute(
            select(
                EncryptedCircleLocation.user_id,
                EncryptedCircleLocation.updated_at,
            ).where(EncryptedCircleLocation.circle_id == circle.id)
        ).all()
        location_timestamps_by_user = {
            user_id: _as_utc(updated_at) for user_id, updated_at in location_rows
        }

    visible_members: List[CircleMemberResponse] = []
    sorted_members = sorted(
        circle.members,
        key=lambda m: (
            0 if m.role == "owner" else 1,
            0 if m.status == "active" else 1,
            m.joined_at,
        ),
    )
    for member in sorted_members:
        # Pending requesters can only see themselves until approved.
        if not is_active and member.user_id != membership.user_id:
            continue
        # Only circle owner sees other users' pending join requests.
        if member.status == "pending" and not is_owner and member.user_id != membership.user_id:
            continue

        user = member.user
        loc_updated_at = (
            location_timestamps_by_user.get(member.user_id)
            if is_active and member.status == "active"
            else None
        )
        visible_members.append(
            CircleMemberResponse(
                id=member.id,
                user_id=member.user_id,
                full_name=user.full_name,
                email=user.email,
                phone_number=user.phone_number if is_active else None,
                emergency_note=user.emergency_note if is_active else None,
                public_key_b64=user.public_key_b64,
                role=member.role,
                status=member.status,
                safety_status=member.safety_status,
                is_sharing_location=loc_updated_at is not None,
                location_updated_at=loc_updated_at,
                has_encrypted_key=bool(member.encrypted_key_envelope),
                joined_at=_as_utc(member.joined_at),
            )
        )

    return CircleDetailResponse(
        **summary.model_dump(),
        members=visible_members,
    )


def _load_circle_or_404(db: Session, circle_id: str) -> Circle:
    circle = db.scalar(
        select(Circle)
        .options(selectinload(Circle.members).selectinload(CircleMember.user))
        .where(Circle.id == circle_id)
    )
    if circle is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Safety circle not found.",
        )
    return circle


def _require_membership(circle: Circle, user_id: str) -> CircleMember:
    for member in circle.members:
        if member.user_id == user_id:
            return member
    raise HTTPException(
        status_code=status.HTTP_403_FORBIDDEN,
        detail="You are not a member of this safety circle.",
    )


def _require_owner(circle: Circle, user_id: str) -> CircleMember:
    membership = _require_membership(circle, user_id)
    if membership.role != "owner" or membership.status != "active":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the circle owner can perform this action.",
        )
    return membership


@keys_router.put(
    "/me/public-key",
    response_model=UserResponse,
    summary="Register or update the user's X25519 public key (public key only)",
)
def update_public_key(
    payload: PublicKeyUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> UserResponse:
    current_user.public_key_b64 = payload.public_key_b64
    current_user.updated_at = _utc_now()
    db.add(current_user)
    db.commit()
    db.refresh(current_user)
    return UserResponse.model_validate(current_user)


@circles_router.post(
    "",
    response_model=CircleDetailResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a Trusted Safety Circle with a client-encrypted key envelope",
)
def create_circle(
    payload: CreateCircleRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    if not current_user.public_key_b64:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Register your device X25519 public key before creating a circle.",
        )

    owned_count = len(
        list(db.scalars(select(Circle.id).where(Circle.owner_id == current_user.id)))
    )
    if owned_count >= 10:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Maximum 10 circles owned per account reached. Delete an unused circle first.",
        )

    now = _utc_now()
    circle = Circle(
        name=payload.name,
        description=payload.description,
        owner_id=current_user.id,
        invite_code=_generate_invite_code(db),
        invite_expires_at=now + timedelta(hours=_INVITE_TTL_HOURS),
        key_version=1,
    )
    owner_member = CircleMember(
        circle=circle,
        user_id=current_user.id,
        role="owner",
        status="active",
        encrypted_key_envelope=payload.encrypted_key_envelope,
        key_version=1,
        safety_status="offline",
    )
    db.add(circle)
    db.add(owner_member)
    db.commit()

    loaded = _load_circle_or_404(db, circle.id)
    membership = _require_membership(loaded, current_user.id)
    return _build_circle_detail(db, loaded, membership)


@circles_router.get(
    "",
    response_model=List[CircleSummaryResponse],
    summary="List Trusted Safety Circles for the authenticated user",
)
def list_circles(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[CircleSummaryResponse]:
    circle_ids = list(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == current_user.id
            )
        )
    )
    if not circle_ids:
        return []

    circles = list(
        db.scalars(
            select(Circle)
            .options(selectinload(Circle.members).selectinload(CircleMember.user))
            .where(Circle.id.in_(circle_ids))
            .order_by(Circle.created_at.desc())
        )
    )

    results: List[CircleSummaryResponse] = []
    for circle in circles:
        membership = _require_membership(circle, current_user.id)
        results.append(_build_circle_summary(circle, membership))
    return results


@circles_router.get(
    "/{circle_id}",
    response_model=CircleDetailResponse,
    summary="Retrieve full details and member roster of a Trusted Safety Circle",
)
def get_circle_detail(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    membership = _require_membership(circle, current_user.id)
    return _build_circle_detail(db, circle, membership)


@circles_router.post(
    "/join",
    response_model=CircleSummaryResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Request to join a Trusted Safety Circle using an invite code",
)
def join_circle_by_invite(
    payload: JoinCircleRequest,
    request: Request,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleSummaryResponse:
    enforce_rate_limit(
        join_rate_limiter,
        f"join:{client_ip_from_request(request)}:{current_user.id}",
        detail="Too many circle join attempts. Please wait a minute.",
    )
    if not current_user.public_key_b64:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Register your device X25519 public key before joining a circle.",
        )

    circle = db.scalar(
        select(Circle)
        .options(selectinload(Circle.members))
        .where(Circle.invite_code == payload.invite_code)
    )
    if circle is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Invalid invite code. Ask the circle owner to verify or regenerate it.",
        )

    if _as_utc(circle.invite_expires_at) < _utc_now():
        raise HTTPException(
            status_code=status.HTTP_410_GONE,
            detail="This invite code has expired. Ask the circle owner to generate a fresh code.",
        )

    for existing in circle.members:
        if existing.user_id == current_user.id:
            if existing.status == "active":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="You are already an active member of this circle.",
                )
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Your join request is already pending approval from the circle owner.",
            )

    owner_member = next(
        (m for m in circle.members if m.user_id == circle.owner_id and m.role == "owner"),
        None,
    )
    direct_approved = False
    if payload.direct_approval_proof is not None or payload.direct_approval_exp is not None:
        if (
            payload.direct_approval_proof is None
            or payload.direct_approval_exp is None
            or owner_member is None
            or not owner_member.encrypted_key_envelope
        ):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid face-to-face approval proof.",
            )
        now_ts = int(_utc_now().timestamp())
        # Allow up to 24h for offline-queued joins to reconnect while rejecting
        # expired or far-future forged timestamps.
        if (
            payload.direct_approval_exp < now_ts - 86400
            or payload.direct_approval_exp > now_ts + 86400
        ):
            raise HTTPException(
                status_code=status.HTTP_410_GONE,
                detail="This face-to-face approval QR has expired. Ask the owner to share a fresh QR.",
            )
        msg = (
            f"sp-f2f-v1:{circle.id}:{circle.invite_code}:"
            f"{circle.key_version}:{payload.direct_approval_exp}"
        ).encode("utf-8")
        expected_mac = hmac.new(
            owner_member.encrypted_key_envelope.encode("utf-8"),
            msg,
            hashlib.sha256,
        ).digest()
        expected_b64url = base64.urlsafe_b64encode(expected_mac).decode("ascii").rstrip("=")
        provided = payload.direct_approval_proof.strip().rstrip("=")
        if not hmac.compare_digest(expected_b64url, provided):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Face-to-face approval signature verification failed.",
            )
        direct_approved = True

    new_member = CircleMember(
        circle_id=circle.id,
        user_id=current_user.id,
        role="member",
        status="active" if direct_approved else "pending",
        encrypted_key_envelope=(
            payload.self_encrypted_key_envelope if direct_approved else None
        ),
        key_version=circle.key_version,
        safety_status="offline",
    )
    db.add(new_member)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Your join request is already pending or active in this circle.",
        )

    refreshed = _load_circle_or_404(db, circle.id)
    membership = _require_membership(refreshed, current_user.id)
    if direct_approved:
        active_ids = [
            m.user_id for m in refreshed.members if m.status == "active"
        ]
        realtime_hub.broadcast_from_sync(
            active_ids,
            {
                "type": "circle.member_approved",
                "circle_id": refreshed.id,
                "circle_name": refreshed.name,
                "member_id": new_member.id,
                "user_id": current_user.id,
                "member_name": current_user.full_name,
            },
        )
    else:
        realtime_hub.broadcast_from_sync(
            [refreshed.owner_id],
            {
                "type": "circle.join_requested",
                "circle_id": refreshed.id,
                "circle_name": refreshed.name,
                "member_id": new_member.id,
                "user_id": current_user.id,
                "requester_name": current_user.full_name,
                "requester_email": current_user.email,
            },
        )
    return _build_circle_summary(refreshed, membership)


@circles_router.post(
    "/{circle_id}/invite/rotate",
    response_model=CircleDetailResponse,
    summary="Rotate the circle's invite code (owner only)",
)
def rotate_invite_code(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    now = _utc_now()
    circle.invite_code = _generate_invite_code(db)
    circle.invite_expires_at = now + timedelta(hours=_INVITE_TTL_HOURS)
    circle.updated_at = now
    db.add(circle)
    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    realtime_hub.broadcast_from_sync(
        [m.user_id for m in refreshed.members if m.status == "active"],
        {"type": "circle.invite_rotated", "circle_id": circle_id},
    )
    return _build_circle_detail(db, refreshed, membership)


@circles_router.post(
    "/{circle_id}/members/{member_id}/approve",
    response_model=CircleDetailResponse,
    summary="Approve a pending member and store their client-encrypted circle key envelope",
)
def approve_member(
    circle_id: str,
    member_id: str,
    payload: ApproveMemberRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    target = next((m for m in circle.members if m.id == member_id), None)
    if target is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Circle membership request not found.",
        )
    if target.status == "active":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Member is already active in this circle.",
        )

    approved_user_id = target.user_id
    target.status = "active"
    target.encrypted_key_envelope = payload.encrypted_key_envelope
    target.key_version = circle.key_version
    target.updated_at = _utc_now()
    db.add(target)
    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    approved_name = target.user.full_name if target.user is not None else "Member"
    realtime_hub.broadcast_from_sync(
        [m.user_id for m in refreshed.members if m.status == "active"],
        {
            "type": "circle.member_approved",
            "circle_id": circle_id,
            "circle_name": refreshed.name,
            "user_id": approved_user_id,
            "member_name": approved_name,
            "key_version": refreshed.key_version,
        },
    )
    return _build_circle_detail(db, refreshed, membership)


@circles_router.post(
    "/{circle_id}/members/{member_id}/reject",
    response_model=CircleDetailResponse,
    summary="Reject and remove a pending join request (owner only)",
)
def reject_member(
    circle_id: str,
    member_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    target = next((m for m in circle.members if m.id == member_id), None)
    if target is None or target.status != "pending":
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Pending join request not found.",
        )

    rejected_user_id = target.user_id
    db.delete(target)
    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    realtime_hub.broadcast_from_sync(
        [refreshed.owner_id, rejected_user_id],
        {
            "type": "circle.member_rejected",
            "circle_id": circle_id,
            "user_id": rejected_user_id,
        },
    )
    return _build_circle_detail(db, refreshed, membership)


class TransferOwnershipRequest(BaseModel):
    new_owner_user_id: str = Field(..., min_length=1, max_length=64)


@circles_router.post(
    "/{circle_id}/transfer-ownership",
    response_model=CircleDetailResponse,
    summary="Transfer circle ownership to another active member so the owner can leave safely",
)
def transfer_circle_ownership(
    circle_id: str,
    payload: TransferOwnershipRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    owner_membership = _require_owner(circle, current_user.id)

    if payload.new_owner_user_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="You are already the owner of this circle.",
        )

    target = next(
        (
            m
            for m in circle.members
            if m.user_id == payload.new_owner_user_id and m.status == "active"
        ),
        None,
    )
    if target is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="New owner must be an active member of this circle.",
        )

    now = _utc_now()
    circle.owner_id = target.user_id
    circle.updated_at = now
    owner_membership.role = "member"
    owner_membership.updated_at = now
    target.role = "owner"
    target.updated_at = now
    db.add(circle)
    db.add(owner_membership)
    db.add(target)
    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    realtime_hub.broadcast_from_sync(
        [m.user_id for m in refreshed.members if m.status == "active"],
        {
            "type": "circle.ownership_transferred",
            "circle_id": circle_id,
            "new_owner_user_id": target.user_id,
        },
    )
    return _build_circle_detail(db, refreshed, membership)


@circles_router.delete(
    "/{circle_id}/members/{member_id}",
    response_model=CircleDetailResponse,
    summary="Remove a member from the circle (owner only)",
)
def remove_member(
    circle_id: str,
    member_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    target = next((m for m in circle.members if m.id == member_id), None)
    if target is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Circle member not found.",
        )
    if target.user_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Circle owner cannot remove themselves. Delete the circle instead.",
        )

    removed_user_id = target.user_id
    was_active_target = target.status == "active"
    db.delete(target)
    # QP-ADV-002 & QP-ADV-017: Persist durable key_rotation_required flag and
    # immediately rotate invite_code so removed members cannot rejoin-spam.
    if was_active_target:
        circle.key_rotation_required = True
    circle.invite_code = _generate_invite_code(db)
    circle.invite_expires_at = _utc_now() + timedelta(hours=72)
    circle.updated_at = _utc_now()
    db.add(circle)
    # SP-003: Remove any stored encrypted location packet for the removed member.
    removed_loc = db.scalar(
        select(EncryptedCircleLocation).where(
            EncryptedCircleLocation.circle_id == circle_id,
            EncryptedCircleLocation.user_id == removed_user_id,
        )
    )
    if removed_loc is not None:
        db.delete(removed_loc)
    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    active_ids = [m.user_id for m in refreshed.members if m.status == "active"]
    realtime_hub.broadcast_from_sync(
        active_ids + [removed_user_id],
        {
            "type": "circle.member_removed",
            "circle_id": circle_id,
            "user_id": removed_user_id,
        },
    )
    if removed_loc is not None:
        realtime_hub.broadcast_from_sync(
            active_ids,
            {
                "type": "location.stopped",
                "circle_id": circle_id,
                "user_id": removed_user_id,
            },
        )
    return _build_circle_detail(db, refreshed, membership)


@circles_router.post(
    "/{circle_id}/rotate-key",
    response_model=CircleDetailResponse,
    summary="Atomically rotate the circle's AES-256-GCM key for all remaining active members (owner only)",
)
def rotate_circle_key(
    circle_id: str,
    payload: RotateCircleKeyRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CircleDetailResponse:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    active_members = [m for m in circle.members if m.status == "active"]
    expected_user_ids = {m.user_id for m in active_members}
    provided_user_ids = set(payload.member_envelopes.keys())

    missing_ids = expected_user_ids - provided_user_ids
    extra_ids = provided_user_ids - expected_user_ids
    if missing_ids or extra_ids:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                "Key rotation must include sealed envelopes for every active member "
                "and no unauthorized users."
            ),
        )

    now = _utc_now()
    next_version = circle.key_version + 1
    circle.key_version = next_version
    circle.key_rotation_required = False
    circle.updated_at = now
    db.add(circle)

    for member in active_members:
        member.encrypted_key_envelope = payload.member_envelopes[member.user_id]
        member.key_version = next_version
        member.updated_at = now
        db.add(member)

    db.commit()

    refreshed = _load_circle_or_404(db, circle_id)
    membership = _require_membership(refreshed, current_user.id)
    realtime_hub.broadcast_from_sync(
        [m.user_id for m in refreshed.members if m.status == "active"],
        {
            "type": "circle.key_rotated",
            "circle_id": circle_id,
            "key_version": next_version,
        },
    )
    return _build_circle_detail(db, refreshed, membership)


@circles_router.post(
    "/{circle_id}/leave",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Leave a circle (non-owner members or pending requesters)",
)
def leave_circle(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    circle = _load_circle_or_404(db, circle_id)
    membership = _require_membership(circle, current_user.id)

    if membership.role == "owner":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Circle owners must delete the circle rather than leaving it.",
        )

    notify_ids = [
        m.user_id
        for m in circle.members
        if m.user_id != current_user.id and m.status == "active"
    ]
    was_active_member = membership.status == "active"
    db.delete(membership)
    # QP-ADV-002 & QP-ADV-017: Durably mark key rotation required and rotate
    # invite_code when an active member departs so rotation survives owner
    # disconnect or backend restart and departed members cannot rejoin with old code.
    if was_active_member:
        circle.key_rotation_required = True
        circle.invite_code = _generate_invite_code(db)
        circle.invite_expires_at = _utc_now() + timedelta(hours=72)
        circle.updated_at = _utc_now()
        db.add(circle)
    # SP-003: Remove departing user's encrypted location packet cleanly.
    departed_loc = db.scalar(
        select(EncryptedCircleLocation).where(
            EncryptedCircleLocation.circle_id == circle_id,
            EncryptedCircleLocation.user_id == current_user.id,
        )
    )
    if departed_loc is not None:
        db.delete(departed_loc)
    db.commit()
    realtime_hub.broadcast_from_sync(
        notify_ids,
        {
            "type": "circle.member_left",
            "circle_id": circle_id,
            "circle_name": circle.name,
            "user_id": current_user.id,
            "departed_name": current_user.full_name,
            "requires_key_rotation": was_active_member,
        },
    )
    if departed_loc is not None:
        realtime_hub.broadcast_from_sync(
            notify_ids,
            {
                "type": "location.stopped",
                "circle_id": circle_id,
                "user_id": current_user.id,
            },
        )
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@circles_router.delete(
    "/{circle_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a Trusted Safety Circle (owner only)",
)
def delete_circle(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    circle = _load_circle_or_404(db, circle_id)
    _require_owner(circle, current_user.id)

    notify_ids = [m.user_id for m in circle.members]
    # QP-ADV-010: Delete circle-scoped SafetyEvents before deleting the circle
    # so SQL ON DELETE SET NULL never widens private circle SOS into GLOBAL events.
    from app.models.safety import SafetyEvent

    scoped_events = list(
        db.scalars(select(SafetyEvent).where(SafetyEvent.circle_id == circle_id))
    )
    for scoped_ev in scoped_events:
        db.delete(scoped_ev)
    db.delete(circle)
    db.commit()
    realtime_hub.broadcast_from_sync(
        notify_ids,
        {"type": "circle.deleted", "circle_id": circle_id},
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)
