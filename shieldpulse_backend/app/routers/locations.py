"""Zero-knowledge encrypted location sharing routes for Trusted Safety Circles.

Endpoints:
- PUT    /api/v1/circles/{circle_id}/location   (publish/upsert encrypted fix)
- GET    /api/v1/circles/{circle_id}/locations  (fetch circle ciphertext fixes)
- DELETE /api/v1/circles/{circle_id}/location   (stop sharing & delete ciphertext)
"""

from datetime import datetime, timezone
from typing import List

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.core.rate_limit import enforce_rate_limit, live_ping_rate_limiter
from app.core.realtime import realtime_hub
from app.core.safety_state import (
    SAFETY_TRIGGER_LOCATION_STOPPED,
    SAFETY_TRIGGER_LOCATION_UPDATED,
    resolve_safety_status_transition,
)
from app.db.session import get_db
from app.models.circle import Circle, CircleMember
from app.models.location import EncryptedCircleLocation
from app.models.user import User
from app.routers.auth import get_current_user
from app.schemas.location import (
    EncryptedLocationPacketResponse,
    EncryptedLocationPublishRequest,
)

locations_router = APIRouter(prefix="/circles", tags=["Encrypted Locations"])


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _require_active_circle_member(
    db: Session,
    circle_id: str,
    user_id: str,
    *,
    include_users: bool = False,
) -> tuple[Circle, CircleMember]:
    load_opt = (
        selectinload(Circle.members).selectinload(CircleMember.user)
        if include_users
        else selectinload(Circle.members)
    )
    circle = db.scalar(
        select(Circle)
        .options(load_opt)
        .where(Circle.id == circle_id)
    )
    if circle is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Safety circle not found.",
        )

    membership = next((m for m in circle.members if m.user_id == user_id), None)
    if membership is None or membership.status != "active":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only approved active circle members can access encrypted circle locations.",
        )
    return circle, membership


@locations_router.put(
    "/{circle_id}/location",
    response_model=EncryptedLocationPacketResponse,
    summary="Publish an AES-256-GCM encrypted location packet to a Trusted Safety Circle",
)
def publish_encrypted_location(
    circle_id: str,
    payload: EncryptedLocationPublishRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> EncryptedLocationPacketResponse:
    circle, membership = _require_active_circle_member(db, circle_id, current_user.id)

    if payload.key_version != circle.key_version:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"Circle key version mismatch (expected v{circle.key_version}, "
                f"received v{payload.key_version}). Sync your circle key before publishing."
            ),
        )

    now = _utc_now()
    existing = db.scalar(
        select(EncryptedCircleLocation).where(
            EncryptedCircleLocation.circle_id == circle_id,
            EncryptedCircleLocation.user_id == current_user.id,
        )
    )

    if existing is None:
        record = EncryptedCircleLocation(
            circle_id=circle_id,
            user_id=current_user.id,
            key_version=payload.key_version,
            algorithm=payload.algorithm,
            nonce_b64=payload.nonce,
            ciphertext_b64=payload.ciphertext,
            mac_b64=payload.mac,
            updated_at=now,
        )
        db.add(record)
    else:
        existing.key_version = payload.key_version
        existing.algorithm = payload.algorithm
        existing.nonce_b64 = payload.nonce
        existing.ciphertext_b64 = payload.ciphertext
        existing.mac_b64 = payload.mac
        existing.updated_at = now
        record = existing
        db.add(record)

    # SP-001: Location updates track telemetry strictly via EncryptedCircleLocation
    # and must NEVER alter or overwrite CircleMember.safety_status (e.g. emergency/attention).
    membership.safety_status = resolve_safety_status_transition(
        membership.safety_status,
        SAFETY_TRIGGER_LOCATION_UPDATED,
    )
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        existing_race = db.scalar(
            select(EncryptedCircleLocation).where(
                EncryptedCircleLocation.circle_id == circle_id,
                EncryptedCircleLocation.user_id == current_user.id,
            )
        )
        if existing_race is None:
            raise
        existing_race.key_version = payload.key_version
        existing_race.algorithm = payload.algorithm
        existing_race.nonce_b64 = payload.nonce
        existing_race.ciphertext_b64 = payload.ciphertext
        existing_race.mac_b64 = payload.mac
        existing_race.updated_at = now
        record = existing_race
        db.add(record)
        db.commit()
    db.refresh(record)

    response_model = EncryptedLocationPacketResponse(
        circle_id=record.circle_id,
        user_id=record.user_id,
        full_name=current_user.full_name,
        role=membership.role,
        key_version=record.key_version,
        algorithm=record.algorithm,
        nonce=record.nonce_b64,
        ciphertext=record.ciphertext_b64,
        mac=record.mac_b64,
        updated_at=_as_utc(record.updated_at),
    )

    active_member_ids = [
        m.user_id for m in circle.members if m.status == "active"
    ]
    realtime_hub.broadcast_from_sync(
        active_member_ids,
        {
            "type": "location.updated",
            "circle_id": circle_id,
            "user_id": current_user.id,
            "packet": response_model.model_dump(mode="json"),
        },
    )
    return response_model


@locations_router.get(
    "/{circle_id}/locations",
    response_model=List[EncryptedLocationPacketResponse],
    summary="Fetch opaque AES-256-GCM encrypted location packets for active circle members",
)
def get_circle_encrypted_locations(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[EncryptedLocationPacketResponse]:
    circle, _ = _require_active_circle_member(
        db, circle_id, current_user.id, include_users=True
    )

    active_by_user = {
        m.user_id: m for m in circle.members if m.status == "active"
    }
    records = list(
        db.scalars(
            select(EncryptedCircleLocation)
            .where(EncryptedCircleLocation.circle_id == circle_id)
            .order_by(EncryptedCircleLocation.updated_at.desc())
        )
    )

    responses: List[EncryptedLocationPacketResponse] = []
    for record in records:
        member = active_by_user.get(record.user_id)
        if member is None:
            continue
        responses.append(
            EncryptedLocationPacketResponse(
                circle_id=record.circle_id,
                user_id=record.user_id,
                full_name=member.user.full_name,
                role=member.role,
                key_version=record.key_version,
                algorithm=record.algorithm,
                nonce=record.nonce_b64,
                ciphertext=record.ciphertext_b64,
                mac=record.mac_b64,
                updated_at=_as_utc(record.updated_at),
            )
        )
    return responses


@locations_router.delete(
    "/{circle_id}/location",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Stop live location sharing and erase stored ciphertext packet",
)
def delete_encrypted_location(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    circle, membership = _require_active_circle_member(db, circle_id, current_user.id)

    existing = db.scalar(
        select(EncryptedCircleLocation).where(
            EncryptedCircleLocation.circle_id == circle_id,
            EncryptedCircleLocation.user_id == current_user.id,
        )
    )
    if existing is not None:
        db.delete(existing)

    # SP-001: Stopping location sharing clears the encrypted packet only and
    # must NEVER alter safety_status (cannot clear emergency/attention or declare safe).
    membership.safety_status = resolve_safety_status_transition(
        membership.safety_status,
        SAFETY_TRIGGER_LOCATION_STOPPED,
    )
    db.commit()

    active_member_ids = [
        m.user_id for m in circle.members if m.status == "active"
    ]
    realtime_hub.broadcast_from_sync(
        active_member_ids,
        {
            "type": "location.stopped",
            "circle_id": circle_id,
            "user_id": current_user.id,
        },
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@locations_router.post(
    "/{circle_id}/members/{target_user_id}/request-location",
    status_code=status.HTTP_202_ACCEPTED,
    summary="Request an immediate on-demand encrypted GPS update from a single active circle member",
)
def request_member_live_location(
    circle_id: str,
    target_user_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict[str, object]:
    circle, _ = _require_active_circle_member(db, circle_id, current_user.id)

    if target_user_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="You cannot send a live location ping to yourself.",
        )

    target_member = next(
        (m for m in circle.members if m.user_id == target_user_id and m.status == "active"),
        None,
    )
    if target_member is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Target member is not an active member of this circle.",
        )

    enforce_rate_limit(
        live_ping_rate_limiter,
        f"live_ping:{current_user.id}:{target_user_id}",
        detail="Please wait 10 seconds before requesting another live location refresh from this member.",
        bypass_in_test=False,
    )

    target_online = realtime_hub.is_user_online(target_user_id)
    target_sharing = bool(
        db.scalar(
            select(EncryptedCircleLocation.id).where(
                EncryptedCircleLocation.circle_id == circle_id,
                EncryptedCircleLocation.user_id == target_user_id,
            )
        )
    )

    if target_online:
        realtime_hub.broadcast_from_sync(
            [target_user_id],
            {
                "type": "location.ping_requested",
                "circle_id": circle_id,
                "requester_user_id": current_user.id,
                "requester_name": current_user.full_name,
                "requested_at": _utc_now().isoformat(),
            },
        )
    return {
        "status": "requested",
        "circle_id": circle_id,
        "target_user_id": target_user_id,
        "target_online": target_online,
        "target_sharing": target_sharing,
    }
