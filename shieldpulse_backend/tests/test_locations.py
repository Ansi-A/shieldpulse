"""Phase 3 end-to-end API tests for zero-knowledge encrypted location sharing."""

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


def _sample_location_packet(tag: str) -> dict[str, object]:
    return {
        "key_version": 1,
        "algorithm": "AES-256-GCM",
        "nonce": base64.b64encode(b"abcdefghijkl").decode("ascii"),
        "ciphertext": base64.b64encode(f"encrypted-coords-{tag}".encode()).decode(
            "ascii"
        ),
        "mac": base64.b64encode(b"fedcba9876543210").decode("ascii"),
    }


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_locations.db"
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


def _register_with_key(
    client: TestClient, email: str, name: str, seed: int
) -> dict[str, str]:
    res = client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "password": "StrongPassword!2026",
            "full_name": name,
        },
    )
    assert res.status_code == 201
    headers = {"Authorization": f"Bearer {res.json()['access_token']}"}
    pk = client.put(
        "/api/v1/users/me/public-key",
        headers=headers,
        json={"public_key_b64": _sample_pubkey(seed)},
    )
    assert pk.status_code == 200
    return headers


def test_encrypted_location_publish_fetch_and_delete(client: TestClient) -> None:
    owner_headers = _register_with_key(client, "owner@example.com", "Amina Owner", 1)
    pending_headers = _register_with_key(
        client, "pending@example.com", "Pending User", 2
    )

    circle_res = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Commute Circle",
            "encrypted_key_envelope": _sample_key_envelope("owner"),
        },
    )
    assert circle_res.status_code == 201
    circle = circle_res.json()
    circle_id = circle["id"]

    # Pending user requests to join (not yet approved)
    join_res = client.post(
        "/api/v1/circles/join",
        headers=pending_headers,
        json={"invite_code": circle["invite_code"]},
    )
    assert join_res.status_code == 201

    # Pending user cannot read or publish encrypted locations
    assert (
        client.get(
            f"/api/v1/circles/{circle_id}/locations",
            headers=pending_headers,
        ).status_code
        == 403
    )
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=pending_headers,
            json=_sample_location_packet("blocked"),
        ).status_code
        == 403
    )

    # Rejects invalid non-AES-256-GCM packet
    bad_packet = client.put(
        f"/api/v1/circles/{circle_id}/location",
        headers=owner_headers,
        json={
            "algorithm": "PLAINTEXT",
            "nonce": "short",
            "ciphertext": "lat=33.6,lng=73.0",
            "mac": "bad",
        },
    )
    assert bad_packet.status_code == 422

    # Owner publishes encrypted location packet
    pub_res = client.put(
        f"/api/v1/circles/{circle_id}/location",
        headers=owner_headers,
        json=_sample_location_packet("v1"),
    )
    assert pub_res.status_code == 200
    pub_body = pub_res.json()
    assert pub_body["algorithm"] == "AES-256-GCM"
    assert "latitude" not in pub_body
    assert "longitude" not in pub_body

    # Fetch returns the single opaque packet
    list_res = client.get(
        f"/api/v1/circles/{circle_id}/locations",
        headers=owner_headers,
    )
    assert list_res.status_code == 200
    packets = list_res.json()
    assert len(packets) == 1
    assert packets[0]["ciphertext"] == _sample_location_packet("v1")["ciphertext"]

    # Stop sharing erases ciphertext packet & resets member status to offline
    del_res = client.delete(
        f"/api/v1/circles/{circle_id}/location",
        headers=owner_headers,
    )
    assert del_res.status_code == 204

    list_after = client.get(
        f"/api/v1/circles/{circle_id}/locations",
        headers=owner_headers,
    )
    assert list_after.status_code == 200
    assert list_after.json() == []


def test_gps_updates_and_delete_preserve_emergency_and_separate_sharing_status(
    client: TestClient,
) -> None:
    """SP-001: Location updates/deletes must never overwrite emergency, attention, or safe status."""
    owner_headers = _register_with_key(client, "sos_gps@example.com", "Amina SOS", 1)

    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Emergency Integrity Circle",
            "encrypted_key_envelope": _sample_key_envelope("owner"),
        },
    ).json()
    circle_id = circle["id"]

    def _get_owner_member() -> dict[str, object]:
        detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
        return detail["members"][0]

    # 1. Initially offline and not sharing location
    member = _get_owner_member()
    assert member["safety_status"] == "offline"
    assert member["is_sharing_location"] is False
    assert member["location_updated_at"] is None

    # 2. Publishing GPS turns on is_sharing_location WITHOUT falsely declaring user "safe"
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
            json=_sample_location_packet("before-sos"),
        ).status_code
        == 200
    )
    member = _get_owner_member()
    assert member["is_sharing_location"] is True
    assert member["location_updated_at"] is not None
    assert member["safety_status"] == "offline"

    # 3. Trigger SOS -> safety_status becomes emergency
    assert (
        client.post(
            "/api/v1/safety/sos",
            headers=owner_headers,
            json={"include_emergency_note": True},
        ).status_code
        == 201
    )
    assert _get_owner_member()["safety_status"] == "emergency"

    # 4. Subsequent GPS updates during active SOS MUST NOT overwrite emergency -> safe
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
            json=_sample_location_packet("during-sos-1"),
        ).status_code
        == 200
    )
    member = _get_owner_member()
    assert member["safety_status"] == "emergency"
    assert member["is_sharing_location"] is True

    # 5. Stopping GPS during active SOS MUST clear location sharing ONLY, leaving emergency intact
    assert (
        client.delete(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
        ).status_code
        == 204
    )
    member = _get_owner_member()
    assert member["safety_status"] == "emergency"
    assert member["is_sharing_location"] is False
    assert member["location_updated_at"] is None

    # 6. Explicitly resolve SOS -> safety_status transitions to safe
    assert (
        client.post(
            "/api/v1/safety/sos/resolve",
            headers=owner_headers,
            json={"resolution_note": "Safe now"},
        ).status_code
        == 200
    )
    assert _get_owner_member()["safety_status"] == "safe"

    # 7. Publishing & deleting GPS while safe MUST NOT reset safe -> offline
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
            json=_sample_location_packet("while-safe"),
        ).status_code
        == 200
    )
    assert (
        client.delete(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
        ).status_code
        == 204
    )
    member = _get_owner_member()
    assert member["safety_status"] == "safe"
    assert member["is_sharing_location"] is False

    # 8. Attention (overdue check-in) MUST NOT be overwritten by GPS publish or delete
    assert (
        client.post(
            "/api/v1/safety/check-in/overdue",
            headers=owner_headers,
            json={},
        ).status_code
        == 201
    )
    assert _get_owner_member()["safety_status"] == "attention"

    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
            json=_sample_location_packet("while-attention"),
        ).status_code
        == 200
    )
    assert _get_owner_member()["safety_status"] == "attention"
    assert (
        client.delete(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
        ).status_code
        == 204
    )
    assert _get_owner_member()["safety_status"] == "attention"

    # SP-004: Mismatched key_version rejected with 409 Conflict
    stale_packet = _sample_location_packet("wrong-version")
    stale_packet["key_version"] = 99
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=owner_headers,
            json=stale_packet,
        ).status_code
        == 409
    )


def test_bidirectional_two_user_live_location_synchronization(
    client: TestClient,
) -> None:
    """SP-010: Verify BOTH approved members see each other's encrypted locations via WS & REST."""
    owner_headers = _register_with_key(client, "bi_owner@example.com", "Parent A", 31)
    member_headers = _register_with_key(client, "bi_member@example.com", "Son B", 32)

    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Bidirectional Sync Circle",
            "encrypted_key_envelope": _sample_key_envelope("owner"),
        },
    ).json()
    circle_id = circle["id"]

    # Member joins and Owner approves
    assert (
        client.post(
            "/api/v1/circles/join",
            headers=member_headers,
            json={"invite_code": circle["invite_code"]},
        ).status_code
        == 201
    )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    pending_id = next(m["id"] for m in detail["members"] if m["status"] == "pending")
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/members/{pending_id}/approve",
            headers=owner_headers,
            json={"encrypted_key_envelope": _sample_key_envelope("member")},
        ).status_code
        == 200
    )

    with (
        client.websocket_connect("/api/v1/ws", headers=owner_headers) as owner_ws,
        client.websocket_connect("/api/v1/ws", headers=member_headers) as member_ws,
    ):
        assert owner_ws.receive_json()["type"] == "connected"
        assert member_ws.receive_json()["type"] == "connected"

        # 1. Parent A shares encrypted location -> Son B receives live WS packet
        parent_pkt = _sample_location_packet("parent-home")
        assert (
            client.put(
                f"/api/v1/circles/{circle_id}/location",
                headers=owner_headers,
                json=parent_pkt,
            ).status_code
            == 200
        )
        assert owner_ws.receive_json()["type"] == "location.updated"
        son_sees_parent = member_ws.receive_json()
        assert son_sees_parent["type"] == "location.updated"
        assert son_sees_parent["packet"]["full_name"] == "Parent A"
        assert son_sees_parent["packet"]["ciphertext"] == parent_pkt["ciphertext"]

        # 2. Son B shares encrypted location -> Parent A receives live WS packet
        son_pkt = _sample_location_packet("son-nutech")
        assert (
            client.put(
                f"/api/v1/circles/{circle_id}/location",
                headers=member_headers,
                json=son_pkt,
            ).status_code
            == 200
        )
        parent_sees_son = owner_ws.receive_json()
        assert parent_sees_son["type"] == "location.updated"
        assert parent_sees_son["packet"]["full_name"] == "Son B"
        assert parent_sees_son["packet"]["ciphertext"] == son_pkt["ciphertext"]
        assert member_ws.receive_json()["type"] == "location.updated"

        # 3. Both REST views return BOTH members' opaque packets simultaneously
        owner_list = client.get(
            f"/api/v1/circles/{circle_id}/locations", headers=owner_headers
        ).json()
        member_list = client.get(
            f"/api/v1/circles/{circle_id}/locations", headers=member_headers
        ).json()
        assert {p["full_name"] for p in owner_list} == {"Parent A", "Son B"}
        assert {p["full_name"] for p in member_list} == {"Parent A", "Son B"}

        # 4. Parent A stops sharing -> Son B receives location.stopped & still sees own packet
        assert (
            client.delete(
                f"/api/v1/circles/{circle_id}/location", headers=owner_headers
            ).status_code
            == 204
        )
        assert owner_ws.receive_json()["type"] == "location.stopped"
        stop_evt = member_ws.receive_json()
        assert stop_evt["type"] == "location.stopped"

        after_stop = client.get(
            f"/api/v1/circles/{circle_id}/locations", headers=member_headers
        ).json()
        assert [p["full_name"] for p in after_stop] == ["Son B"]
