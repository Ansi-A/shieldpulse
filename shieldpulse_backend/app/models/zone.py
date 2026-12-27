"""Zero-knowledge Encrypted Safe Zone (Geofence) and Encrypted Circle Alert models.

Privacy guarantee:
- Backend NEVER stores plaintext place names (e.g., university/home/institute),
  polygon vertices, center coordinates, radii, or notification text.
- Stores ONLY client-encrypted AES-256-GCM ciphertext envelopes decryptable
  exclusively by approved circle members who hold the circle's symmetric key.
"""

from datetime import datetime, timezone
from typing import Optional
from uuid import uuid4

from sqlalchemy import DateTime, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


class EncryptedCircleZone(Base):
    __tablename__ = "encrypted_circle_zones"

    id: Mapped[str] = mapped_column(
        String(36),
        primary_key=True,
        default=lambda: str(uuid4()),
    )
    circle_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("circles.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    created_by_user_id: Mapped[str] = mapped_column(
        String(36),
        ForeignKey("users.id", ondelete="CASCADE"),
        index=True,
        nullable=False,
    )
    key_version: Mapped[int] = mapped_column(Integer, default=1, nullable=False)
    algorithm: Mapped[str] = mapped_column(
        String(32),
        default="AES-256-GCM",
        nullable=False,
    )
    nonce_b64: Mapped[str] = mapped_column(Text, nullable=False)
    ciphertext_b64: Mapped[str] = mapped_column(Text, nullable=False)
    mac_b64: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        nullable=False,
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        onupdate=_utc_now,
        nullable=False,
    )


class EncryptedCircleAlert(Base):
    __tablename__ = "encrypted_circle_alerts"
    __table_args__ = (
        UniqueConstraint(
            "sender_user_id",
            "client_event_id",
            name="uq_encrypted_alerts_sender_client_event_id",
        ),
    )

    id: Mapped[str] = mapped_column(
        String(36),
        primary_key=True,
        default=lambda: str(uuid4()),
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
    client_event_id: Mapped[Optional[str]] = mapped_column(
        String(64),
        index=True,
        nullable=True,
    )
    key_version: Mapped[int] = mapped_column(Integer, default=1, nullable=False)
    algorithm: Mapped[str] = mapped_column(
        String(32),
        default="AES-256-GCM",
        nullable=False,
    )
    nonce_b64: Mapped[str] = mapped_column(Text, nullable=False)
    ciphertext_b64: Mapped[str] = mapped_column(Text, nullable=False)
    mac_b64: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        index=True,
        nullable=False,
    )
