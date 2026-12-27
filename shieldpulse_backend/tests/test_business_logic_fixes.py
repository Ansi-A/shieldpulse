"""Verification tests for all 6 business-logic hardening fixes + targeted live ping."""

import base64
import json
import os
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


def _sample_pubkey(seed_byte: int) -> str:
    return base64.b64encode(bytes([seed_byte]) * 32).decode("ascii")


def _sample_key_envelope(tag: str) -> str:
    return json.dumps(
        {
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(9),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"key-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_business_logic.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-555555",
    )
    monkeypatch.setenv("APP_ENV", "test")

    from app.core.config import get_settings
    from app.core.rate_limit import live_ping_rate_limiter
    from app.db import session as db_session

    get_settings.cache_clear()
    live_ping_rate_limiter.reset()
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


def _register(client: TestClient, email: str, name: str, seed: int) -> tuple[dict[str, str], str]:
    res = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "StrongPassword!2026", "full_name": name},
    )
    assert res.status_code == 201
    data = res.json()
    headers = {"Authorization": f"Bearer {data['access_token']}"}
    pk = client.put(
        "/api/v1/users/me/public-key",
        headers=headers,
        json={"public_key_b64": _sample_pubkey(seed)},
    )
    assert pk.status_code == 200
    return headers, data["user"]["id"]


def _create_circle_with_peer(
    client: TestClient,
    owner_headers: dict[str, str],
    peer_headers: dict[str, str],
    name: str,
) -> str:
    c_res = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={"name": name, "encrypted_key_envelope": _sample_key_envelope("owner")},
    )
    assert c_res.status_code == 201
    circle = c_res.json()
    join = client.post(
        "/api/v1/circles/join",
        headers=peer_headers,
        json={"invite_code": circle["invite_code"]},
    )
    assert join.status_code == 201
    detail = client.get(f"/api/v1/circles/{circle['id']}", headers=owner_headers).json()
    pending = next(m for m in detail["members"] if m["status"] == "pending")
    approve = client.post(
        f"/api/v1/circles/{circle['id']}/members/{pending['id']}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": _sample_key_envelope("peer")},
    )
    assert approve.status_code == 200
    return circle["id"]


def test_shutdown_gasp_can_be_acknowledged_and_resolved(client: TestClient) -> None:
    """Fix #1: Forced power-off / shutdown-gasp alerts can be acknowledged and resolved."""
    owner_h, _ = _register(client, "owner1@example.com", "Owner One", 1)
    peer_h, _ = _register(client, "peer1@example.com", "Peer One", 2)
    _create_circle_with_peer(client, owner_h, peer_h, "Family 1")

    gasp = client.post(
        "/api/v1/safety/shutdown-gasp",
        headers=owner_h,
        json={"battery_percent": 62, "is_charging": False, "monitoring_mode": "sos"},
    )
    assert gasp.status_code == 201
    gasp_id = gasp.json()["id"]

    # Peer can acknowledge the shutdown-gasp emergency
    ack = client.post(
        f"/api/v1/safety/sos/{gasp_id}/acknowledge",
        headers=peer_h,
        json={"note": "Calling you now"},
    )
    assert ack.status_code == 200
    assert ack.json()["delivery_state"] == "acknowledged_by_recipient"

    # Sender can resolve the shutdown-gasp emergency
    res = client.post(
        f"/api/v1/safety/sos/{gasp_id}/resolve",
        headers=owner_h,
        json={"resolution_note": "Phone restarted safely"},
    )
    assert res.status_code == 200
    assert res.json()["safety_status"] == "safe"


def test_server_enforces_max_5_active_sos_cap(client: TestClient) -> None:
    """Fix #2: Backend enforces max 5 unresolved SOS alerts per user."""
    user_h, _ = _register(client, "cap@example.com", "Cap User", 3)
    for i in range(5):
        r = client.post(
            "/api/v1/safety/sos",
            headers=user_h,
            json={"note": f"SOS #{i + 1}"},
        )
        assert r.status_code == 201

    sixth = client.post(
        "/api/v1/safety/sos",
        headers=user_h,
        json={"note": "SOS #6 should be blocked"},
    )
    assert sixth.status_code == 429


def test_per_circle_sos_resolution_keeps_sibling_circle_emergency(
    client: TestClient,
) -> None:
    """Fix #3: Resolving Circle A's SOS clears Circle A while Circle B stays emergency."""
    owner_h, owner_id = _register(client, "scoped@example.com", "Scoped Owner", 4)
    peer_h, _ = _register(client, "peer_s@example.com", "Scoped Peer", 5)
    circle_a = _create_circle_with_peer(client, owner_h, peer_h, "Circle A")
    circle_b = _create_circle_with_peer(client, owner_h, peer_h, "Circle B")

    sos_a = client.post(
        "/api/v1/safety/sos",
        headers=owner_h,
        json={"circle_id": circle_a, "note": "SOS in A"},
    )
    sos_b = client.post(
        "/api/v1/safety/sos",
        headers=owner_h,
        json={"circle_id": circle_b, "note": "SOS in B"},
    )
    assert sos_a.status_code == 201 and sos_b.status_code == 201

    # Resolve only Circle A's SOS
    res_a = client.post(
        f"/api/v1/safety/sos/{sos_a.json()['id']}/resolve",
        headers=owner_h,
        json={},
    )
    assert res_a.status_code == 200

    detail_a = client.get(f"/api/v1/circles/{circle_a}", headers=owner_h).json()
    detail_b = client.get(f"/api/v1/circles/{circle_b}", headers=owner_h).json()
    me_a = next(m for m in detail_a["members"] if m["user_id"] == owner_id)
    me_b = next(m for m in detail_b["members"] if m["user_id"] == owner_id)
    assert me_a["safety_status"] == "safe"
    assert me_b["safety_status"] == "emergency"


def test_audio_clue_quota_and_sliding_window_rate_limiter(client: TestClient) -> None:
    """Fix #4 & #5: Max 3 audio clues per SOS + sliding-window rate limiter works."""
    from app.core.rate_limit import SlidingWindowRateLimiter

    limiter = SlidingWindowRateLimiter(max_requests=2, window_seconds=60.0)
    assert limiter.check_and_record("ip:1", now=100.0) is True
    assert limiter.check_and_record("ip:1", now=110.0) is True
    assert limiter.check_and_record("ip:1", now=120.0) is False
    assert limiter.check_and_record("ip:1", now=161.0) is True

    owner_h, _ = _register(client, "audio@example.com", "Audio User", 6)
    peer_h, _ = _register(client, "audiopeer@example.com", "Audio Peer", 7)
    circle_id = _create_circle_with_peer(client, owner_h, peer_h, "Audio Circle")
    sos_id = client.post(
        "/api/v1/safety/sos",
        headers=owner_h,
        json={"circle_id": circle_id, "note": "SOS with audio"},
    ).json()["id"]

    clue_body = {
        "circle_id": circle_id,
        "key_version": 1,
        "algorithm": "AES-256-GCM",
        "nonce_b64": base64.b64encode(b"123456789012").decode("ascii"),
        "ciphertext_b64": base64.b64encode(b"encrypted-audio-bytes").decode("ascii"),
        "mac_b64": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        "duration_seconds": 15,
        "byte_size": 21,
    }
    for _ in range(3):
        r = client.post(
            f"/api/v1/safety/sos/{sos_id}/audio-clues",
            headers=owner_h,
            json=clue_body,
        )
        assert r.status_code == 201
    fourth = client.post(
        f"/api/v1/safety/sos/{sos_id}/audio-clues",
        headers=owner_h,
        json=clue_body,
    )
    assert fourth.status_code == 429


def test_circle_ownership_transfer_and_targeted_live_location_ping(
    client: TestClient,
) -> None:
    """Fix #6 + Single-person manual Live Now location ping."""
    owner_h, _ = _register(client, "own6@example.com", "Original Owner", 8)
    peer_h, peer_id = _register(client, "peer6@example.com", "Trusted Peer", 9)
    circle_id = _create_circle_with_peer(client, owner_h, peer_h, "Transfer Circle")

    # Targeted Live Now ping to single peer succeeds, immediate repeat hits 10s limit
    ping1 = client.post(
        f"/api/v1/circles/{circle_id}/members/{peer_id}/request-location",
        headers=owner_h,
    )
    assert ping1.status_code == 202
    assert ping1.json()["target_user_id"] == peer_id

    ping2 = client.post(
        f"/api/v1/circles/{circle_id}/members/{peer_id}/request-location",
        headers=owner_h,
    )
    assert ping2.status_code == 429

    # Transfer ownership to peer -> original owner can now leave without deleting circle
    xfer = client.post(
        f"/api/v1/circles/{circle_id}/transfer-ownership",
        headers=owner_h,
        json={"new_owner_user_id": peer_id},
    )
    assert xfer.status_code == 200
    assert xfer.json()["owner_id"] == peer_id

    leave = client.post(f"/api/v1/circles/{circle_id}/leave", headers=owner_h)
    assert leave.status_code == 204

    # Circle still exists for the new owner!
    after = client.get(f"/api/v1/circles/{circle_id}", headers=peer_h)
    assert after.status_code == 200
    assert after.json()["my_role"] == "owner"
