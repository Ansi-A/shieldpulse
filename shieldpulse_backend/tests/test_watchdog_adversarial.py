"""Adversarial regression tests for Batch P0-1 (QP-ADV-001 & QP-ADV-014):
Server-side Safety Watchdog Isolation & Idempotency.
"""

import base64
import json
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Iterator
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.db.session import get_session_factory
from app.main import _run_overdue_watchdog_sweep
from app.models.safety import DeviceHeartbeat, SafetyEvent
from app.routers.safety import process_deadman_switch_timeouts


def _sample_pubkey(seed: int) -> str:
    return base64.b64encode(bytes([seed]) * 32).decode("ascii")


def _sample_envelope(tag: str) -> str:
    return json.dumps(
        {
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(11),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"key-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


def _auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_watchdog_adv.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-999999",
    )
    monkeypatch.setenv("APP_ENV", "test")

    from app.core.config import get_settings
    from app.db import session as db_session

    get_settings.cache_clear()
    db_session._engine = None
    db_session._session_factory = None

    from app.main import create_app

    app = create_app()
    with TestClient(app) as test_client:
        yield test_client

    get_settings.cache_clear()
    if db_session._engine is not None:
        db_session._engine.dispose()
    db_session._engine = None
    db_session._session_factory = None
    if db_file.exists():
        os.remove(db_file)


def _register_user(
    client: TestClient,
    email: str,
    full_name: str,
    seed: int,
) -> dict[str, str]:
    res = client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "full_name": full_name,
            "password": "StrongPassword123!",
        },
    )
    assert res.status_code == 201, res.text
    token = res.json()["access_token"]
    user_id = res.json()["user"]["id"]
    pk_res = client.put(
        "/api/v1/users/me/public-key",
        json={"public_key_b64": _sample_pubkey(seed)},
        headers=_auth(token),
    )
    assert pk_res.status_code == 200, pk_res.text
    return {"token": token, "user_id": user_id, "email": email}


def _create_circle_and_approve(
    client: TestClient,
    owner: dict[str, str],
    member: dict[str, str],
    name: str,
) -> dict:
    c_res = client.post(
        "/api/v1/circles",
        json={
            "name": name,
            "encrypted_key_envelope": _sample_envelope(f"owner-{name}"),
        },
        headers=_auth(owner["token"]),
    )
    assert c_res.status_code == 201, c_res.text
    circle = c_res.json()

    j_res = client.post(
        "/api/v1/circles/join",
        json={"invite_code": circle["invite_code"]},
        headers=_auth(member["token"]),
    )
    assert j_res.status_code == 201, j_res.text

    detail = client.get(
        f"/api/v1/circles/{circle['id']}",
        headers=_auth(owner["token"]),
    ).json()
    pending = next(
        m for m in detail["members"] if m["user_id"] == member["user_id"]
    )
    a_res = client.post(
        f"/api/v1/circles/{circle['id']}/members/{pending['id']}/approve",
        json={"encrypted_key_envelope": _sample_envelope(f"mem-{name}")},
        headers=_auth(owner["token"]),
    )
    assert a_res.status_code == 200, a_res.text
    return {
        "id": circle["id"],
        "member_row_id": pending["id"],
    }


def test_qp_adv_001_departed_member_scoped_checkin_does_not_brick_watchdogs(
    client: TestClient,
) -> None:
    """Adversarial scenario:
    1. Member A starts a circle-scoped 1-min check-in, then leaves the circle.
    2. Member C (in another circle) has an expired check-in.
    3. Member B has an armed Dead-Man's Switch whose heartbeat has expired.
    Running `_run_overdue_watchdog_sweep()` must:
    - Close Member A's orphaned check-in cleanly without raising 403.
    - Still escalate Member C's overdue check-in.
    - Still trigger Member B's `deadman_forced_poweroff`.
    - Be completely idempotent on a second sweep (0 new events).
    """
    owner = _register_user(client, "owner-wd1@example.com", "Owner One", 1)
    member_a = _register_user(client, "member-a-wd1@example.com", "Member A", 2)
    member_b = _register_user(client, "member-b-wd1@example.com", "Member B", 3)
    member_c = _register_user(client, "member-c-wd1@example.com", "Member C", 4)

    circle_1 = _create_circle_and_approve(client, owner, member_a, "Circle One")
    circle_2 = _create_circle_and_approve(client, owner, member_b, "Circle Two")
    _create_circle_and_approve(client, owner, member_c, "Circle Three")

    # Member A starts a circle-scoped timed check-in in Circle One
    res_a = client.post(
        "/api/v1/safety/check-in",
        json={"circle_id": circle_1["id"], "next_check_in_minutes": 1},
        headers=_auth(member_a["token"]),
    )
    assert res_a.status_code == 201

    # Member A leaves Circle One BEFORE the check-in expires
    leave_res = client.post(
        f"/api/v1/circles/{circle_1['id']}/leave",
        headers=_auth(member_a["token"]),
    )
    assert leave_res.status_code == 204

    # Member C starts a valid timed check-in
    res_c = client.post(
        "/api/v1/safety/check-in",
        json={"next_check_in_minutes": 1},
        headers=_auth(member_c["token"]),
    )
    assert res_c.status_code == 201

    # Member B arms Dead-Man's Switch with 62% battery
    hb_res = client.post(
        "/api/v1/safety/heartbeat",
        json={
            "battery_percent": 62,
            "is_charging": False,
            "monitoring_mode": "sos",
            "timeout_seconds": 60,
            "watchdog_armed": True,
        },
        headers=_auth(member_b["token"]),
    )
    assert hb_res.status_code == 200

    # Fast-forward both check-in deadlines and Member B's heartbeat into the past
    past = datetime.now(timezone.utc) - timedelta(minutes=5)
    db = get_session_factory()()
    try:
        for ev in db.scalars(
            select(SafetyEvent).where(SafetyEvent.event_type == "check_in_started")
        ):
            ev.check_in_due_at = past
            ev.created_at = past - timedelta(minutes=1)
            db.add(ev)
        hb = db.get(DeviceHeartbeat, member_b["user_id"])
        assert hb is not None
        hb.last_heartbeat_at = past
        db.add(hb)
        db.commit()
    finally:
        db.close()

    # Sweep #1 must NOT crash and must process BOTH Member C (overdue) and Member B (deadman)
    total_1 = _run_overdue_watchdog_sweep()
    assert total_1 == 2, f"Expected 1 overdue + 1 deadman, got {total_1}"

    # Sweep #2 must be completely idempotent (0 new escalations)
    total_2 = _run_overdue_watchdog_sweep()
    assert total_2 == 0

    db = get_session_factory()()
    try:
        # Member A's orphaned check-in was closed as check_in_cancelled, NOT check_in_overdue
        a_events = list(
            db.scalars(
                select(SafetyEvent).where(SafetyEvent.user_id == member_a["user_id"])
            )
        )
        assert any(e.event_type == "check_in_cancelled" and e.is_resolved for e in a_events)
        assert not any(e.event_type == "check_in_overdue" for e in a_events)

        # Member C escalated to check_in_overdue
        c_events = list(
            db.scalars(
                select(SafetyEvent).where(SafetyEvent.user_id == member_c["user_id"])
            )
        )
        assert any(e.event_type == "check_in_overdue" for e in c_events)

        # Member B triggered deadman_forced_poweroff despite Member A's orphaned check-in
        b_events = list(
            db.scalars(
                select(SafetyEvent).where(SafetyEvent.user_id == member_b["user_id"])
            )
        )
        deadman_events = [
            e for e in b_events if e.event_type == "deadman_forced_poweroff"
        ]
        assert len(deadman_events) == 1
        assert deadman_events[0].client_event_id is not None
        assert deadman_events[0].client_event_id.startswith(
            f"deadman-{member_b['user_id']}-"
        )
    finally:
        db.close()

    # Verify owner in Circle Two sees Member B in emergency
    detail_2 = client.get(
        f"/api/v1/circles/{circle_2['id']}",
        headers=_auth(owner["token"]),
    )
    assert detail_2.status_code == 200
    b_row = next(
        m for m in detail_2.json()["members"] if m["user_id"] == member_b["user_id"]
    )
    assert b_row["safety_status"] == "emergency"


def test_qp_adv_001_removed_member_scoped_checkin_closed_cleanly(
    client: TestClient,
) -> None:
    """Owner removes Member A while Member A has an active circle-scoped check-in."""
    owner = _register_user(client, "owner-rem@example.com", "Owner Rem", 10)
    member = _register_user(client, "member-rem@example.com", "Member Rem", 11)
    circle = _create_circle_and_approve(client, owner, member, "Rem Circle")

    res = client.post(
        "/api/v1/safety/check-in",
        json={"circle_id": circle["id"], "next_check_in_minutes": 1},
        headers=_auth(member["token"]),
    )
    assert res.status_code == 201

    del_res = client.delete(
        f"/api/v1/circles/{circle['id']}/members/{circle['member_row_id']}",
        headers=_auth(owner["token"]),
    )
    assert del_res.status_code == 200

    past = datetime.now(timezone.utc) - timedelta(minutes=5)
    db = get_session_factory()()
    try:
        ev = db.scalar(
            select(SafetyEvent).where(
                SafetyEvent.user_id == member["user_id"],
                SafetyEvent.event_type == "check_in_started",
            )
        )
        assert ev is not None
        ev.check_in_due_at = past
        ev.created_at = past - timedelta(minutes=1)
        db.add(ev)
        db.commit()
    finally:
        db.close()

    assert _run_overdue_watchdog_sweep() == 0
    assert _run_overdue_watchdog_sweep() == 0

    db = get_session_factory()()
    try:
        events = list(
            db.scalars(
                select(SafetyEvent).where(SafetyEvent.user_id == member["user_id"])
            )
        )
        assert any(e.event_type == "check_in_cancelled" and e.is_resolved for e in events)
        assert not any(e.event_type == "check_in_overdue" for e in events)
    finally:
        db.close()


def test_qp_adv_001_watchdog_exception_isolation_between_sweeps(
    client: TestClient,
) -> None:
    """Even if `process_overdue_check_ins` raises unexpectedly, `_run_overdue_watchdog_sweep`
    must still execute `process_deadman_switch_timeouts`."""
    owner = _register_user(client, "owner-iso@example.com", "Owner Iso", 20)
    member = _register_user(client, "member-iso@example.com", "Member Iso", 21)
    _create_circle_and_approve(client, owner, member, "Iso Circle")

    client.post(
        "/api/v1/safety/heartbeat",
        json={
            "battery_percent": 50,
            "is_charging": False,
            "monitoring_mode": "trip",
            "timeout_seconds": 60,
            "watchdog_armed": True,
        },
        headers=_auth(member["token"]),
    )
    db = get_session_factory()()
    try:
        hb = db.get(DeviceHeartbeat, member["user_id"])
        assert hb is not None
        hb.last_heartbeat_at = datetime.now(timezone.utc) - timedelta(minutes=3)
        db.add(hb)
        db.commit()
    finally:
        db.close()

    with patch(
        "app.main.process_overdue_check_ins",
        side_effect=RuntimeError("simulated sqlite hiccup"),
    ):
        total = _run_overdue_watchdog_sweep()
    assert total == 1


def test_qp_adv_014_deadman_atomic_claim_and_rearm_idempotency(
    client: TestClient,
) -> None:
    """Adversarial scenario:
    1. Two overlapping sweeps inspect the same expired heartbeat window -> exactly 1 event.
    2. A fresh heartbeat re-arms a new silence window -> second window fires cleanly with a new client_event_id.
    """
    owner = _register_user(client, "owner-dm14@example.com", "Owner DM", 30)
    member = _register_user(client, "member-dm14@example.com", "Member DM", 31)
    _create_circle_and_approve(client, owner, member, "DM Circle")

    client.post(
        "/api/v1/safety/heartbeat",
        json={
            "battery_percent": 75,
            "is_charging": False,
            "monitoring_mode": "sos",
            "timeout_seconds": 60,
            "watchdog_armed": True,
        },
        headers=_auth(member["token"]),
    )
    t1 = datetime.now(timezone.utc) - timedelta(minutes=10)
    db1 = get_session_factory()()
    db2 = get_session_factory()()
    try:
        hb = db1.get(DeviceHeartbeat, member["user_id"])
        assert hb is not None
        hb.last_heartbeat_at = t1
        db1.add(hb)
        db1.commit()

        # Run two separate sessions against the same expired silence window
        c1 = process_deadman_switch_timeouts(db1)
        c2 = process_deadman_switch_timeouts(db2)
        assert c1 == 1
        assert c2 == 0

        # Re-arm via fresh heartbeat at T2 (later timestamp) and expire again
        res_rearm = client.post(
            "/api/v1/safety/heartbeat",
            json={
                "battery_percent": 70,
                "is_charging": False,
                "monitoring_mode": "sos",
                "timeout_seconds": 60,
                "watchdog_armed": True,
            },
            headers=_auth(member["token"]),
        )
        assert res_rearm.status_code == 200

        db1.expire_all()
        hb_rearmed = db1.get(DeviceHeartbeat, member["user_id"])
        assert hb_rearmed is not None
        hb_rearmed.last_heartbeat_at = t1 + timedelta(minutes=4)
        db1.add(hb_rearmed)
        db1.commit()

        c3 = process_deadman_switch_timeouts(db1)
        assert c3 == 1

        events = list(
            db1.scalars(
                select(SafetyEvent).where(
                    SafetyEvent.user_id == member["user_id"],
                    SafetyEvent.event_type == "deadman_forced_poweroff",
                )
            )
        )
        assert len(events) == 2
        assert len({e.client_event_id for e in events}) == 2
    finally:
        db1.close()
        db2.close()
