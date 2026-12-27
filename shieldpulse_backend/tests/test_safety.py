"""Phase 4 API & WebSocket tests for check-ins, overdue escalation, and SOS alerts."""

import base64
import json
import os
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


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


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_safety.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-444444",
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
    emergency_note: str | None = None,
) -> tuple[str, dict[str, str]]:
    res = client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "password": "StrongPassword!2026",
            "full_name": full_name,
            "phone_number": "+1 555 010 9999",
            "emergency_note": emergency_note,
        },
    )
    assert res.status_code == 201
    token = res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    pk = client.put(
        "/api/v1/users/me/public-key",
        headers=headers,
        json={"public_key_b64": _sample_pubkey(seed)},
    )
    assert pk.status_code == 200
    return token, headers


def test_check_in_overdue_and_sos_escalation_flow(client: TestClient) -> None:
    owner_token, owner_headers = _register_user(
        client,
        "amina@example.com",
        "Amina Owner",
        1,
        emergency_note="Asthma inhaler in left pocket",
    )
    peer_token, peer_headers = _register_user(
        client, "bilal@example.com", "Bilal Peer", 2
    )
    _, stranger_headers = _register_user(
        client, "stranger@example.com", "Outside User", 3
    )

    # Create circle & approve Bilal
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Family Safety",
            "encrypted_key_envelope": _sample_envelope("owner"),
        },
    ).json()
    circle_id = circle["id"]

    client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_envelope("bilal")},
    )

    with client.websocket_connect(
        "/api/v1/ws", headers=peer_headers
    ) as peer_ws:
        assert peer_ws.receive_json()["type"] == "connected"

        # 1. Timed check-in started
        ci_res = client.post(
            "/api/v1/safety/check-in",
            headers=owner_headers,
            json={"next_check_in_minutes": 15, "note": "Walking home"},
        )
        assert ci_res.status_code == 201
        assert ci_res.json()["event_type"] == "check_in_started"
        assert ci_res.json()["check_in_due_at"] is not None
        assert peer_ws.receive_json()["type"] == "safety.event"

        # 2. Missed check-in escalates to Attention (Amber)
        overdue_res = client.post(
            "/api/v1/safety/check-in/overdue",
            headers=owner_headers,
            json={},
        )
        assert overdue_res.status_code == 201
        assert overdue_res.json()["safety_status"] == "attention"
        assert peer_ws.receive_json()["type"] == "safety.event"

        # 3. Manual SOS broadcasts emergency note live to circle peer
        sos_res = client.post(
            "/api/v1/safety/sos",
            headers=owner_headers,
            json={"include_emergency_note": True},
        )
        assert sos_res.status_code == 201
        sos_body = sos_res.json()
        assert sos_body["safety_status"] == "emergency"
        assert sos_body["is_resolved"] is False
        assert "Asthma inhaler in left pocket" in (sos_body["message"] or "")

        ws_sos = peer_ws.receive_json()
        assert ws_sos["type"] == "safety.sos_triggered"
        assert ws_sos["event"]["user_full_name"] == "Amina Owner"

        # Circle roster reflects Amina's emergency status
        roster = client.get(
            f"/api/v1/circles/{circle_id}", headers=peer_headers
        ).json()["members"]
        amina_row = next(m for m in roster if m["full_name"] == "Amina Owner")
        assert amina_row["safety_status"] == "emergency"

        # Stranger CANNOT see Amina's safety events
        stranger_events = client.get(
            "/api/v1/safety/events", headers=stranger_headers
        ).json()
        assert stranger_events == []

        # 4. Resolve SOS -> marks unresolved alerts resolved & broadcasts safe
        resolve_res = client.post(
            "/api/v1/safety/sos/resolve",
            headers=owner_headers,
            json={"resolution_note": "Reached home safely"},
        )
        assert resolve_res.status_code == 200
        assert resolve_res.json()["event_type"] == "sos_resolved"
        assert peer_ws.receive_json()["type"] == "safety.sos_resolved"

        # Verify previous SOS is now marked resolved
        peer_events = client.get("/api/v1/safety/events", headers=peer_headers).json()
        active_sos = [
            e
            for e in peer_events
            if e["event_type"] == "sos_triggered" and not e["is_resolved"]
        ]
        assert active_sos == []


def test_safety_state_transitions_and_conflicting_out_of_order_updates(
    client: TestClient,
) -> None:
    """SP-001: Verify safety-state transition table and conflicting/out-of-order guards."""
    from datetime import datetime, timedelta, timezone

    from app.core.safety_state import (
        SAFETY_TRIGGER_CHECK_IN_OK,
        SAFETY_TRIGGER_CHECK_IN_OVERDUE,
        SAFETY_TRIGGER_CHECK_IN_STARTED,
        SAFETY_TRIGGER_LOCATION_STOPPED,
        SAFETY_TRIGGER_LOCATION_UPDATED,
        SAFETY_TRIGGER_SOS_RESOLVED,
        SAFETY_TRIGGER_SOS_TRIGGERED,
        resolve_safety_status_transition,
    )

    now = datetime(2026, 12, 17, 12, 0, tzinfo=timezone.utc)
    older = now - timedelta(minutes=5)

    # Location events never alter any safety state
    for state in ("offline", "safe", "attention", "emergency"):
        assert (
            resolve_safety_status_transition(state, SAFETY_TRIGGER_LOCATION_UPDATED)
            == state
        )
        assert (
            resolve_safety_status_transition(state, SAFETY_TRIGGER_LOCATION_STOPPED)
            == state
        )

    # Emergency cannot be downgraded by check-in or overdue triggers
    assert (
        resolve_safety_status_transition("emergency", SAFETY_TRIGGER_CHECK_IN_OK)
        == "emergency"
    )
    assert (
        resolve_safety_status_transition("emergency", SAFETY_TRIGGER_CHECK_IN_STARTED)
        == "emergency"
    )
    assert (
        resolve_safety_status_transition("emergency", SAFETY_TRIGGER_CHECK_IN_OVERDUE)
        == "emergency"
    )

    # Explicit SOS resolve clears emergency -> safe when not stale
    assert (
        resolve_safety_status_transition(
            "emergency",
            SAFETY_TRIGGER_SOS_RESOLVED,
            current_updated_at=older,
            event_timestamp=now,
        )
        == "safe"
    )

    # Stale / out-of-order events cannot overwrite a newer safety state
    assert (
        resolve_safety_status_transition(
            "emergency",
            SAFETY_TRIGGER_SOS_RESOLVED,
            current_updated_at=now,
            event_timestamp=older,
        )
        == "emergency"
    )
    assert (
        resolve_safety_status_transition(
            "attention",
            SAFETY_TRIGGER_CHECK_IN_OK,
            current_updated_at=now,
            event_timestamp=older,
        )
        == "attention"
    )

    # SOS triggered always escalates regardless of prior state or timestamp
    assert (
        resolve_safety_status_transition(
            "safe",
            SAFETY_TRIGGER_SOS_TRIGGERED,
            current_updated_at=now,
            event_timestamp=older,
        )
        == "emergency"
    )

    with pytest.raises(ValueError):
        resolve_safety_status_transition("safe", "unknown_trigger")

    # End-to-end API check: conflicting check-in & overdue cannot silently clear active SOS
    _, owner_headers = _register_user(
        client, "conflict_owner@example.com", "Conflict Owner", 5
    )
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Conflict Guard Circle",
            "encrypted_key_envelope": _sample_envelope("conflict"),
        },
    ).json()
    circle_id = circle["id"]

    assert (
        client.post("/api/v1/safety/sos", headers=owner_headers, json={}).status_code
        == 201
    )

    # Conflicting check-in and overdue while SOS is active must keep membership in emergency
    assert (
        client.post(
            "/api/v1/safety/check-in",
            headers=owner_headers,
            json={"note": "Delayed check-in"},
        ).status_code
        == 201
    )
    roster = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
        "members"
    ]
    assert roster[0]["safety_status"] == "emergency"

    assert (
        client.post(
            "/api/v1/safety/check-in/overdue",
            headers=owner_headers,
            json={},
        ).status_code
        == 201
    )
    roster = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
        "members"
    ]
    assert roster[0]["safety_status"] == "emergency"

    # Only explicit SOS resolution transitions emergency -> safe
    assert (
        client.post(
            "/api/v1/safety/sos/resolve",
            headers=owner_headers,
            json={},
        ).status_code
        == 200
    )
    roster = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
        "members"
    ]
    assert roster[0]["safety_status"] == "safe"


def test_sos_delivery_lifecycle_idempotency_and_recipient_acknowledgements(
    client: TestClient,
) -> None:
    """SP-002: Verify accepted -> delivered -> acknowledged -> resolved lifecycle and retry idempotency."""
    owner_token, owner_headers = _register_user(
        client, "sos_sender@example.com", "Amina Sender", 10
    )
    peer_token, peer_headers = _register_user(
        client, "sos_peer@example.com", "Bilal Peer", 11
    )
    _, stranger_headers = _register_user(
        client, "sos_stranger@example.com", "Outsider", 12
    )

    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "SOS Delivery Circle",
            "encrypted_key_envelope": _sample_envelope("sos-delivery"),
        },
    ).json()
    circle_id = circle["id"]

    client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_envelope("sos-peer")},
    )

    with (
        client.websocket_connect("/api/v1/ws", headers=owner_headers) as owner_ws,
        client.websocket_connect("/api/v1/ws", headers=peer_headers) as peer_ws,
    ):
        assert owner_ws.receive_json()["type"] == "connected"
        assert peer_ws.receive_json()["type"] == "connected"

        # 1. Initial SOS accepted by server (NOT yet delivered to recipient)
        client_event_id = "sos-1766000000000-abcdef1234567890"
        sos_res = client.post(
            "/api/v1/safety/sos",
            headers=owner_headers,
            json={
                "client_event_id": client_event_id,
                "note": "Need urgent pickup",
                "include_emergency_note": False,
            },
        )
        assert sos_res.status_code == 201
        sos = sos_res.json()
        event_id = sos["id"]
        assert sos["client_event_id"] == client_event_id
        assert sos["delivery_state"] == "accepted_by_server"
        assert sos["delivered_count"] == 0
        assert sos["acknowledged_count"] == 0

        assert owner_ws.receive_json()["type"] == "safety.sos_triggered"
        assert peer_ws.receive_json()["type"] == "safety.sos_triggered"

        # 2. Retry with the SAME client_event_id returns 200 with exact same event
        #    and does NOT create a duplicate row or re-broadcast WS emergency alert
        retry_res = client.post(
            "/api/v1/safety/sos",
            headers=owner_headers,
            json={
                "client_event_id": client_event_id,
                "note": "Need urgent pickup",
                "include_emergency_note": False,
            },
        )
        assert retry_res.status_code == 200
        assert retry_res.json()["id"] == event_id

        events_after_retry = client.get(
            "/api/v1/safety/events", headers=owner_headers
        ).json()
        matching_sos = [e for e in events_after_retry if e["id"] == event_id]
        assert len(matching_sos) == 1
        assert len([e for e in events_after_retry if e["event_type"] == "sos_triggered"]) == 1

        # 3. Authorization checks: stranger -> 403, self -> 400
        assert (
            client.post(
                f"/api/v1/safety/sos/{event_id}/deliver", headers=stranger_headers
            ).status_code
            == 403
        )
        assert (
            client.post(
                f"/api/v1/safety/sos/{event_id}/acknowledge",
                headers=stranger_headers,
                json={"note": "Sneaky"},
            ).status_code
            == 403
        )
        assert (
            client.post(
                f"/api/v1/safety/sos/{event_id}/deliver", headers=owner_headers
            ).status_code
            == 400
        )

        # 4. Authorized peer confirms device delivery -> delivered_to_recipient
        deliver_res = client.post(
            f"/api/v1/safety/sos/{event_id}/deliver", headers=peer_headers
        )
        assert deliver_res.status_code == 200
        delivered = deliver_res.json()
        assert delivered["delivery_state"] == "delivered_to_recipient"
        assert delivered["delivered_count"] == 1
        assert delivered["acknowledged_count"] == 0
        assert owner_ws.receive_json()["type"] == "safety.sos_delivered"
        assert peer_ws.receive_json()["type"] == "safety.sos_delivered"

        # Repeated delivery confirmation is idempotent
        deliver_again = client.post(
            f"/api/v1/safety/sos/{event_id}/deliver", headers=peer_headers
        )
        assert deliver_again.status_code == 200
        assert deliver_again.json()["delivered_count"] == 1

        # 5. Authorized peer explicitly acknowledges SOS -> acknowledged_by_recipient
        ack_res = client.post(
            f"/api/v1/safety/sos/{event_id}/acknowledge",
            headers=peer_headers,
            json={"note": "Calling you and heading over now"},
        )
        assert ack_res.status_code == 200
        acked = ack_res.json()
        assert acked["delivery_state"] == "acknowledged_by_recipient"
        assert acked["delivered_count"] == 1
        assert acked["acknowledged_count"] == 1
        assert acked["receipts"][0]["recipient_full_name"] == "Bilal Peer"
        assert acked["receipts"][0]["acknowledgement_note"] == (
            "Calling you and heading over now"
        )
        assert owner_ws.receive_json()["type"] == "safety.sos_acknowledged"
        assert peer_ws.receive_json()["type"] == "safety.sos_acknowledged"

        # 6. Sender resolves SOS -> historical SOS transitions to resolved while keeping receipts
        resolve_res = client.post(
            "/api/v1/safety/sos/resolve",
            headers=owner_headers,
            json={"resolution_note": "Safe with family"},
        )
        assert resolve_res.status_code == 200
        assert resolve_res.json()["delivery_state"] == "resolved"

        owner_events = client.get("/api/v1/safety/events", headers=owner_headers).json()
        original_sos = next(e for e in owner_events if e["id"] == event_id)
        assert original_sos["is_resolved"] is True
        assert original_sos["delivery_state"] == "resolved"
        assert original_sos["acknowledged_count"] == 1


def test_non_destructive_sqlite_upgrade_adds_sp002_schema(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """SP-002: Verify init_db upgrades a legacy safety_events table without losing rows."""
    import sqlite3

    db_file = tmp_path / "legacy_sp002.db"
    conn = sqlite3.connect(db_file)
    conn.execute(
        """
        CREATE TABLE safety_events (
            id VARCHAR(36) PRIMARY KEY,
            user_id VARCHAR(36) NOT NULL,
            circle_id VARCHAR(36),
            event_type VARCHAR(32) NOT NULL,
            safety_status VARCHAR(20) NOT NULL,
            message TEXT,
            check_in_due_at DATETIME,
            is_resolved BOOLEAN NOT NULL,
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        """
        INSERT INTO safety_events
        (id, user_id, circle_id, event_type, safety_status, message, check_in_due_at, is_resolved, created_at)
        VALUES ('legacy-1', 'user-1', NULL, 'check_in_ok', 'safe', 'Legacy row', NULL, 1, '2026-12-17T00:00:00')
        """
    )
    conn.commit()
    conn.close()

    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-555555",
    )
    monkeypatch.setenv("APP_ENV", "test")

    from app.core.config import get_settings
    from app.db import session as db_session

    get_settings.cache_clear()
    db_session._engine = None
    db_session._session_factory = None
    try:
        db_session.init_db()
        verify_conn = sqlite3.connect(db_file)
        cols = {
            row[1]
            for row in verify_conn.execute("PRAGMA table_info(safety_events)").fetchall()
        }
        assert "client_event_id" in cols
        tables = {
            row[0]
            for row in verify_conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert "sos_recipient_receipts" in tables
        row = verify_conn.execute(
            "SELECT id, message FROM safety_events WHERE id='legacy-1'"
        ).fetchone()
        assert row == ("legacy-1", "Legacy row")
        verify_conn.close()
    finally:
        get_settings.cache_clear()
        if db_session._engine is not None:
            db_session._engine.dispose()
        db_session._engine = None
        db_session._session_factory = None
        if db_file.exists():
            os.remove(db_file)


def test_offline_sync_idempotency_and_stale_checkin_conflict_resolution(
    client: TestClient,
) -> None:
    """SP-008: Verify check-in/resolve idempotency and stale offline check-in cannot overwrite newer attention/emergency."""
    from datetime import datetime, timedelta, timezone

    _, owner_headers = _register_user(
        client, "sync_owner@example.com", "Sync Owner", 19
    )
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Offline Sync Circle",
            "encrypted_key_envelope": _sample_envelope("sync"),
        },
    ).json()
    circle_id = circle["id"]

    # 1. Duplicate check-in with same client_event_id -> 201 then 200, single row
    chk_id = "chk-idempotent-123456"
    r1 = client.post(
        "/api/v1/safety/check-in",
        headers=owner_headers,
        json={"client_event_id": chk_id, "note": "Arrived"},
    )
    assert r1.status_code == 201
    r2 = client.post(
        "/api/v1/safety/check-in",
        headers=owner_headers,
        json={"client_event_id": chk_id, "note": "Arrived"},
    )
    assert r2.status_code == 200
    assert r2.json()["id"] == r1.json()["id"]

    # 2. User becomes overdue (attention) NOW, then a delayed older check-in arrives
    assert (
        client.post(
            "/api/v1/safety/check-in/overdue",
            headers=owner_headers,
            json={"client_event_id": "ovd-newer-123456"},
        ).status_code
        == 201
    )
    older_ts = (datetime.now(timezone.utc) - timedelta(minutes=10)).isoformat()
    assert (
        client.post(
            "/api/v1/safety/check-in",
            headers=owner_headers,
            json={
                "client_event_id": "chk-stale-123456",
                "client_created_at": older_ts,
                "note": "Old queued check-in",
            },
        ).status_code
        == 201
    )
    roster = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
        "members"
    ]
    assert roster[0]["safety_status"] == "attention"


def test_server_overdue_watchdog_escalates_expired_checkin_idempotently(
    client: TestClient,
) -> None:
    """SP-009: Server watchdog escalates missed check-in if client died and never duplicates."""
    from datetime import datetime, timedelta, timezone

    from app.db.session import get_session_factory
    from app.routers.safety import process_overdue_check_ins

    _, owner_headers = _register_user(
        client, "wd_owner@example.com", "Watchdog Owner", 21
    )
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Watchdog Circle",
            "encrypted_key_envelope": _sample_envelope("watchdog"),
        },
    ).json()
    circle_id = circle["id"]

    # Start a 15-minute timed check-in
    start_res = client.post(
        "/api/v1/safety/check-in",
        headers=owner_headers,
        json={"next_check_in_minutes": 15, "note": "Heading to campus"},
    )
    assert start_res.status_code == 201

    db = get_session_factory()()
    try:
        # Before deadline -> 0 escalations
        assert process_overdue_check_ins(db, now=datetime.now(timezone.utc)) == 0

        # After deadline (+20 min) without client check-in -> escalates once to attention
        future_now = datetime.now(timezone.utc) + timedelta(minutes=20)
        assert process_overdue_check_ins(db, now=future_now) == 1

        # Repeated watchdog sweep is idempotent -> 0 new escalations
        assert process_overdue_check_ins(db, now=future_now + timedelta(minutes=1)) == 0
    finally:
        db.close()

    roster = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
        "members"
    ]
    assert roster[0]["safety_status"] == "attention"


def test_deadman_switch_forced_poweroff_low_battery_and_shutdown_gasp(
    client: TestClient,
) -> None:
    """Step 1: Verify battery-aware Dead-Man's Switch distinguishes forced power-off
    (high battery -> emergency) from dead battery (<=5% -> attention) and handles ACTION_SHUTDOWN."""
    from datetime import datetime, timedelta, timezone
    from app.db.session import get_session_factory
    from app.routers.safety import process_deadman_switch_timeouts

    _, owner_headers = _register_user(
        client, "dm_owner@example.com", "Deadman Owner", 31
    )
    _, peer_headers = _register_user(
        client, "dm_peer@example.com", "Deadman Parent", 32
    )
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Deadman Circle",
            "encrypted_key_envelope": _sample_envelope("deadman"),
        },
    ).json()
    circle_id = circle["id"]
    client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_envelope("deadman-peer")},
    )

    # 1. Arm Dead-Man's Switch with 64% battery (healthy battery -> forced power-off if silent)
    hb_res = client.post(
        "/api/v1/safety/heartbeat",
        headers=owner_headers,
        json={
            "battery_percent": 64,
            "is_charging": False,
            "monitoring_mode": "sos",
            "watchdog_armed": True,
            "timeout_seconds": 35,
        },
    )
    assert hb_res.status_code == 200
    assert hb_res.json()["battery_percent"] == 64

    db = get_session_factory()()
    try:
        # Before timeout (10s) -> 0 alerts
        assert (
            process_deadman_switch_timeouts(
                db, now=datetime.now(timezone.utc) + timedelta(seconds=10)
            )
            == 0
        )
        # After timeout (45s) -> fires forced power-off EMERGENCY once (idempotent!)
        future = datetime.now(timezone.utc) + timedelta(seconds=45)
        assert process_deadman_switch_timeouts(db, now=future) == 1
        assert process_deadman_switch_timeouts(db, now=future + timedelta(seconds=20)) == 0
    finally:
        db.close()

    events = client.get("/api/v1/safety/events", headers=peer_headers).json()
    forced = next(e for e in events if e["event_type"] == "deadman_forced_poweroff")
    assert forced["safety_status"] == "emergency"
    assert "64%" in (forced["message"] or "")

    # 2. Re-arm at 3% battery -> timeout produces honest low-battery attention alert
    client.post(
        "/api/v1/safety/heartbeat",
        headers=owner_headers,
        json={
            "battery_percent": 3,
            "is_charging": False,
            "monitoring_mode": "trip",
            "watchdog_armed": True,
            "timeout_seconds": 20,
        },
    )
    db = get_session_factory()()
    try:
        assert (
            process_deadman_switch_timeouts(
                db, now=datetime.now(timezone.utc) + timedelta(seconds=30)
            )
            == 1
        )
    finally:
        db.close()

    events2 = client.get("/api/v1/safety/events", headers=peer_headers).json()
    low_batt = next(e for e in events2 if e["event_type"] == "deadman_battery_loss")
    assert low_batt["safety_status"] == "attention"
    assert "3%" in (low_batt["message"] or "")

    # 3. ACTION_SHUTDOWN Last-Gasp at 71% battery -> immediate emergency alert
    gasp_res = client.post(
        "/api/v1/safety/shutdown-gasp",
        headers=owner_headers,
        json={
            "battery_percent": 71,
            "is_charging": False,
            "monitoring_mode": "sos",
        },
    )
    assert gasp_res.status_code == 201
    gasp = gasp_res.json()
    assert gasp["event_type"] == "device_shutdown_gasp"
    assert gasp["safety_status"] == "emergency"
    assert "71%" in (gasp["message"] or "")


def test_sos_encrypted_audio_clue_upload_and_circle_access(client: TestClient) -> None:
    """Step 3: Zero-knowledge AES-256-GCM black-box audio clues are uploaded as
    opaque ciphertext, readable by active circle members, and blocked for outsiders."""
    _, owner_headers = _register_user(
        client, "audio_owner@example.com", "Audio Owner", 41
    )
    _, peer_headers = _register_user(
        client, "audio_peer@example.com", "Audio Peer", 42
    )
    _, stranger_headers = _register_user(
        client, "stranger_audio@example.com", "Stranger Audio", 43
    )

    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Audio Circle",
            "encrypted_key_envelope": _sample_envelope("audio-owner"),
        },
    ).json()
    circle_id = circle["id"]
    client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_envelope("audio-peer")},
    )

    sos_res = client.post(
        "/api/v1/safety/sos",
        headers=owner_headers,
        json={"note": "Need help", "include_emergency_note": False},
    )
    assert sos_res.status_code == 201
    event_id = sos_res.json()["id"]

    # Upload AES-256-GCM encrypted audio envelope
    upload_res = client.post(
        f"/api/v1/safety/sos/{event_id}/audio-clues",
        headers=owner_headers,
        json={
            "circle_id": circle_id,
            "key_version": 1,
            "algorithm": "AES-256-GCM",
            "nonce_b64": "MTIzNDU2Nzg5MDEy",
            "ciphertext_b64": "ZW5jcnlwdGVkLWF1ZGlvLWJ5dGVz",
            "mac_b64": "MTIzNDU2Nzg5MDEyMzQ1Ng==",
            "mime_type": "audio/mp4",
            "duration_seconds": 10,
            "byte_size": 31240,
        },
    )
    assert upload_res.status_code == 201
    clue = upload_res.json()
    assert clue["safety_event_id"] == event_id
    assert clue["circle_id"] == circle_id
    assert clue["algorithm"] == "AES-256-GCM"
    assert clue["duration_seconds"] == 10

    # Active peer member can fetch the encrypted audio clue
    peer_list = client.get(
        f"/api/v1/safety/sos/{event_id}/audio-clues",
        headers=peer_headers,
    )
    assert peer_list.status_code == 200
    assert len(peer_list.json()) == 1
    assert peer_list.json()[0]["ciphertext_b64"] == "ZW5jcnlwdGVkLWF1ZGlvLWJ5dGVz"

    # Stranger outside the circle is blocked (403)
    stranger_list = client.get(
        f"/api/v1/safety/sos/{event_id}/audio-clues",
        headers=stranger_headers,
    )
    assert stranger_list.status_code == 403


def test_per_sos_independence_resolve_one_keeps_other_active(
    client: TestClient,
) -> None:
    """Triggering SOS #1 and SOS #2 and resolving ONLY SOS #1 must leave SOS #2
    active and keep the sender's circle safety_status as 'emergency'."""
    owner_user, owner_headers = _register_user(
        client, "indep_owner@example.com", "Indep Owner", 51
    )
    owner_id = owner_user["id"] if isinstance(owner_user, dict) else owner_user
    _, peer_headers = _register_user(
        client, "indep_peer@example.com", "Indep Peer", 52
    )
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Independence Circle",
            "encrypted_key_envelope": _sample_envelope("indep-owner"),
        },
    ).json()
    circle_id = circle["id"]
    client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_envelope("indep-peer")},
    )

    sos1 = client.post(
        "/api/v1/safety/sos",
        headers=owner_headers,
        json={"note": "SOS #1", "include_emergency_note": False},
    ).json()
    sos2 = client.post(
        "/api/v1/safety/sos",
        headers=owner_headers,
        json={"note": "SOS #2", "include_emergency_note": False},
    ).json()
    assert sos1["id"] != sos2["id"]

    # Resolve ONLY SOS #1
    res1 = client.post(
        f"/api/v1/safety/sos/{sos1['id']}/resolve",
        headers=owner_headers,
        json={"resolution_note": "Resolved #1 only"},
    )
    assert res1.status_code == 200
    assert res1.json()["safety_status"] == "emergency"

    events = client.get("/api/v1/safety/events", headers=peer_headers).json()
    e1 = next(e for e in events if e["id"] == sos1["id"])
    e2 = next(e for e in events if e["id"] == sos2["id"])
    assert e1["is_resolved"] is True
    assert e2["is_resolved"] is False

    owner_id = sos1["user_id"]
    # Sender's circle safety_status MUST remain 'emergency' while SOS #2 is active
    c_detail = client.get(f"/api/v1/circles/{circle_id}", headers=peer_headers).json()
    owner_member = next(m for m in c_detail["members"] if m["user_id"] == owner_id)
    assert owner_member["safety_status"] == "emergency"

    # Resolve SOS #2 -> now circle safety_status returns to 'safe'
    res2 = client.post(
        f"/api/v1/safety/sos/{sos2['id']}/resolve",
        headers=owner_headers,
        json={"resolution_note": "Resolved #2"},
    )
    assert res2.status_code == 200
    assert res2.json()["safety_status"] == "safe"

    c_detail2 = client.get(f"/api/v1/circles/{circle_id}", headers=peer_headers).json()
    owner_member2 = next(m for m in c_detail2["members"] if m["user_id"] == owner_id)
    assert owner_member2["safety_status"] == "safe"
