"""SP-013 security, RBAC, error-handling, and SQL pagination regression tests."""

import base64
import json
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


def _sample_pubkey(seed_byte: int) -> str:
    return base64.b64encode(bytes([seed_byte]) * 32).decode("ascii")


def _sample_envelope(tag: str) -> str:
    return json.dumps(
        {
            "envelope_version": 2,
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(9),
            "sender_public_key": _sample_pubkey(1),
            "circle_id": "circle-rbac",
            "key_version": 1,
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"opaque-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


def _valid_cipher_payload(tag: str = "loc") -> dict:
    return {
        "key_version": 1,
        "algorithm": "AES-256-GCM",
        "nonce": base64.b64encode(b"123456789012").decode("ascii"),
        "ciphertext": base64.b64encode(f"opaque-encrypted-{tag}-payload".encode()).decode("ascii"),
        "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
    }


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_security_rbac.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-rbac99",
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


def _register_with_pubkey(
    client: TestClient, email: str, name: str, seed: int
) -> tuple[dict[str, str], str]:
    res = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "StrongPassword!2026", "full_name": name},
    )
    assert res.status_code == 201
    token = res.json()["access_token"]
    uid = res.json()["user"]["id"]
    headers = {"Authorization": f"Bearer {token}"}
    assert (
        client.put(
            "/api/v1/users/me/public-key",
            headers=headers,
            json={"public_key_b64": _sample_pubkey(seed)},
        ).status_code
        == 200
    )
    return headers, uid


def test_health_probe_duplicate_signup_and_invalid_jwt(client: TestClient) -> None:
    health = client.get("/health")
    assert health.status_code == 200
    assert health.json()["status"] == "ok"
    assert health.json()["database"] == "ok"

    # Invalid JWT returns 401
    bad_auth = client.get(
        "/api/v1/users/me",
        headers={"Authorization": "Bearer not-a-real-jwt"},
    )
    assert bad_auth.status_code == 401

    # Duplicate email returns 409 Conflict
    payload = {
        "email": "dup@example.com",
        "password": "StrongPassword!2026",
        "full_name": "First User",
    }
    assert client.post("/api/v1/auth/register", json=payload).status_code == 201
    dup = client.post("/api/v1/auth/register", json=payload)
    assert dup.status_code == 409


def test_rbac_matrix_pending_isolation_and_expired_invite(client: TestClient) -> None:
    owner_h, _ = _register_with_pubkey(client, "own@example.com", "Owner", 1)
    member_h, member_uid = _register_with_pubkey(client, "mem@example.com", "Member", 2)
    pending_h, pending_uid = _register_with_pubkey(client, "pend@example.com", "Pending", 3)
    outsider_h, _ = _register_with_pubkey(client, "out@example.com", "Outsider", 4)

    # Owner creates circle
    c_res = client.post(
        "/api/v1/circles",
        headers=owner_h,
        json={
            "name": "Family Circle",
            "encrypted_key_envelope": _sample_envelope("owner"),
        },
    )
    assert c_res.status_code == 201
    circle_id = c_res.json()["id"]
    invite_code = c_res.json()["invite_code"]

    # Member joins and is approved
    assert (
        client.post(
            "/api/v1/circles/join",
            headers=member_h,
            json={"invite_code": invite_code},
        ).status_code
        == 201
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_h).json()
    member_row = next(m for m in detail["members"] if m["user_id"] == member_uid)
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/members/{member_row['id']}/approve",
            headers=owner_h,
            json={"encrypted_key_envelope": _sample_envelope("member")},
        ).status_code
        == 200
    )

    # Pending user requests to join (NOT yet approved)
    assert (
        client.post(
            "/api/v1/circles/join",
            headers=pending_h,
            json={"invite_code": invite_code},
        ).status_code
        == 201
    )
    detail2 = client.get(f"/api/v1/circles/{circle_id}", headers=owner_h).json()
    pending_row = next(m for m in detail2["members"] if m["user_id"] == pending_uid)

    # Pending user and outsider MUST be blocked (403) from locations, zones, alerts
    for blocked_headers in (pending_h, outsider_h):
        assert (
            client.get(
                f"/api/v1/circles/{circle_id}/locations",
                headers=blocked_headers,
            ).status_code
            == 403
        )
        assert (
            client.put(
                f"/api/v1/circles/{circle_id}/location",
                headers=blocked_headers,
                json=_valid_cipher_payload(),
            ).status_code
            == 403
        )
        assert (
            client.get(
                f"/api/v1/circles/{circle_id}/zones",
                headers=blocked_headers,
            ).status_code
            == 403
        )
        assert (
            client.get(
                f"/api/v1/circles/{circle_id}/alerts",
                headers=blocked_headers,
            ).status_code
            == 403
        )

    # Non-owner active member MUST be blocked (403) from owner-only actions
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/members/{pending_row['id']}/approve",
            headers=member_h,
            json={"encrypted_key_envelope": _sample_envelope("forged")},
        ).status_code
        == 403
    )
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/members/{pending_row['id']}/reject",
            headers=member_h,
        ).status_code
        == 403
    )
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/invite/rotate",
            headers=member_h,
        ).status_code
        == 403
    )
    assert (
        client.delete(
            f"/api/v1/circles/{circle_id}",
            headers=member_h,
        ).status_code
        == 403
    )
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/rotate-key",
            headers=member_h,
            json={"member_envelopes": {member_uid: _sample_envelope("rot")}},
        ).status_code
        == 403
    )

    # Expired invite code returns 410 Gone
    from app.db.session import get_session_factory
    from app.models.circle import Circle

    db = get_session_factory()()
    try:
        circle = db.get(Circle, circle_id)
        assert circle is not None
        circle.invite_expires_at = datetime.now(timezone.utc) - timedelta(hours=1)
        db.commit()
    finally:
        db.close()

    expired_res = client.post(
        "/api/v1/circles/join",
        headers=outsider_h,
        json={"invite_code": invite_code},
    )
    assert expired_res.status_code == 410


def test_list_safety_events_sql_pagination_does_not_starve_caller(
    client: TestClient,
) -> None:
    """SP-013 regression: hidden events in peer's private circle must not crowd out caller's page."""
    alice_h, alice_uid = _register_with_pubkey(client, "alice_pg@example.com", "Alice", 1)
    bob_h, bob_uid = _register_with_pubkey(client, "bob_pg@example.com", "Bob", 2)

    # Shared Circle 1 (Alice + Bob)
    c1_res = client.post(
        "/api/v1/circles",
        headers=alice_h,
        json={
            "name": "Shared Circle",
            "encrypted_key_envelope": _sample_envelope("c1-owner"),
        },
    )
    assert c1_res.status_code == 201
    c1 = c1_res.json()
    assert (
        client.post(
            "/api/v1/circles/join",
            headers=bob_h,
            json={"invite_code": c1["invite_code"]},
        ).status_code
        == 201
    )
    c1_detail = client.get(f"/api/v1/circles/{c1['id']}", headers=alice_h).json()
    bob_row = next(m for m in c1_detail["members"] if m["user_id"] == bob_uid)
    assert (
        client.post(
            f"/api/v1/circles/{c1['id']}/members/{bob_row['id']}/approve",
            headers=alice_h,
            json={"encrypted_key_envelope": _sample_envelope("c1-bob")},
        ).status_code
        == 200
    )

    # Bob's Private Circle 2 (Alice is NOT a member)
    c2_res = client.post(
        "/api/v1/circles",
        headers=bob_h,
        json={
            "name": "Bob Private Circle",
            "encrypted_key_envelope": _sample_envelope("c2-owner"),
        },
    )
    assert c2_res.status_code == 201
    c2 = c2_res.json()

    # Alice posts 1 check-in first
    assert (
        client.post(
            "/api/v1/safety/check-in",
            headers=alice_h,
            json={"circle_id": c1["id"], "note": "Alice shared check-in"},
        ).status_code
        == 201
    )

    # Bob then posts 5 events scoped strictly to Private Circle 2
    for i in range(5):
        assert (
            client.post(
                "/api/v1/safety/check-in",
                headers=bob_h,
                json={
                    "circle_id": c2["id"],
                    "note": f"Bob private event {i}",
                    "client_event_id": f"bob-priv-{i}",
                },
            ).status_code
            == 201
        )

    # With limit=2, Alice MUST still receive her shared check-in and ZERO private c2 events!
    alice_feed = client.get("/api/v1/safety/events?limit=2", headers=alice_h)
    assert alice_feed.status_code == 200
    events = alice_feed.json()
    assert len(events) == 1
    assert events[0]["user_id"] == alice_uid
    assert events[0]["circle_id"] == c1["id"]
    assert all(ev["circle_id"] != c2["id"] for ev in events)
