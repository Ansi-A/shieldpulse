"""Phase 4 Rule-Based Check-In & SOS Escalation routes.

Endpoints:
- POST /api/v1/safety/check-in
- POST /api/v1/safety/check-in/overdue
- POST /api/v1/safety/sos
- POST /api/v1/safety/sos/resolve
- GET  /api/v1/safety/events
"""

import logging
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Set

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.realtime import realtime_hub
from app.core.safety_state import (
    SAFETY_TRIGGER_CHECK_IN_OK,
    SAFETY_TRIGGER_CHECK_IN_OVERDUE,
    SAFETY_TRIGGER_CHECK_IN_STARTED,
    SAFETY_TRIGGER_SOS_RESOLVED,
    SAFETY_TRIGGER_SOS_TRIGGERED,
    resolve_safety_status_transition,
)
from app.db.session import get_db
from app.models.circle import CircleMember
from app.models.safety import (
    DeviceHeartbeat,
    SafetyEvent,
    SosAudioClue,
    SosRecipientReceipt,
)
from app.models.user import User
from app.routers.auth import get_current_user
from app.schemas.safety import (
    CheckInOverdueRequest,
    CheckInRequest,
    DeviceHeartbeatRequest,
    DeviceHeartbeatResponse,
    SafetyEventResponse,
    ShutdownGaspRequest,
    SosAcknowledgeRequest,
    SosAudioClueCreate,
    SosAudioClueResponse,
    SosRecipientReceiptResponse,
    SosResolveRequest,
    SosTriggerRequest,
)

safety_router = APIRouter(prefix="/safety", tags=["Safety & SOS"])
logger = logging.getLogger(__name__)

_EMERGENCY_EVENT_TYPES = (
    "sos_triggered",
    "device_shutdown_gasp",
    "deadman_forced_poweroff",
)
_MAX_ACTIVE_SOS_PER_USER = 5
_SOS_COOLDOWN_SECONDS = 16
_MAX_AUDIO_CLUES_PER_SOS = 3


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _as_utc(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _update_user_circle_statuses(
    db: Session,
    user_id: str,
    trigger: str,
    scoped_circle_id: str | None = None,
    event_timestamp: datetime | None = None,
) -> tuple[List[str], Set[str]]:
    """Transition the caller's safety_status across active circles according to
    deterministic safety-state rules and return (affected_circle_ids, recipients)."""
    query = select(CircleMember).where(
        CircleMember.user_id == user_id,
        CircleMember.status == "active",
    )
    if scoped_circle_id is not None:
        query = query.where(CircleMember.circle_id == scoped_circle_id)

    my_memberships = list(db.scalars(query))
    if scoped_circle_id is not None and not my_memberships:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not an active member of the selected safety circle.",
        )

    now = event_timestamp or _utc_now()
    circle_ids: List[str] = []
    for membership in my_memberships:
        next_status = resolve_safety_status_transition(
            membership.safety_status,
            trigger,
            current_updated_at=membership.updated_at,
            event_timestamp=event_timestamp,
        )
        if next_status != membership.safety_status:
            membership.safety_status = next_status
            membership.updated_at = now
            db.add(membership)
        circle_ids.append(membership.circle_id)

    recipients: Set[str] = {user_id}
    if circle_ids:
        peer_ids = db.scalars(
            select(CircleMember.user_id).where(
                CircleMember.circle_id.in_(circle_ids),
                CircleMember.status == "active",
            )
        )
        recipients.update(peer_ids)

    return circle_ids, recipients


def _compute_delivery_state(
    event: SafetyEvent,
    receipts: List[SosRecipientReceiptResponse],
) -> str:
    if event.event_type == "sos_resolved":
        return "resolved"
    if event.event_type in _EMERGENCY_EVENT_TYPES:
        if event.is_resolved:
            return "resolved"
        if any(r.acknowledged_at is not None for r in receipts):
            return "acknowledged_by_recipient"
        if receipts:
            return "delivered_to_recipient"
        return "accepted_by_server"
    return "accepted_by_server"


def _load_receipts_by_event(
    db: Session,
    event_ids: List[str],
) -> Dict[str, List[SosRecipientReceiptResponse]]:
    if not event_ids:
        return {}
    rows = list(
        db.scalars(
            select(SosRecipientReceipt)
            .where(SosRecipientReceipt.safety_event_id.in_(event_ids))
            .order_by(SosRecipientReceipt.delivered_at.asc())
        )
    )
    if not rows:
        return {}
    recipient_ids = {r.recipient_user_id for r in rows}
    users = {
        u.id: u.full_name
        for u in db.scalars(select(User).where(User.id.in_(recipient_ids)))
    }
    grouped: Dict[str, List[SosRecipientReceiptResponse]] = {}
    for row in rows:
        grouped.setdefault(row.safety_event_id, []).append(
            SosRecipientReceiptResponse(
                recipient_user_id=row.recipient_user_id,
                recipient_full_name=users.get(row.recipient_user_id, "Circle Member"),
                delivered_at=_as_utc(row.delivered_at) or _utc_now(),
                acknowledged_at=_as_utc(row.acknowledged_at),
                acknowledgement_note=row.acknowledgement_note,
            )
        )
    return grouped


def _to_response(
    event: SafetyEvent,
    author: User,
    receipts: List[SosRecipientReceiptResponse] | None = None,
) -> SafetyEventResponse:
    receipt_list = receipts or []
    return SafetyEventResponse(
        id=event.id,
        user_id=event.user_id,
        user_full_name=author.full_name,
        user_phone_number=author.phone_number,
        user_emergency_note=author.emergency_note,
        circle_id=event.circle_id,
        client_event_id=event.client_event_id,
        event_type=event.event_type,
        safety_status=event.safety_status,
        delivery_state=_compute_delivery_state(event, receipt_list),
        delivered_count=len(receipt_list),
        acknowledged_count=sum(
            1 for r in receipt_list if r.acknowledged_at is not None
        ),
        receipts=receipt_list,
        message=event.message,
        check_in_due_at=_as_utc(event.check_in_due_at),
        is_resolved=event.is_resolved,
        created_at=_as_utc(event.created_at) or _utc_now(),
    )


def _require_sos_recipient_access(
    db: Session,
    event_id: str,
    recipient_user_id: str,
) -> tuple[SafetyEvent, User, Set[str]]:
    """Verify the SOS exists and the caller is an authorized active circle peer."""
    event = db.scalar(
        select(SafetyEvent).where(
            SafetyEvent.id == event_id,
            SafetyEvent.event_type.in_(_EMERGENCY_EVENT_TYPES),
        )
    )
    if event is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="SOS alert not found.",
        )
    if event.user_id == recipient_user_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="You cannot record a recipient receipt for your own SOS alert.",
        )

    # Confirm the recipient shares at least one active circle with the SOS author
    # (and matches event.circle_id if the SOS was circle-scoped).
    author_circles = set(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == event.user_id,
                CircleMember.status == "active",
            )
        )
    )
    if event.circle_id is not None:
        author_circles &= {event.circle_id}

    recipient_circles = set(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == recipient_user_id,
                CircleMember.status == "active",
            )
        )
    )
    shared_circles = author_circles & recipient_circles
    if not shared_circles:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only active members of the sender's safety circle can confirm this SOS.",
        )

    author = db.scalar(select(User).where(User.id == event.user_id))
    if author is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="SOS sender account not found.",
        )

    broadcast_recipients: Set[str] = {event.user_id, recipient_user_id}
    peer_ids = db.scalars(
        select(CircleMember.user_id).where(
            CircleMember.circle_id.in_(shared_circles),
            CircleMember.status == "active",
        )
    )
    broadcast_recipients.update(peer_ids)
    return event, author, broadcast_recipients


@safety_router.post(
    "/check-in",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Record a Safe Check-In and optionally schedule the next timed check-in",
)
def record_check_in(
    payload: CheckInRequest,
    http_response: Response,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    if payload.client_event_id:
        existing = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.client_event_id == payload.client_event_id,
            )
        )
        if existing is not None:
            http_response.status_code = status.HTTP_200_OK
            return _to_response(existing, current_user)

    now = _utc_now()
    event_ts = _as_utc(payload.client_created_at)
    # Guard against minor phone clock lag (up to 2 min) blocking immediate resolve
    if event_ts is not None and abs((now - event_ts).total_seconds()) <= 120:
        event_ts = now
    due_at = (
        (event_ts or now) + timedelta(minutes=payload.next_check_in_minutes)
        if payload.next_check_in_minutes is not None
        else None
    )
    event_type = (
        "check_in_started"
        if payload.next_check_in_minutes is not None
        else "check_in_ok"
    )
    default_msg = (
        f"Timed check-in started ({payload.next_check_in_minutes} min)."
        if payload.next_check_in_minutes is not None
        else "Checked in safe."
    )

    _, recipients = _update_user_circle_statuses(
        db,
        user_id=current_user.id,
        trigger=(
            SAFETY_TRIGGER_CHECK_IN_STARTED
            if payload.next_check_in_minutes is not None
            else SAFETY_TRIGGER_CHECK_IN_OK
        ),
        scoped_circle_id=payload.circle_id,
        event_timestamp=event_ts,
    )

    event = SafetyEvent(
        user_id=current_user.id,
        circle_id=payload.circle_id,
        client_event_id=payload.client_event_id,
        event_type=event_type,
        safety_status="safe",
        message=payload.note or default_msg,
        check_in_due_at=due_at,
        is_resolved=True,
        created_at=now,
    )
    db.add(event)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if payload.client_event_id:
            existing = db.scalar(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.client_event_id == payload.client_event_id,
                )
            )
            if existing is not None:
                http_response.status_code = status.HTTP_200_OK
                return _to_response(existing, current_user)
        raise
    db.refresh(event)

    response = _to_response(event, current_user)
    realtime_hub.broadcast_from_sync(
        recipients,
        {
            "type": "safety.event",
            "circle_id": event.circle_id,
            "event": response.model_dump(mode="json"),
        },
    )
    return response


@safety_router.post(
    "/check-in/cancel",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Cancel an active timed check-in without emitting a fake safe check-in during active SOS",
)
def cancel_timed_check_in(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    now = _utc_now()
    has_active_sos = (
        db.scalar(
            select(SafetyEvent.id).where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.event_type.in_(_EMERGENCY_EVENT_TYPES),
                SafetyEvent.is_resolved.is_(False),
            )
        )
        is not None
    )
    event = SafetyEvent(
        user_id=current_user.id,
        circle_id=None,
        event_type="check_in_cancelled",
        safety_status="emergency" if has_active_sos else "safe",
        message="Timed safety check-in cancelled by user.",
        is_resolved=True,
        created_at=now,
    )
    db.add(event)
    db.commit()
    db.refresh(event)
    return _to_response(event, current_user)


@safety_router.post(
    "/check-in/overdue",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Escalate a missed timed check-in to Attention (Amber) across active circles",
)
def report_check_in_overdue(
    payload: CheckInOverdueRequest,
    http_response: Response,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    if payload.client_event_id:
        existing = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.client_event_id == payload.client_event_id,
            )
        )
        if existing is not None:
            http_response.status_code = status.HTTP_200_OK
            return _to_response(existing, current_user)

    now = _utc_now()
    event_ts = _as_utc(payload.client_created_at)
    # Guard against minor phone clock lag (up to 2 min) blocking immediate resolve
    if event_ts is not None and abs((now - event_ts).total_seconds()) <= 120:
        event_ts = now
    _, recipients = _update_user_circle_statuses(
        db,
        user_id=current_user.id,
        trigger=SAFETY_TRIGGER_CHECK_IN_OVERDUE,
        scoped_circle_id=payload.circle_id,
        event_timestamp=event_ts,
    )

    event = SafetyEvent(
        user_id=current_user.id,
        circle_id=payload.circle_id,
        client_event_id=payload.client_event_id,
        event_type="check_in_overdue",
        safety_status="attention",
        message=payload.note or "Scheduled safety check-in was missed.",
        is_resolved=False,
        created_at=now,
    )
    db.add(event)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if payload.client_event_id:
            existing = db.scalar(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.client_event_id == payload.client_event_id,
                )
            )
            if existing is not None:
                http_response.status_code = status.HTTP_200_OK
                return _to_response(existing, current_user)
        raise
    db.refresh(event)

    response = _to_response(event, current_user)
    realtime_hub.broadcast_from_sync(
        recipients,
        {
            "type": "safety.event",
            "circle_id": event.circle_id,
            "event": response.model_dump(mode="json"),
        },
    )
    return response


@safety_router.post(
    "/sos",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Trigger Manual Emergency SOS and notify all active Trusted Safety Circles live",
)
def trigger_sos(
    payload: SosTriggerRequest,
    http_response: Response,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    # SP-002 idempotency: retries reusing client_event_id return the existing SOS
    # without creating duplicate rows or broadcasting duplicate emergency alerts.
    if payload.client_event_id:
        existing = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.client_event_id == payload.client_event_id,
            )
        )
        if existing is not None:
            http_response.status_code = status.HTTP_200_OK
            receipts = _load_receipts_by_event(db, [existing.id]).get(existing.id, [])
            return _to_response(existing, current_user, receipts)

    now = _utc_now()
    # Server-side enforcement of max active SOS cap & cooldown (never rely on client alone).
    unresolved_sos = list(
        db.scalars(
            select(SafetyEvent)
            .where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.event_type == "sos_triggered",
                SafetyEvent.is_resolved.is_(False),
            )
            .order_by(SafetyEvent.created_at.desc())
        )
    )
    if len(unresolved_sos) >= _MAX_ACTIVE_SOS_PER_USER:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=(
                f"Maximum {_MAX_ACTIVE_SOS_PER_USER} active SOS alerts reached. "
                "Resolve an existing SOS alert before sending another."
            ),
        )
    if unresolved_sos and get_settings().app_env != "test":
        latest_ts = _as_utc(unresolved_sos[0].created_at)
        if latest_ts is not None:
            elapsed = (now - latest_ts).total_seconds()
            if elapsed < _SOS_COOLDOWN_SECONDS:
                wait_s = max(1, int(_SOS_COOLDOWN_SECONDS - elapsed))
                raise HTTPException(
                    status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                    detail=f"Please wait {wait_s}s before sending another SOS alert.",
                    headers={"Retry-After": str(wait_s)},
                )

    sos_created_at = now
    if payload.client_created_at is not None:
        client_ts = _as_utc(payload.client_created_at)
        if client_ts is not None and (now - timedelta(hours=24)) <= client_ts <= now:
            sos_created_at = client_ts

    _, recipients = _update_user_circle_statuses(
        db,
        user_id=current_user.id,
        trigger=SAFETY_TRIGGER_SOS_TRIGGERED,
        scoped_circle_id=payload.circle_id,
        event_timestamp=sos_created_at,
    )

    parts: List[str] = []
    if payload.note:
        parts.append(payload.note)
    else:
        parts.append("Manual SOS triggered — immediate assistance requested.")
    if payload.include_emergency_note and current_user.emergency_note:
        parts.append(f"Medical/ICE Note: {current_user.emergency_note}")

    event = SafetyEvent(
        user_id=current_user.id,
        circle_id=payload.circle_id,
        client_event_id=payload.client_event_id,
        event_type="sos_triggered",
        safety_status="emergency",
        message=" ".join(parts),
        is_resolved=False,
        created_at=sos_created_at,
    )
    db.add(event)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if payload.client_event_id:
            existing = db.scalar(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.client_event_id == payload.client_event_id,
                )
            )
            if existing is not None:
                http_response.status_code = status.HTTP_200_OK
                receipts = _load_receipts_by_event(db, [existing.id]).get(
                    existing.id, []
                )
                return _to_response(existing, current_user, receipts)
        raise

    db.refresh(event)

    response = _to_response(event, current_user, [])
    realtime_hub.broadcast_from_sync(
        recipients,
        {
            "type": "safety.sos_triggered",
            "circle_id": event.circle_id,
            "event": response.model_dump(mode="json"),
        },
    )
    return response


@safety_router.post(
    "/sos/{event_id}/deliver",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_200_OK,
    summary="Confirm delivery of an SOS alert on a recipient circle member's device",
)
def confirm_sos_delivered(
    event_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    event, author, recipients = _require_sos_recipient_access(
        db,
        event_id=event_id,
        recipient_user_id=current_user.id,
    )

    existing = db.scalar(
        select(SosRecipientReceipt).where(
            SosRecipientReceipt.safety_event_id == event.id,
            SosRecipientReceipt.recipient_user_id == current_user.id,
        )
    )
    newly_delivered = False
    if existing is None:
        receipt = SosRecipientReceipt(
            safety_event_id=event.id,
            recipient_user_id=current_user.id,
            delivered_at=_utc_now(),
        )
        db.add(receipt)
        try:
            db.commit()
            newly_delivered = True
        except IntegrityError:
            db.rollback()

    receipts = _load_receipts_by_event(db, [event.id]).get(event.id, [])
    response = _to_response(event, author, receipts)

    if newly_delivered:
        realtime_hub.broadcast_from_sync(
            recipients,
            {
                "type": "safety.sos_delivered",
                "circle_id": event.circle_id,
                "event": response.model_dump(mode="json"),
            },
        )
    return response


@safety_router.post(
    "/sos/{event_id}/acknowledge",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_200_OK,
    summary="Explicitly acknowledge an SOS alert as an authorized circle member",
)
def acknowledge_sos(
    event_id: str,
    payload: SosAcknowledgeRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    event, author, recipients = _require_sos_recipient_access(
        db,
        event_id=event_id,
        recipient_user_id=current_user.id,
    )

    now = _utc_now()
    if event.is_resolved:
        receipts = _load_receipts_by_event(db, [event.id]).get(event.id, [])
        return _to_response(event, author, receipts)

    existing = db.scalar(
        select(SosRecipientReceipt).where(
            SosRecipientReceipt.safety_event_id == event.id,
            SosRecipientReceipt.recipient_user_id == current_user.id,
        )
    )
    changed = False
    if existing is None:
        receipt = SosRecipientReceipt(
            safety_event_id=event.id,
            recipient_user_id=current_user.id,
            delivered_at=now,
            acknowledged_at=now,
            acknowledgement_note=payload.note,
        )
        db.add(receipt)
        changed = True
    else:
        if existing.acknowledged_at is None:
            existing.acknowledged_at = now
            changed = True
        if payload.note is not None and payload.note != existing.acknowledgement_note:
            existing.acknowledgement_note = payload.note
            changed = True
        if changed:
            db.add(existing)

    if changed:
        try:
            db.commit()
        except IntegrityError:
            # QP-ADV-011: Concurrent /deliver inserted the receipt row first;
            # roll back, re-fetch, and apply the acknowledgement atomically.
            db.rollback()
            raced = db.scalar(
                select(SosRecipientReceipt).where(
                    SosRecipientReceipt.safety_event_id == event.id,
                    SosRecipientReceipt.recipient_user_id == current_user.id,
                )
            )
            if raced is not None:
                if raced.acknowledged_at is None:
                    raced.acknowledged_at = now
                if payload.note is not None:
                    raced.acknowledgement_note = payload.note
                db.add(raced)
                db.commit()
            else:
                changed = False

    receipts = _load_receipts_by_event(db, [event.id]).get(event.id, [])
    response = _to_response(event, author, receipts)

    if changed:
        realtime_hub.broadcast_from_sync(
            recipients,
            {
                "type": "safety.sos_acknowledged",
                "circle_id": event.circle_id,
                "event": response.model_dump(mode="json"),
            },
        )
    return response


def _get_circle_recipients(db: Session, user_id: str) -> Set[str]:
    my_circle_ids = list(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == user_id,
                CircleMember.status == "active",
            )
        )
    )
    recipients: Set[str] = {user_id}
    if my_circle_ids:
        peer_ids = db.scalars(
            select(CircleMember.user_id).where(
                CircleMember.circle_id.in_(my_circle_ids),
                CircleMember.status == "active",
            )
        )
        recipients.update(peer_ids)
    return recipients


def _resolve_sos_internal(
    db: Session,
    current_user: User,
    payload: SosResolveRequest,
    explicit_sos_event_id: str | None = None,
) -> SafetyEventResponse:
    if payload.client_event_id:
        existing = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.client_event_id == payload.client_event_id,
            )
        )
        if existing is not None:
            return _to_response(existing, current_user)

    now = _utc_now()
    event_ts = _as_utc(payload.client_created_at)
    # Guard against minor phone clock lag (up to 2 min) blocking immediate resolve
    if event_ts is not None and abs((now - event_ts).total_seconds()) <= 120:
        event_ts = now
    target_sos_id = explicit_sos_event_id or payload.sos_event_id

    if target_sos_id:
        target = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.id == target_sos_id,
                SafetyEvent.user_id == current_user.id,
                SafetyEvent.event_type.in_(_EMERGENCY_EVENT_TYPES),
            )
        )
        if target is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="SOS event not found.",
            )
        target.is_resolved = True
        db.add(target)
        db.flush()

        remaining_events = list(
            db.scalars(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.event_type.in_(_EMERGENCY_EVENT_TYPES),
                    SafetyEvent.is_resolved.is_(False),
                )
            )
        )
        remaining_unresolved = len(remaining_events)
        if remaining_unresolved == 0:
            _, recipients = _update_user_circle_statuses(
                db,
                user_id=current_user.id,
                trigger=SAFETY_TRIGGER_SOS_RESOLVED,
                event_timestamp=event_ts,
            )
        else:
            # Per-circle reconciliation: clear circles that have 0 remaining open
            # emergencies while keeping sibling circles with active SOS in emergency.
            has_global_emergency = any(ev.circle_id is None for ev in remaining_events)
            active_emergency_circles = {
                ev.circle_id for ev in remaining_events if ev.circle_id is not None
            }
            if not has_global_emergency:
                my_memberships = list(
                    db.scalars(
                        select(CircleMember).where(
                            CircleMember.user_id == current_user.id,
                            CircleMember.status == "active",
                        )
                    )
                )
                for m in my_memberships:
                    if m.circle_id not in active_emergency_circles and m.safety_status == "emergency":
                        m.safety_status = resolve_safety_status_transition(
                            m.safety_status,
                            SAFETY_TRIGGER_SOS_RESOLVED,
                            current_updated_at=m.updated_at,
                            event_timestamp=event_ts,
                        )
                        m.updated_at = event_ts or now
                        db.add(m)
            recipients = _get_circle_recipients(db, current_user.id)
        default_msg = f"SOS #{target_sos_id[:8]} resolved."
    else:
        unresolved = list(
            db.scalars(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.event_type.in_(
                        (*_EMERGENCY_EVENT_TYPES, "deadman_battery_loss")
                    ),
                    SafetyEvent.is_resolved.is_(False),
                )
            )
        )
        for item in unresolved:
            # SP-008: Do not let a stale queued resolve clear a newer SOS triggered after it.
            if event_ts is not None and _as_utc(item.created_at) and event_ts < _as_utc(item.created_at):
                continue
            item.is_resolved = True
            db.add(item)
        db.flush()

        remaining_unresolved = len(
            list(
                db.scalars(
                    select(SafetyEvent.id).where(
                        SafetyEvent.user_id == current_user.id,
                        SafetyEvent.event_type.in_(_EMERGENCY_EVENT_TYPES),
                        SafetyEvent.is_resolved.is_(False),
                    )
                )
            )
        )
        if remaining_unresolved == 0:
            _, recipients = _update_user_circle_statuses(
                db,
                user_id=current_user.id,
                trigger=SAFETY_TRIGGER_SOS_RESOLVED,
                event_timestamp=event_ts,
            )
        else:
            recipients = _get_circle_recipients(db, current_user.id)
        default_msg = "SOS resolved — marked safe."

    resolved_event = SafetyEvent(
        user_id=current_user.id,
        circle_id=None,
        client_event_id=payload.client_event_id,
        event_type="sos_resolved",
        safety_status="safe" if remaining_unresolved == 0 else "emergency",
        message=payload.resolution_note or default_msg,
        is_resolved=True,
        created_at=now,
    )
    db.add(resolved_event)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        if payload.client_event_id:
            existing = db.scalar(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == current_user.id,
                    SafetyEvent.client_event_id == payload.client_event_id,
                )
            )
            if existing is not None:
                return _to_response(existing, current_user)
        raise
    db.refresh(resolved_event)

    response = _to_response(resolved_event, current_user)
    realtime_hub.broadcast_from_sync(
        recipients,
        {
            "type": "safety.sos_resolved",
            "circle_id": None,
            "resolved_sos_id": target_sos_id,
            "remaining_active_sos_count": remaining_unresolved,
            "event": response.model_dump(mode="json"),
        },
    )
    return response


@safety_router.post(
    "/sos/resolve",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_200_OK,
    summary="Resolve active SOS alert(s) and notify Trusted Safety Circles",
)
def resolve_sos(
    payload: SosResolveRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    return _resolve_sos_internal(db, current_user, payload)


@safety_router.post(
    "/sos/{event_id}/resolve",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_200_OK,
    summary="Resolve a single SOS alert independently by its sos_id",
)
def resolve_sos_by_id(
    event_id: str,
    payload: SosResolveRequest = SosResolveRequest(),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    return _resolve_sos_internal(
        db,
        current_user,
        payload,
        explicit_sos_event_id=event_id,
    )


@safety_router.get(
    "/events",
    response_model=List[SafetyEventResponse],
    summary="List recent safety check-ins and SOS alerts for the user and their active circles",
)
def list_safety_events(
    limit: int = Query(default=40, ge=1, le=100),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[SafetyEventResponse]:
    my_circle_ids = list(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == current_user.id,
                CircleMember.status == "active",
            )
        )
    )

    visible_user_ids: Set[str] = {current_user.id}
    if my_circle_ids:
        peer_user_ids = db.scalars(
            select(CircleMember.user_id).where(
                CircleMember.circle_id.in_(my_circle_ids),
                CircleMember.status == "active",
            )
        )
        visible_user_ids.update(peer_user_ids)

    scope_clauses = [
        SafetyEvent.circle_id.is_(None),
        SafetyEvent.user_id == current_user.id,
    ]
    if my_circle_ids:
        scope_clauses.append(SafetyEvent.circle_id.in_(my_circle_ids))

    # SP-013: Apply circle-scope visibility filter in SQL BEFORE `.limit(limit)`
    # so hidden events from other circles cannot crowd out the caller's timeline.
    filtered = list(
        db.scalars(
            select(SafetyEvent)
            .where(
                SafetyEvent.user_id.in_(visible_user_ids),
                or_(*scope_clauses),
            )
            .order_by(SafetyEvent.created_at.desc())
            .limit(limit)
        )
    )

    if not filtered:
        return []

    author_ids = {ev.user_id for ev in filtered}
    authors = {
        u.id: u
        for u in db.scalars(select(User).where(User.id.in_(author_ids)))
    }
    sos_ids = [ev.id for ev in filtered if ev.event_type in _EMERGENCY_EVENT_TYPES]
    receipts_by_event = _load_receipts_by_event(db, sos_ids)

    return [
        _to_response(ev, authors[ev.user_id], receipts_by_event.get(ev.id))
        for ev in filtered
        if ev.user_id in authors
    ]


def process_overdue_check_ins(
    db: Session,
    now: datetime | None = None,
) -> int:
    """SP-009 local watchdog: escalate expired timed check-ins even if the user's phone died.

    Finds `check_in_started` events whose `check_in_due_at <= now` and where the
    user has recorded no subsequent safety event (`check_in_ok`, `check_in_started`,
    `check_in_overdue`, `sos_triggered`, or `sos_resolved`). Uses deterministic
    `client_event_id = f"watchdog-{started.id}"` so repeated sweeps are idempotent.
    """
    cutoff = _as_utc(now) or _utc_now()
    started_events = list(
        db.scalars(
            select(SafetyEvent)
            .where(
                SafetyEvent.event_type == "check_in_started",
                SafetyEvent.check_in_due_at.is_not(None),
                SafetyEvent.check_in_due_at <= cutoff,
            )
            .order_by(SafetyEvent.created_at.desc())
        )
    )
    if not started_events:
        return 0

    # Evaluate only the latest check_in_started per user.
    latest_by_user: Dict[str, SafetyEvent] = {}
    for ev in started_events:
        if ev.user_id not in latest_by_user:
            latest_by_user[ev.user_id] = ev

    escalated = 0
    for user_id, started in latest_by_user.items():
        try:
            watchdog_event_id = f"watchdog-{started.id}"
            already_escalated = db.scalar(
                select(SafetyEvent.id).where(
                    SafetyEvent.user_id == user_id,
                    SafetyEvent.client_event_id == watchdog_event_id,
                )
            )
            if already_escalated is not None:
                continue

            newer_event = db.scalar(
                select(SafetyEvent.id).where(
                    SafetyEvent.user_id == user_id,
                    SafetyEvent.created_at > started.created_at,
                    SafetyEvent.event_type.in_(
                        (
                            "check_in_ok",
                            "check_in_started",
                            "check_in_cancelled",
                            "check_in_overdue",
                            "sos_triggered",
                            "sos_resolved",
                        )
                    ),
                )
            )
            if newer_event is not None:
                continue

            author = db.get(User, user_id)
            if author is None or not author.is_active:
                continue

            # QP-ADV-001: If the user left or was removed from a circle-scoped
            # check-in's target circle, close the orphaned check-in cleanly so
            # it never raises 403 and never blocks other users or Dead-Man sweeps.
            if started.circle_id is not None:
                active_scoped_membership = db.scalar(
                    select(CircleMember.id).where(
                        CircleMember.user_id == user_id,
                        CircleMember.circle_id == started.circle_id,
                        CircleMember.status == "active",
                    )
                )
                if active_scoped_membership is None:
                    closed_orphan = SafetyEvent(
                        user_id=user_id,
                        circle_id=None,
                        client_event_id=watchdog_event_id,
                        event_type="check_in_cancelled",
                        safety_status="offline",
                        message="Timed check-in closed automatically (no longer an active member of target circle).",
                        is_resolved=True,
                        created_at=cutoff,
                    )
                    db.add(closed_orphan)
                    try:
                        db.commit()
                    except IntegrityError:
                        db.rollback()
                    continue

            _, recipients = _update_user_circle_statuses(
                db,
                user_id=user_id,
                trigger=SAFETY_TRIGGER_CHECK_IN_OVERDUE,
                scoped_circle_id=started.circle_id,
            )

            overdue = SafetyEvent(
                user_id=user_id,
                circle_id=started.circle_id,
                client_event_id=watchdog_event_id,
                event_type="check_in_overdue",
                safety_status="attention",
                message="Timed safety check-in deadline passed without response (server watchdog).",
                is_resolved=False,
                created_at=cutoff,
            )
            db.add(overdue)
            try:
                db.commit()
            except IntegrityError:
                db.rollback()
                continue
            db.refresh(overdue)

            response = _to_response(overdue, author)
            realtime_hub.broadcast_from_sync(
                recipients,
                {
                    "type": "safety.event",
                    "circle_id": overdue.circle_id,
                    "event": response.model_dump(mode="json"),
                },
            )
            escalated += 1
        except Exception:  # noqa: BLE001
            db.rollback()
            logger.exception(
                "Overdue check-in escalation failed for user_id=%s; skipping to protect other users.",
                user_id,
            )
            continue

    return escalated


@safety_router.post(
    "/heartbeat",
    response_model=DeviceHeartbeatResponse,
    status_code=status.HTTP_200_OK,
    summary="Update device Dead-Man's Switch heartbeat & battery telemetry (zero-knowledge)",
)
def post_device_heartbeat(
    payload: DeviceHeartbeatRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> DeviceHeartbeatResponse:
    now = _utc_now()
    hb = db.get(DeviceHeartbeat, current_user.id)
    if hb is None:
        hb = DeviceHeartbeat(
            user_id=current_user.id,
            battery_percent=payload.battery_percent,
            is_charging=payload.is_charging,
            monitoring_mode=payload.monitoring_mode,
            timeout_seconds=payload.timeout_seconds,
            watchdog_armed=payload.watchdog_armed,
            alert_fired=False,
            last_heartbeat_at=now,
        )
    else:
        hb.battery_percent = payload.battery_percent
        hb.is_charging = payload.is_charging
        hb.monitoring_mode = payload.monitoring_mode
        hb.timeout_seconds = payload.timeout_seconds
        hb.watchdog_armed = payload.watchdog_armed
        hb.alert_fired = False
        hb.last_heartbeat_at = now
    db.add(hb)
    db.commit()
    db.refresh(hb)
    return DeviceHeartbeatResponse(
        user_id=hb.user_id,
        battery_percent=hb.battery_percent,
        is_charging=hb.is_charging,
        monitoring_mode=hb.monitoring_mode,
        watchdog_armed=hb.watchdog_armed,
        timeout_seconds=hb.timeout_seconds,
        last_heartbeat_at=_as_utc(hb.last_heartbeat_at),
    )


@safety_router.post(
    "/shutdown-gasp",
    response_model=SafetyEventResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Fire Last-Gasp alert when Android broadcasts ACTION_SHUTDOWN during protection",
)
def post_shutdown_gasp(
    payload: ShutdownGaspRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SafetyEventResponse:
    now = _utc_now()
    hb = db.get(DeviceHeartbeat, current_user.id)
    if hb is not None:
        hb.battery_percent = (
            payload.battery_percent
            if payload.battery_percent is not None
            else hb.battery_percent
        )
        hb.is_charging = payload.is_charging
        hb.alert_fired = True
        hb.last_shutdown_signal_at = now
        db.add(hb)

    batt_str = (
        f"{payload.battery_percent}%"
        if payload.battery_percent is not None
        else "unknown"
    )
    is_low_battery = (
        payload.battery_percent is not None and payload.battery_percent <= 5
    )
    safety_status = "attention" if is_low_battery else "emergency"
    trigger = (
        SAFETY_TRIGGER_CHECK_IN_OVERDUE
        if is_low_battery
        else SAFETY_TRIGGER_SOS_TRIGGERED
    )
    _, recipients = _update_user_circle_statuses(
        db,
        user_id=current_user.id,
        trigger=trigger,
    )

    detail = payload.note or (
        f"Device shutting down at {batt_str} battery (likely dead battery). Last encrypted GPS locked on map."
        if is_low_battery
        else f"LAST-GASP POWER-OFF DETECTED during active {payload.monitoring_mode.upper()} protection (Battery was {batt_str}, NOT a dead battery). Last verified encrypted GPS locked on map."
    )

    event_type = "deadman_battery_loss" if is_low_battery else "device_shutdown_gasp"
    event = SafetyEvent(
        user_id=current_user.id,
        event_type=event_type,
        safety_status=safety_status,
        message=detail,
        is_resolved=False,
        created_at=now,
    )
    db.add(event)
    db.commit()
    db.refresh(event)

    response = _to_response(event, current_user, [])
    realtime_hub.broadcast_from_sync(
        recipients,
        {
            "type": "safety.deadman_triggered",
            "circle_id": event.circle_id,
            "reason": "deadman_battery_loss" if is_low_battery else "shutdown_gasp",
            "battery_percent": payload.battery_percent,
            "event": response.model_dump(mode="json"),
        },
    )
    return response


def process_deadman_switch_timeouts(
    db: Session,
    *,
    now: datetime | None = None,
) -> int:
    """Server-side Battery-Aware Dead-Man's Switch Watchdog.

    Detects when an armed device suddenly stops sending heartbeats during an
    active SOS or Monitored Trip, distinguishes likely forced power-off
    (battery > 5%) from a dead battery (<= 5%), and alerts all Trusted Circles
    idempotently (at most once per silence window).
    """
    cutoff = _as_utc(now or _utc_now())
    armed_rows = list(
        db.scalars(
            select(DeviceHeartbeat).where(
                DeviceHeartbeat.watchdog_armed.is_(True),
                DeviceHeartbeat.alert_fired.is_(False),
            )
        )
    )

    triggered = 0
    for hb in armed_rows:
        try:
            last_hb_raw = hb.last_heartbeat_at
            last_hb_utc = _as_utc(last_hb_raw)
            elapsed_s = (cutoff - last_hb_utc).total_seconds()
            if elapsed_s < hb.timeout_seconds:
                continue

            # QP-ADV-014: Atomic conditional claim prevents duplicate alerts
            # when multiple workers or overlapping sweeps inspect the same row.
            claim_result = db.execute(
                update(DeviceHeartbeat)
                .where(
                    DeviceHeartbeat.user_id == hb.user_id,
                    DeviceHeartbeat.watchdog_armed.is_(True),
                    DeviceHeartbeat.alert_fired.is_(False),
                    DeviceHeartbeat.last_heartbeat_at == last_hb_raw,
                )
                .values(alert_fired=True)
            )
            if claim_result.rowcount != 1:
                db.rollback()
                continue

            author = db.get(User, hb.user_id)
            if author is None or not author.is_active:
                db.commit()
                continue

            deadman_event_id = (
                f"deadman-{hb.user_id}-{int(last_hb_utc.timestamp() * 1_000_000)}"
            )
            is_low_battery = (
                hb.battery_percent is not None and hb.battery_percent <= 5
            )
            batt_str = (
                f"{hb.battery_percent}%"
                if hb.battery_percent is not None
                else "unknown"
            )
            event_type = (
                "deadman_battery_loss"
                if is_low_battery
                else "deadman_forced_poweroff"
            )
            safety_status = "attention" if is_low_battery else "emergency"
            trigger = (
                SAFETY_TRIGGER_CHECK_IN_OVERDUE
                if is_low_battery
                else SAFETY_TRIGGER_SOS_TRIGGERED
            )
            message = (
                f"Signal lost during active {hb.monitoring_mode.upper()} protection "
                f"(Battery was {batt_str} — likely dead battery). Last encrypted GPS locked on map."
                if is_low_battery
                else f"FORCED POWER-OFF / SIGNAL KILLED during active {hb.monitoring_mode.upper()} protection! "
                f"Battery was {batt_str} (NOT a dead battery). Last verified encrypted GPS locked on map."
            )

            _, recipients = _update_user_circle_statuses(
                db,
                user_id=hb.user_id,
                trigger=trigger,
            )

            event = SafetyEvent(
                user_id=hb.user_id,
                client_event_id=deadman_event_id,
                event_type=event_type,
                safety_status=safety_status,
                message=message,
                is_resolved=False,
                created_at=cutoff,
            )
            db.add(event)
            try:
                db.commit()
            except IntegrityError:
                db.rollback()
                continue
            db.refresh(event)

            response = _to_response(event, author, [])
            realtime_hub.broadcast_from_sync(
                recipients,
                {
                    "type": "safety.deadman_triggered",
                    "circle_id": event.circle_id,
                    "reason": event_type,
                    "battery_percent": hb.battery_percent,
                    "event": response.model_dump(mode="json"),
                },
            )
            triggered += 1
        except Exception:  # noqa: BLE001
            db.rollback()
            logger.exception(
                "Dead-Man switch escalation failed for user_id=%s; skipping to protect other users.",
                hb.user_id,
            )
            continue

    return triggered


@safety_router.post(
    "/sos/{event_id}/audio-clues",
    response_model=SosAudioClueResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Upload a zero-knowledge AES-256-GCM encrypted 10s black-box audio clue for an SOS event",
)
def upload_sos_audio_clue(
    event_id: str,
    payload: SosAudioClueCreate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SosAudioClueResponse:
    event = db.get(SafetyEvent, event_id)
    if event is None or event.event_type not in _EMERGENCY_EVENT_TYPES:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="SOS event not found.",
        )
    if event.user_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the SOS sender can attach encrypted audio evidence.",
        )
    if payload.algorithm != "AES-256-GCM":
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="Only AES-256-GCM encrypted audio envelopes are accepted.",
        )

    membership = db.scalar(
        select(CircleMember).where(
            CircleMember.circle_id == payload.circle_id,
            CircleMember.user_id == current_user.id,
            CircleMember.status == "active",
        )
    )
    if membership is None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Active circle membership is required to upload circle-encrypted audio.",
        )
    from app.models.circle import Circle

    target_circle = db.get(Circle, payload.circle_id)
    if target_circle is not None and payload.key_version != target_circle.key_version:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"Circle key version mismatch (expected v{target_circle.key_version}, "
                f"received v{payload.key_version}). Sync your circle key before uploading audio."
            ),
        )

    existing_clues = len(
        list(
            db.scalars(
                select(SosAudioClue.id).where(
                    SosAudioClue.safety_event_id == event.id,
                    SosAudioClue.circle_id == payload.circle_id,
                )
            )
        )
    )
    if existing_clues >= _MAX_AUDIO_CLUES_PER_SOS:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=f"Maximum {_MAX_AUDIO_CLUES_PER_SOS} encrypted audio clips per SOS reached.",
        )

    clue = SosAudioClue(
        safety_event_id=event.id,
        circle_id=payload.circle_id,
        sender_user_id=current_user.id,
        key_version=payload.key_version,
        algorithm=payload.algorithm,
        nonce_b64=payload.nonce_b64,
        ciphertext_b64=payload.ciphertext_b64,
        mac_b64=payload.mac_b64,
        mime_type=payload.mime_type,
        duration_seconds=payload.duration_seconds,
        byte_size=payload.byte_size,
    )
    db.add(clue)
    db.commit()
    db.refresh(clue)

    response = SosAudioClueResponse(
        id=clue.id,
        safety_event_id=clue.safety_event_id,
        circle_id=clue.circle_id,
        sender_user_id=clue.sender_user_id,
        sender_full_name=current_user.full_name,
        key_version=clue.key_version,
        algorithm=clue.algorithm,
        nonce_b64=clue.nonce_b64,
        ciphertext_b64=clue.ciphertext_b64,
        mac_b64=clue.mac_b64,
        mime_type=clue.mime_type,
        duration_seconds=clue.duration_seconds,
        byte_size=clue.byte_size,
        created_at=_as_utc(clue.created_at),
    )

    circle_member_ids = set(
        db.scalars(
            select(CircleMember.user_id).where(
                CircleMember.circle_id == payload.circle_id,
                CircleMember.status == "active",
            )
        )
    )
    realtime_hub.broadcast_from_sync(
        circle_member_ids,
        {
            "type": "safety.audio_clue_added",
            "circle_id": clue.circle_id,
            "safety_event_id": clue.safety_event_id,
            "clue_id": clue.id,
            "duration_seconds": clue.duration_seconds,
        },
    )
    return response


@safety_router.get(
    "/sos/{event_id}/audio-clues",
    response_model=List[SosAudioClueResponse],
    summary="List encrypted SOS audio clues accessible to circles you belong to",
)
def list_sos_audio_clues(
    event_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[SosAudioClueResponse]:
    event = db.get(SafetyEvent, event_id)
    if event is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="SOS event not found.",
        )

    my_circle_ids = list(
        db.scalars(
            select(CircleMember.circle_id).where(
                CircleMember.user_id == current_user.id,
                CircleMember.status == "active",
            )
        )
    )
    if not my_circle_ids:
        if event.user_id == current_user.id:
            return []
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to access audio clues for this SOS event.",
        )

    if event.user_id != current_user.id:
        shared = db.scalar(
            select(CircleMember.id).where(
                CircleMember.circle_id.in_(my_circle_ids),
                CircleMember.user_id == event.user_id,
                CircleMember.status == "active",
            )
        )
        if shared is None:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Not authorized to access audio clues for this SOS event.",
            )

    clues = list(
        db.scalars(
            select(SosAudioClue)
            .where(
                SosAudioClue.safety_event_id == event.id,
                SosAudioClue.circle_id.in_(my_circle_ids),
            )
            .order_by(SosAudioClue.created_at.desc())
        )
    )
    sender = db.get(User, event.user_id)
    sender_name = sender.full_name if sender else "Circle member"
    return [
        SosAudioClueResponse(
            id=c.id,
            safety_event_id=c.safety_event_id,
            circle_id=c.circle_id,
            sender_user_id=c.sender_user_id,
            sender_full_name=sender_name,
            key_version=c.key_version,
            algorithm=c.algorithm,
            nonce_b64=c.nonce_b64,
            ciphertext_b64=c.ciphertext_b64,
            mac_b64=c.mac_b64,
            mime_type=c.mime_type,
            duration_seconds=c.duration_seconds,
            byte_size=c.byte_size,
            created_at=_as_utc(c.created_at),
        )
        for c in clues
    ]
