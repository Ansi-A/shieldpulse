"""Real-time WebSocket live synchronization tests."""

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
            "ephemeral_public_key": _sample_pubkey(5),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"key-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_ws.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-777777",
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


def _register(client: TestClient, email: str, name: str, seed: int) -> str:
    res = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "StrongPassword!2026", "full_name": name},
    )
    assert res.status_code == 201
    token = res.json()["access_token"]
    pk = client.put(
        "/api/v1/users/me/public-key",
        headers={"Authorization": f"Bearer {token}"},
        json={"public_key_b64": _sample_pubkey(seed)},
    )
    assert pk.status_code == 200
    return token


def test_websocket_pushes_join_approval_and_encrypted_location_live(
    client: TestClient,
) -> None:
    owner_token = _register(client, "ws_owner@example.com", "Owner A", 1)
    member_token = _register(client, "ws_member@example.com", "Member B", 2)
    owner_headers = {"Authorization": f"Bearer {owner_token}"}
    member_headers = {"Authorization": f"Bearer {member_token}"}

    circle_res = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Live Sync Circle",
            "encrypted_key_envelope": _sample_envelope("owner"),
        },
    )
    assert circle_res.status_code == 201
    circle = circle_res.json()
    circle_id = circle["id"]

    with client.websocket_connect(
        "/api/v1/ws", headers=owner_headers
    ) as owner_ws:
        hello = owner_ws.receive_json()
        assert hello["type"] == "connected"

        # Heartbeat ping/pong
        owner_ws.send_json({"type": "ping"})
        assert owner_ws.receive_json() == {"type": "pong"}

        # Member requests to join -> owner receives live WS event immediately
        join_res = client.post(
            "/api/v1/circles/join",
            headers=member_headers,
            json={"invite_code": circle["invite_code"]},
        )
        assert join_res.status_code == 201
        join_evt = owner_ws.receive_json()
        assert join_evt["type"] == "circle.join_requested"
        assert join_evt["circle_id"] == circle_id

        # Find pending member id and connect member WebSocket
        detail = client.get(
            f"/api/v1/circles/{circle_id}", headers=owner_headers
        ).json()
        pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")

        with client.websocket_connect(
            "/api/v1/ws", headers=member_headers
        ) as member_ws:
            assert member_ws.receive_json()["type"] == "connected"

            # Owner approves -> BOTH owner & member receive live approval push
            approve_res = client.post(
                f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
                headers=owner_headers,
                json={"encrypted_key_envelope": _sample_envelope("member")},
            )
            assert approve_res.status_code == 200
            assert owner_ws.receive_json()["type"] == "circle.member_approved"
            assert member_ws.receive_json()["type"] == "circle.member_approved"

            # Member publishes encrypted location -> owner receives opaque packet live
            pub_res = client.put(
                f"/api/v1/circles/{circle_id}/location",
                headers=member_headers,
                json={
                    "key_version": 1,
                    "algorithm": "AES-256-GCM",
                    "nonce": base64.b64encode(b"abcdefghijkl").decode("ascii"),
                    "ciphertext": base64.b64encode(b"opaque-ciphertext").decode("ascii"),
                    "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
                },
            )
            assert pub_res.status_code == 200
            loc_evt = owner_ws.receive_json()
            assert loc_evt["type"] == "location.updated"
            assert loc_evt["circle_id"] == circle_id
            assert loc_evt["packet"]["algorithm"] == "AES-256-GCM"
            assert "latitude" not in loc_evt["packet"]


def test_websocket_rejects_query_token_and_supports_handshake_auth(
    client: TestClient,
) -> None:
    """SP-005: Reject JWT in URL query params, reject invalid tokens, allow header & auth handshake."""
    from starlette.websockets import WebSocketDisconnect

    token = _register(client, "ws_sec@example.com", "WS Security", 8)

    # 1. Query-string JWT MUST be rejected (never expose credentials in URLs/logs)
    with pytest.raises(WebSocketDisconnect) as exc_info:
        with client.websocket_connect(f"/api/v1/ws?token={token}") as ws:
            ws.receive_json()
    assert exc_info.value.code == 4401

    # 2. Invalid Bearer header MUST be rejected with 4401
    with pytest.raises(WebSocketDisconnect) as bad_exc:
        with client.websocket_connect(
            "/api/v1/ws", headers={"Authorization": "Bearer invalid.jwt.token"}
        ) as ws:
            ws.receive_json()
    assert bad_exc.value.code == 4401

    # 3. First-message auth handshake works without exposing token in URL
    with client.websocket_connect("/api/v1/ws") as ws:
        ws.send_json({"type": "auth", "token": token})
        hello = ws.receive_json()
        assert hello["type"] == "connected"
        ws.send_json({"type": "ping"})
        assert ws.receive_json() == {"type": "pong"}
