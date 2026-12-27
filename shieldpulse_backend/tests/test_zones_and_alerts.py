"""Phase 6 API & WebSocket tests for zero-knowledge Encrypted Safe Zones & Alerts."""

import base64
import json
import os
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


def _sample_pubkey(seed: int) -> str:
    return base64.b64encode(bytes([seed]) * 32).decode("ascii")


def _sample_key_envelope(tag: str) -> str:
    return json.dumps(
        {
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(13),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"key-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


def _sample_aes_packet(tag: str) -> dict[str, object]:
    return {
        "key_version": 1,
        "algorithm": "AES-256-GCM",
        "nonce": base64.b64encode(b"abcdefghijkl").decode("ascii"),
        "ciphertext": base64.b64encode(f"cipher-{tag}".encode()).decode("ascii"),
        "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
    }


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_zones.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-222222",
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
    client: TestClient, email: str, name: str, seed: int
) -> tuple[str, dict[str, str]]:
    res = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": "StrongPassword!2026", "full_name": name},
    )
    assert res.status_code == 201
    token = res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}
    assert (
        client.put(
            "/api/v1/users/me/public-key",
            headers=headers,
            json={"public_key_b64": _sample_pubkey(seed)},
        ).status_code
        == 200
    )
    return token, headers


def test_encrypted_zones_and_decrypt_then_trigger_alerts(client: TestClient) -> None:
    parent_token, parent_headers = _register_user(
        client, "parent@example.com", "Parent", 1
    )
    _, son_headers = _register_user(client, "son@example.com", "Son", 2)
    _, stranger_headers = _register_user(client, "outsider@example.com", "Outsider", 3)

    circle = client.post(
        "/api/v1/circles",
        headers=parent_headers,
        json={
            "name": "Home & Uni",
            "encrypted_key_envelope": _sample_key_envelope("parent"),
        },
    ).json()
    circle_id = circle["id"]

    client.post(
        "/api/v1/circles/join",
        headers=son_headers,
        json={"invite_code": circle["invite_code"]},
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=parent_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    client.post(
        f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
        headers=parent_headers,
        json={"encrypted_key_envelope": _sample_key_envelope("son")},
    )

    with client.websocket_connect(
        "/api/v1/ws", headers=parent_headers
    ) as parent_ws:
        assert parent_ws.receive_json()["type"] == "connected"

        # 1. Parent creates an AES-256-GCM encrypted Safe Zone
        zone_res = client.post(
            f"/api/v1/circles/{circle_id}/zones",
            headers=parent_headers,
            json=_sample_aes_packet("nutech-polygon"),
        )
        assert zone_res.status_code == 201
        zone_body = zone_res.json()
        zone_id = zone_body["id"]
        assert zone_body["algorithm"] == "AES-256-GCM"
        assert "name" not in zone_body
        assert "latitude" not in zone_body

        ws_zone_evt = parent_ws.receive_json()
        assert ws_zone_evt["type"] == "zone.updated"
        assert ws_zone_evt["zone_id"] == zone_id

        # Stranger blocked from viewing encrypted zones
        assert (
            client.get(
                f"/api/v1/circles/{circle_id}/zones", headers=stranger_headers
            ).status_code
            == 403
        )

        # 2. Son's device publishes an encrypted zone-exit alert -> Parent receives live WS ciphertext
        alert_payload = {
            **_sample_aes_packet("left-nutech-alert"),
            "client_event_id": "alt-idempotent-999999",
        }
        alert_res = client.post(
            f"/api/v1/circles/{circle_id}/alerts",
            headers=son_headers,
            json=alert_payload,
        )
        assert alert_res.status_code == 201
        alert_body = alert_res.json()
        assert alert_body["algorithm"] == "AES-256-GCM"
        assert "title" not in alert_body
        assert "body" not in alert_body

        # SP-008: Retrying the same client_event_id returns 200 without duplicating rows
        dup_alert = client.post(
            f"/api/v1/circles/{circle_id}/alerts",
            headers=son_headers,
            json=alert_payload,
        )
        assert dup_alert.status_code == 200
        assert dup_alert.json()["id"] == alert_body["id"]

        ws_alert = parent_ws.receive_json()
        assert ws_alert["type"] == "alert.encrypted"
        assert ws_alert["alert"]["id"] == alert_body["id"]
        assert ws_alert["alert"]["ciphertext"] == _sample_aes_packet("left-nutech-alert")["ciphertext"]

        # 3. Alert history lists the opaque packet
        alerts_list = client.get(
            f"/api/v1/circles/{circle_id}/alerts", headers=parent_headers
        ).json()
        assert len(alerts_list) == 1

        # 4. Parent deletes Safe Zone -> broadcasts zone.updated
        del_res = client.delete(
            f"/api/v1/circles/{circle_id}/zones/{zone_id}",
            headers=parent_headers,
        )
        assert del_res.status_code == 204
        assert parent_ws.receive_json()["type"] == "zone.updated"
