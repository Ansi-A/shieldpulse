"""SP-006 SQLite foreign-key enforcement & cascade integrity tests."""

import base64
import json
import os
from pathlib import Path
from typing import Iterator

import pytest
from sqlalchemy import select, text
from sqlalchemy.exc import IntegrityError

from app.models.circle import Circle, CircleMember
from app.models.location import EncryptedCircleLocation
from app.models.safety import SafetyEvent, SosRecipientReceipt
from app.models.user import User
from app.models.zone import EncryptedCircleAlert, EncryptedCircleZone


@pytest.fixture()
def db_session_env(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> Iterator[None]:
    db_file = tmp_path / "test_fk_integrity.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-333333",
    )
    monkeypatch.setenv("APP_ENV", "test")

    from app.core.config import get_settings
    from app.db import session as db_session

    get_settings.cache_clear()
    db_session._engine = None
    db_session._session_factory = None
    db_session.init_db()

    yield

    get_settings.cache_clear()
    if db_session._engine is not None:
        db_session._engine.dispose()
    db_session._engine = None
    db_session._session_factory = None
    if db_file.exists():
        os.remove(db_file)


def test_sqlite_enforces_foreign_keys_and_cascades_deletes(
    db_session_env: None,
) -> None:
    """SP-006: PRAGMA foreign_keys=ON rejects invalid FKs and cascades circle/event deletes."""
    from datetime import datetime, timedelta, timezone

    from app.db.session import get_session_factory

    SessionLocal = get_session_factory()
    db = SessionLocal()
    try:
        # 1. Verify PRAGMA foreign_keys is enabled on this connection
        fk_enabled = db.execute(text("PRAGMA foreign_keys")).scalar_one()
        assert fk_enabled == 1

        # 2. Foreign-key violation MUST be rejected with IntegrityError
        orphan_member = CircleMember(
            circle_id="non-existent-circle-id",
            user_id="non-existent-user-id",
            role="member",
            status="active",
            key_version=1,
            safety_status="offline",
        )
        db.add(orphan_member)
        with pytest.raises(IntegrityError):
            db.commit()
        db.rollback()

        # 3. Create valid user, circle, member, location, zone, alert, safety_event + receipt
        now = datetime.now(timezone.utc)
        user = User(
            email="fk_owner@example.com",
            password_hash="argon2-placeholder",
            full_name="FK Owner",
        )
        peer = User(
            email="fk_peer@example.com",
            password_hash="argon2-placeholder",
            full_name="FK Peer",
        )
        db.add_all([user, peer])
        db.flush()

        circle = Circle(
            name="FK Test Circle",
            owner_id=user.id,
            invite_code="SP-FK01-TEST",
            invite_expires_at=now + timedelta(days=3),
            key_version=1,
        )
        db.add(circle)
        db.flush()

        membership = CircleMember(
            circle_id=circle.id,
            user_id=user.id,
            role="owner",
            status="active",
            encrypted_key_envelope=json.dumps({"v": 1}),
            key_version=1,
            safety_status="offline",
        )
        loc = EncryptedCircleLocation(
            circle_id=circle.id,
            user_id=user.id,
            key_version=1,
            algorithm="AES-256-GCM",
            nonce_b64=base64.b64encode(b"123456789012").decode("ascii"),
            ciphertext_b64=base64.b64encode(b"loc-cipher").decode("ascii"),
            mac_b64=base64.b64encode(b"0123456789abcdef").decode("ascii"),
        )
        zone = EncryptedCircleZone(
            circle_id=circle.id,
            created_by_user_id=user.id,
            key_version=1,
            algorithm="AES-256-GCM",
            nonce_b64=base64.b64encode(b"123456789012").decode("ascii"),
            ciphertext_b64=base64.b64encode(b"zone-cipher").decode("ascii"),
            mac_b64=base64.b64encode(b"0123456789abcdef").decode("ascii"),
        )
        alert = EncryptedCircleAlert(
            circle_id=circle.id,
            sender_user_id=user.id,
            key_version=1,
            algorithm="AES-256-GCM",
            nonce_b64=base64.b64encode(b"123456789012").decode("ascii"),
            ciphertext_b64=base64.b64encode(b"alert-cipher").decode("ascii"),
            mac_b64=base64.b64encode(b"0123456789abcdef").decode("ascii"),
        )
        sos_event = SafetyEvent(
            user_id=user.id,
            circle_id=circle.id,
            event_type="sos_triggered",
            safety_status="emergency",
            message="FK Cascade SOS",
            is_resolved=False,
        )
        db.add_all([membership, loc, zone, alert, sos_event])
        db.flush()

        receipt = SosRecipientReceipt(
            safety_event_id=sos_event.id,
            recipient_user_id=peer.id,
            delivered_at=now,
        )
        db.add(receipt)
        db.commit()

        circle_id = circle.id
        event_id = sos_event.id

        # 4. Delete circle directly -> children MUST cascade delete; safety_event.circle_id -> NULL
        db.execute(text("DELETE FROM circles WHERE id = :cid"), {"cid": circle_id})
        db.commit()
        db.expire_all()

        assert db.scalars(select(CircleMember).where(CircleMember.circle_id == circle_id)).all() == []
        assert (
            db.scalars(
                select(EncryptedCircleLocation).where(
                    EncryptedCircleLocation.circle_id == circle_id
                )
            ).all()
            == []
        )
        assert (
            db.scalars(
                select(EncryptedCircleZone).where(
                    EncryptedCircleZone.circle_id == circle_id
                )
            ).all()
            == []
        )
        assert (
            db.scalars(
                select(EncryptedCircleAlert).where(
                    EncryptedCircleAlert.circle_id == circle_id
                )
            ).all()
            == []
        )

        surviving_event = db.get(SafetyEvent, event_id)
        assert surviving_event is not None
        assert surviving_event.circle_id is None

        # 5. Delete safety_event -> receipt MUST cascade delete
        db.execute(text("DELETE FROM safety_events WHERE id = :eid"), {"eid": event_id})
        db.commit()
        db.expire_all()
        assert (
            db.scalars(
                select(SosRecipientReceipt).where(
                    SosRecipientReceipt.safety_event_id == event_id
                )
            ).all()
            == []
        )
    finally:
        db.close()
