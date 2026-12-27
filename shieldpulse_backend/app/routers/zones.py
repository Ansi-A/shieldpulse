"""Zero-knowledge Encrypted Safe Zones & Encrypted Circle Alert routes.

Endpoints:
- POST   /api/v1/circles/{circle_id}/zones
- GET    /api/v1/circles/{circle_id}/zones
- DELETE /api/v1/circles/{circle_id}/zones/{zone_id}
- POST   /api/v1/circles/{circle_id}/alerts
- GET    /api/v1/circles/{circle_id}/alerts
"""

from datetime import datetime, timezone
from typing import List

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.core.realtime import realtime_hub
from app.db.session import get_db
from app.models.circle import Circle, CircleMember
from app.models.user import User
from app.models.zone import EncryptedCircleAlert, EncryptedCircleZone
from app.routers.auth import get_current_user
from app.schemas.zone import (
    EncryptedAlertPublishRequest,
    EncryptedAlertResponse,
    EncryptedZoneCreateRequest,
    EncryptedZoneResponse,
)

zones_router = APIRouter(prefix="/circles", tags=["Encrypted Zones & Alerts"])


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _require_active_member(
    db: Session,
    circle_id: str,
    user_id: str,
) -> tuple[Circle, CircleMember]:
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
    membership = next((m for m in circle.members if m.user_id == user_id), None)
    if membership is None or membership.status != "active":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only active circle members can manage encrypted safe zones or alerts.",
        )
    return circle, membership


@zones_router.post(
    "/{circle_id}/zones",
    response_model=EncryptedZoneResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create an AES-256-GCM encrypted Safe Zone boundary for a circle",
)
def create_encrypted_zone(
    circle_id: str,
    payload: EncryptedZoneCreateRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> EncryptedZoneResponse:
    circle, _ = _require_active_member(db, circle_id, current_user.id)

    existing_zone_count = len(
        list(
            db.scalars(
                select(EncryptedCircleZone.id).where(
                    EncryptedCircleZone.circle_id == circle_id
                )
            )
        )
    )
    if existing_zone_count >= 25:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Maximum 25 Safe Zones per circle reached. Delete an unused zone first.",
        )

    if payload.key_version != circle.key_version:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"Circle key version mismatch (expected v{circle.key_version}, "
                f"received v{payload.key_version}). Sync your circle key first."
            ),
        )

    now = _utc_now()
    record = EncryptedCircleZone(
        circle_id=circle_id,
        created_by_user_id=current_user.id,
        key_version=payload.key_version,
        algorithm=payload.algorithm,
        nonce_b64=payload.nonce,
        ciphertext_b64=payload.ciphertext,
        mac_b64=payload.mac,
        created_at=now,
        updated_at=now,
    )
    db.add(record)
    db.commit()
    db.refresh(record)

    response = EncryptedZoneResponse(
        id=record.id,
        circle_id=record.circle_id,
        created_by_user_id=record.created_by_user_id,
        created_by_name=current_user.full_name,
        key_version=record.key_version,
        algorithm=record.algorithm,
        nonce=record.nonce_b64,
        ciphertext=record.ciphertext_b64,
        mac=record.mac_b64,
        created_at=_as_utc(record.created_at),
        updated_at=_as_utc(record.updated_at),
    )

    active_ids = [m.user_id for m in circle.members if m.status == "active"]
    realtime_hub.broadcast_from_sync(
        active_ids,
        {
            "type": "zone.updated",
            "circle_id": circle_id,
            "zone_id": record.id,
        },
    )
    return response


@zones_router.get(
    "/{circle_id}/zones",
    response_model=List[EncryptedZoneResponse],
    summary="List opaque AES-256-GCM encrypted Safe Zones in a circle",
)
def list_encrypted_zones(
    circle_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[EncryptedZoneResponse]:
    circle, _ = _require_active_member(db, circle_id, current_user.id)
    users_by_id = {m.user_id: m.user.full_name for m in circle.members}

    records = list(
        db.scalars(
            select(EncryptedCircleZone)
            .where(EncryptedCircleZone.circle_id == circle_id)
            .order_by(EncryptedCircleZone.created_at.desc())
        )
    )
    return [
        EncryptedZoneResponse(
            id=r.id,
            circle_id=r.circle_id,
            created_by_user_id=r.created_by_user_id,
            created_by_name=users_by_id.get(r.created_by_user_id, "Circle Member"),
            key_version=r.key_version,
            algorithm=r.algorithm,
            nonce=r.nonce_b64,
            ciphertext=r.ciphertext_b64,
            mac=r.mac_b64,
            created_at=_as_utc(r.created_at),
            updated_at=_as_utc(r.updated_at),
        )
        for r in records
    ]


@zones_router.delete(
    "/{circle_id}/zones/{zone_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete an encrypted Safe Zone (creator or circle owner)",
)
def delete_encrypted_zone(
    circle_id: str,
    zone_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    circle, membership = _require_active_member(db, circle_id, current_user.id)

    zone = db.scalar(
        select(EncryptedCircleZone).where(
            EncryptedCircleZone.id == zone_id,
            EncryptedCircleZone.circle_id == circle_id,
        )
    )
    if zone is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Safe zone not found.",
        )

    if zone.created_by_user_id != current_user.id and membership.role != "owner":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the zone creator or circle owner can delete this safe zone.",
        )

    db.delete(zone)
    db.commit()

    active_ids = [m.user_id for m in circle.members if m.status == "active"]
    realtime_hub.broadcast_from_sync(
        active_ids,
        {
            "type": "zone.updated",
            "circle_id": circle_id,
            "zone_id": zone_id,
        },
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@zones_router.post(
    "/{circle_id}/alerts",
    response_model=EncryptedAlertResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Publish an AES-256-GCM encrypted notification alert for decrypt-then-trigger delivery",
)
def publish_encrypted_alert(
    circle_id: str,
    payload: EncryptedAlertPublishRequest,
    http_response: Response,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> EncryptedAlertResponse:
    circle, _ = _require_active_member(db, circle_id, current_user.id)

    # SP-008: Idempotent alert deduplication on offline retries.
    if payload.client_event_id:
        existing = db.scalar(
            select(EncryptedCircleAlert).where(
                EncryptedCircleAlert.sender_user_id == current_user.id,
                EncryptedCircleAlert.client_event_id == payload.client_event_id,
            )
        )
        if existing is not None:
            http_response.status_code = status.HTTP_200_OK
            return EncryptedAlertResponse(
                id=existing.id,
                circle_id=existing.circle_id,
                sender_user_id=existing.sender_user_id,
                sender_full_name=current_user.full_name,
                client_event_id=existing.client_event_id,
                key_version=existing.key_version,
                algorithm=existing.algorithm,
                nonce=existing.nonce_b64,
                ciphertext=existing.ciphertext_b64,
                mac=existing.mac_b64,
                created_at=_as_utc(existing.created_at),
            )

    if payload.key_version != circle.key_version:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"Circle key version mismatch (expected v{circle.key_version}, "
                f"received v{payload.key_version}). Sync your circle key first."
            ),
        )

    now = _utc_now()
    record = EncryptedCircleAlert(
        circle_id=circle_id,
        sender_user_id=current_user.id,
        client_event_id=payload.client_event_id,
        key_version=payload.key_version,
        algorithm=payload.algorithm,
        nonce_b64=payload.nonce,
        ciphertext_b64=payload.ciphertext,
        mac_b64=payload.mac,
        created_at=now,
    )
    db.add(record)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if payload.client_event_id:
            existing = db.scalar(
                select(EncryptedCircleAlert).where(
                    EncryptedCircleAlert.sender_user_id == current_user.id,
                    EncryptedCircleAlert.client_event_id == payload.client_event_id,
                )
            )
            if existing is not None:
                http_response.status_code = status.HTTP_200_OK
                return EncryptedAlertResponse(
                    id=existing.id,
                    circle_id=existing.circle_id,
                    sender_user_id=existing.sender_user_id,
                    sender_full_name=current_user.full_name,
                    client_event_id=existing.client_event_id,
                    key_version=existing.key_version,
                    algorithm=existing.algorithm,
                    nonce=existing.nonce_b64,
                    ciphertext=existing.ciphertext_b64,
                    mac=existing.mac_b64,
                    created_at=_as_utc(existing.created_at),
                )
        raise
    db.refresh(record)

    response = EncryptedAlertResponse(
        id=record.id,
        circle_id=record.circle_id,
        sender_user_id=record.sender_user_id,
        sender_full_name=current_user.full_name,
        client_event_id=record.client_event_id,
        key_version=record.key_version,
        algorithm=record.algorithm,
        nonce=record.nonce_b64,
        ciphertext=record.ciphertext_b64,
        mac=record.mac_b64,
        created_at=_as_utc(record.created_at),
    )

    active_ids = [m.user_id for m in circle.members if m.status == "active"]
    realtime_hub.broadcast_from_sync(
        active_ids,
        {
            "type": "alert.encrypted",
            "circle_id": circle_id,
            "alert": response.model_dump(mode="json"),
        },
    )
    return response


@zones_router.get(
    "/{circle_id}/alerts",
    response_model=List[EncryptedAlertResponse],
    summary="Fetch recent opaque AES-256-GCM encrypted alerts for a circle",
)
def list_encrypted_alerts(
    circle_id: str,
    limit: int = Query(default=30, ge=1, le=100),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[EncryptedAlertResponse]:
    circle, _ = _require_active_member(db, circle_id, current_user.id)
    users_by_id = {m.user_id: m.user.full_name for m in circle.members}

    records = list(
        db.scalars(
            select(EncryptedCircleAlert)
            .where(EncryptedCircleAlert.circle_id == circle_id)
            .order_by(EncryptedCircleAlert.created_at.desc())
            .limit(limit)
        )
    )
    return [
        EncryptedAlertResponse(
            id=r.id,
            circle_id=r.circle_id,
            client_event_id=r.client_event_id,
            sender_user_id=r.sender_user_id,
            sender_full_name=users_by_id.get(r.sender_user_id, "Circle Member"),
            key_version=r.key_version,
            algorithm=r.algorithm,
            nonce=r.nonce_b64,
            ciphertext=r.ciphertext_b64,
            mac=r.mac_b64,
            created_at=_as_utc(r.created_at),
        )
        for r in records
    ]
