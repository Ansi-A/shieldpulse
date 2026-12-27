"""Zero-knowledge encrypted circle location packet ORM model.

Privacy guarantee:
- NEVER stores plaintext latitude, longitude, address, or symmetric keys.
- Stores ONLY client-encrypted AES-256-GCM ciphertext envelopes keyed to a
  specific Trusted Safety Circle's symmetric key (which lives solely on
  approved members' devices).
"""

from datetime import datetime, timezone
from uuid import uuid4

from sqlalchemy import DateTime, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


class EncryptedCircleLocation(Base):
    __tablename__ = "encrypted_circle_locations"
    __table_args__ = (
        UniqueConstraint(
            "circle_id",
            "user_id",
            name="uq_circle_user_encrypted_location",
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
    user_id: Mapped[str] = mapped_column(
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
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_utc_now,
        onupdate=_utc_now,
        nullable=False,
    )
