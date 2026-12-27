"""Safety Check-In & SOS Event ORM model (Phase 4).

Zero-knowledge privacy guarantee:
- Stores safety state transitions (check-ins, overdue escalations, manual SOS,
  SOS resolutions) and user-provided emergency notes only.
- NEVER stores plaintext normal GPS coordinates or encryption keys.
"""

from datetime import datetime, timezone
from typing import Optional
from uuid import uuid4

from sqlalchemy import Boolean, DateTime, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


class SafetyEvent(Base):
    __tablename__ = "safety_events"
    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "client_event_id",
            name="uq_safety_events_user_client_event_id",
        ),
    )

    id: Mapped[str] = mapped_column(
        String(36),
        primary_key=True,
        default=lambda: str(uuid4()),
    )
    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    circle_id: Mapped[Optional[str]] = mapped_column(
        String(36),
        ForeignKey("circles.id", ondelete="SET NULL"),
        index=True,
        nullable=True,
    )
    client_event_id: Mapped[Optional[str]] = mapped_column(
        String(64),
        index=True,
        nullable=True,
    )
    event_type: Mapped[str] = mapped_column(String(32), nullable=False)
    safety_status: Mapped[str] = mapped_column(String(20), nullable=False)
    message: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    check_in_due_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )
    is_resolved: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        index=True,
        nullable=False,
    )


class SosRecipientReceipt(Base):
    """Per-recipient delivery and explicit acknowledgement receipt for an SOS event."""

    __tablename__ = "sos_recipient_receipts"
    __table_args__ = (
        UniqueConstraint(
            "safety_event_id",
            "recipient_user_id",
            name="uq_sos_receipt_event_recipient",
        ),
    )

    id: Mapped[str] = mapped_column(
        String(36),
        primary_key=True,
        default=lambda: str(uuid4()),
    )
    safety_event_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("safety_events.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    recipient_user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    delivered_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        nullable=False,
    )
    acknowledged_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )
    acknowledgement_note: Mapped[Optional[str]] = mapped_column(
        String(280),
        nullable=True,
    )


class DeviceHeartbeat(Base):
    """Zero-knowledge Dead-Man's Switch heartbeat tracker (battery % + liveness only).

    NEVER stores plaintext GPS coordinates or encryption keys.
    """

    __tablename__ = "device_heartbeats"

    user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        primary_key=True,
    )
    battery_percent: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    is_charging: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    monitoring_mode: Mapped[str] = mapped_column(
        String(24),
        default="standby",
        nullable=False,
    )
    timeout_seconds: Mapped[int] = mapped_column(Integer, default=35, nullable=False)
    watchdog_armed: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    alert_fired: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    last_heartbeat_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        nullable=False,
    )
    last_shutdown_signal_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )


class SosAudioClue(Base):
    """Zero-knowledge AES-256-GCM encrypted 10-second black-box SOS audio clue.

    The server stores ONLY opaque ciphertext, nonce, and MAC — never plaintext
    audio bytes and never symmetric circle encryption keys.
    """

    __tablename__ = "sos_audio_clues"

    id: Mapped[str] = mapped_column(
        String(36),
        primary_key=True,
        default=lambda: str(uuid4()),
    )
    safety_event_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("safety_events.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    circle_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("circles.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    sender_user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    key_version: Mapped[int] = mapped_column(Integer, default=1, nullable=False)
    algorithm: Mapped[str] = mapped_column(
        String(32), default="AES-256-GCM", nullable=False
    )
    nonce_b64: Mapped[str] = mapped_column(String(64), nullable=False)
    ciphertext_b64: Mapped[str] = mapped_column(Text, nullable=False)
    mac_b64: Mapped[str] = mapped_column(String(64), nullable=False)
    mime_type: Mapped[str] = mapped_column(
        String(48), default="audio/mp4", nullable=False
    )
    duration_seconds: Mapped[int] = mapped_column(Integer, default=10, nullable=False)
    byte_size: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        index=True,
        nullable=False,
    )
