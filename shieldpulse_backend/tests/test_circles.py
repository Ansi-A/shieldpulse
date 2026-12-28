"""Phase 2 end-to-end API tests for Trusted Safety Circles & Zero-Knowledge Key Envelopes."""

import base64
import json
import os
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


def _sample_pubkey(seed_byte: int) -> str:
    return base64.b64encode(bytes([seed_byte]) * 32).decode("ascii")


def _sample_envelope(tag: str) -> str:
    return json.dumps(
        {
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(7),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(f"opaque-cipher-{tag}".encode()).decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_circles.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-654321",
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
    client: TestClient, email: str, full_name: str, pubkey_seed: int
) -> tuple[dict[str, str], str]:
    res = client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "password": "StrongPassword!2026",
            "full_name": full_name,
        },
    )
    assert res.status_code == 201
    token = res.json()["access_token"]
    user_id = res.json()["user"]["id"]
    headers = {"Authorization": f"Bearer {token}"}

    pk_res = client.put(
        "/api/v1/users/me/public-key",
        headers=headers,
        json={"public_key_b64": _sample_pubkey(pubkey_seed)},
    )
    assert pk_res.status_code == 200
    assert pk_res.json()["public_key_b64"] == _sample_pubkey(pubkey_seed)
    return headers, user_id


def test_circle_zero_knowledge_lifecycle(client: TestClient) -> None:
    owner_headers, _ = _register_user(client, "owner@example.com", "Amina Owner", 1)
    member_headers, member_uid = _register_user(
        client, "member@example.com", "Bilal Member", 2
    )
    other_headers, _ = _register_user(client, "other@example.com", "Sana Reject", 3)

    # 1. Rejects non-envelope / plaintext key submissions
    bad_create = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Family Circle",
            "encrypted_key_envelope": "plaintext-raw-key-not-allowed",
        },
    )
    assert bad_create.status_code == 422

    # 2. Owner creates circle with encrypted key envelope
    owner_envelope = _sample_envelope("owner")
    create_res = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Family Safety",
            "description": "Home & commute check-ins",
            "encrypted_key_envelope": owner_envelope,
        },
    )
    assert create_res.status_code == 201
    circle = create_res.json()
    circle_id = circle["id"]
    invite_code = circle["invite_code"]
    assert invite_code.startswith("SP-")
    assert circle["my_role"] == "owner"
    assert circle["my_status"] == "active"
    assert circle["my_encrypted_key_envelope"] == owner_envelope
    assert circle["active_member_count"] == 1
    assert circle["pending_member_count"] == 0

    # 3. Member requests to join via invite code -> pending, no key envelope yet
    join_res = client.post(
        "/api/v1/circles/join",
        headers=member_headers,
        json={"invite_code": invite_code.lower()},
    )
    assert join_res.status_code == 201
    join_body = join_res.json()
    assert join_body["my_status"] == "pending"
    assert join_body["my_encrypted_key_envelope"] is None
    assert join_body["invite_code"] is None

    # 4. Third user also requests to join (will be rejected)
    other_join = client.post(
        "/api/v1/circles/join",
        headers=other_headers,
        json={"invite_code": invite_code},
    )
    assert other_join.status_code == 201

    # 5. Owner inspects circle detail and sees both pending requests + their public keys
    detail_res = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers)
    assert detail_res.status_code == 200
    detail = detail_res.json()
    assert detail["active_member_count"] == 1
    assert detail["pending_member_count"] == 2

    pending_members = [m for m in detail["members"] if m["status"] == "pending"]
    bilal_req = next(m for m in pending_members if m["user_id"] == member_uid)
    sana_req = next(m for m in pending_members if m["user_id"] != member_uid)
    assert bilal_req["public_key_b64"] == _sample_pubkey(2)

    # 6. Owner rejects Sana's request
    reject_res = client.post(
        f"/api/v1/circles/{circle_id}/members/{sana_req['id']}/reject",
        headers=owner_headers,
    )
    assert reject_res.status_code == 200
    assert reject_res.json()["pending_member_count"] == 1

    # 7. Owner approves Bilal and uploads Bilal's encrypted key envelope
    member_envelope = _sample_envelope("bilal")
    approve_res = client.post(
        f"/api/v1/circles/{circle_id}/members/{bilal_req['id']}/approve",
        headers=owner_headers,
        json={"encrypted_key_envelope": member_envelope},
    )
    assert approve_res.status_code == 200
    assert approve_res.json()["active_member_count"] == 2
    assert approve_res.json()["pending_member_count"] == 0

    # 8. Bilal fetches circle detail and receives ONLY his own encrypted envelope
    member_detail = client.get(f"/api/v1/circles/{circle_id}", headers=member_headers)
    assert member_detail.status_code == 200
    member_body = member_detail.json()
    assert member_body["my_status"] == "active"
    assert member_body["my_encrypted_key_envelope"] == member_envelope
    assert member_body["invite_code"] == invite_code

    # 9. Owner rotates invite code
    rotate_res = client.post(
        f"/api/v1/circles/{circle_id}/invite/rotate",
        headers=owner_headers,
    )
    assert rotate_res.status_code == 200
    assert rotate_res.json()["invite_code"] != invite_code

    # 10. Non-owner leaves circle; owner deletes circle
    leave_res = client.post(
        f"/api/v1/circles/{circle_id}/leave",
        headers=member_headers,
    )
    assert leave_res.status_code == 204

    delete_res = client.delete(
        f"/api/v1/circles/{circle_id}",
        headers=owner_headers,
    )
    assert delete_res.status_code == 204

    list_after = client.get("/api/v1/circles", headers=owner_headers)
    assert list_after.status_code == 200
    assert list_after.json() == []


def test_envelope_validation_rejects_malformed_lengths_and_accepts_v2(
    client: TestClient,
) -> None:
    """SP-004: Reject invalid nonce/MAC/pubkey lengths and accept authenticated v2 envelopes."""
    owner_headers, _ = _register_user(client, "v2_owner@example.com", "V2 Owner", 4)

    # Short nonce (4 bytes instead of 12) rejected with 422
    bad_nonce = json.dumps(
        {
            "envelope_version": 2,
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "sender_public_key": _sample_pubkey(4),
            "ephemeral_public_key": _sample_pubkey(7),
            "nonce": base64.b64encode(b"1234").decode("ascii"),
            "ciphertext": base64.b64encode(b"opaque-v2").decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )
    assert (
        client.post(
            "/api/v1/circles",
            headers=owner_headers,
            json={"name": "Bad Nonce Circle", "encrypted_key_envelope": bad_nonce},
        ).status_code
        == 422
    )

    # v2 missing sender_public_key rejected with 422
    missing_sender = json.dumps(
        {
            "envelope_version": 2,
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "ephemeral_public_key": _sample_pubkey(7),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(b"opaque-v2").decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )
    assert (
        client.post(
            "/api/v1/circles",
            headers=owner_headers,
            json={"name": "Missing Sender", "encrypted_key_envelope": missing_sender},
        ).status_code
        == 422
    )

    # Valid v2 envelope accepted and summary exposes owner_public_key_b64
    valid_v2 = json.dumps(
        {
            "envelope_version": 2,
            "algorithm": "X25519-HKDF-SHA256-AES256-GCM",
            "sender_public_key": _sample_pubkey(4),
            "key_version": 1,
            "ephemeral_public_key": _sample_pubkey(7),
            "nonce": base64.b64encode(b"123456789012").decode("ascii"),
            "ciphertext": base64.b64encode(b"opaque-v2-cipher").decode("ascii"),
            "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
        }
    )
    ok_res = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={"name": "Valid V2 Circle", "encrypted_key_envelope": valid_v2},
    )
    assert ok_res.status_code == 201
    assert ok_res.json()["owner_public_key_b64"] == _sample_pubkey(4)


def test_member_removal_clears_location_and_atomic_key_rotation(
    client: TestClient,
) -> None:
    """SP-003: Verify removal deletes location packet and atomic key rotation increments key_version."""
    owner_headers, owner_uid = _register_user(
        client, "rot_owner@example.com", "Rot Owner", 1
    )
    keep_headers, keep_uid = _register_user(
        client, "rot_keep@example.com", "Rot Keep", 2
    )
    removed_headers, removed_uid = _register_user(
        client, "rot_remove@example.com", "Rot Remove", 3
    )

    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={
            "name": "Rotation Circle",
            "encrypted_key_envelope": _sample_envelope("owner-v1"),
        },
    ).json()
    circle_id = circle["id"]
    invite = circle["invite_code"]

    # Both members join & get approved
    for hdrs, tag in ((keep_headers, "keep-v1"), (removed_headers, "rem-v1")):
        assert (
            client.post(
                "/api/v1/circles/join", headers=hdrs, json={"invite_code": invite}
            ).status_code
            == 201
        )
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    for m in detail["members"]:
        if m["status"] == "pending":
            assert (
                client.post(
                    f"/api/v1/circles/{circle_id}/members/{m['id']}/approve",
                    headers=owner_headers,
                    json={"encrypted_key_envelope": _sample_envelope(m["user_id"])},
                ).status_code
                == 200
            )

    # Removed member publishes an encrypted location under v1
    loc_v1 = {
        "key_version": 1,
        "algorithm": "AES-256-GCM",
        "nonce": base64.b64encode(b"abcdefghijkl").decode("ascii"),
        "ciphertext": base64.b64encode(b"removed-loc-v1").decode("ascii"),
        "mac": base64.b64encode(b"0123456789abcdef").decode("ascii"),
    }
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=removed_headers,
            json=loc_v1,
        ).status_code
        == 200
    )

    # Owner removes member -> their stored encrypted location MUST also be deleted
    detail = client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()
    removed_member_id = next(
        m["id"] for m in detail["members"] if m["user_id"] == removed_uid
    )
    del_res = client.delete(
        f"/api/v1/circles/{circle_id}/members/{removed_member_id}",
        headers=owner_headers,
    )
    assert del_res.status_code == 200
    locs_after_remove = client.get(
        f"/api/v1/circles/{circle_id}/locations", headers=owner_headers
    ).json()
    assert locs_after_remove == []

    # Incomplete rotation (missing active member keep_uid) rejected atomically (400)
    partial_rot = client.post(
        f"/api/v1/circles/{circle_id}/rotate-key",
        headers=owner_headers,
        json={"member_envelopes": {owner_uid: _sample_envelope("owner-v2")}},
    )
    assert partial_rot.status_code == 400
    assert (
        client.get(f"/api/v1/circles/{circle_id}", headers=owner_headers).json()[
            "key_version"
        ]
        == 1
    )

    # Non-owner cannot rotate key (403)
    assert (
        client.post(
            f"/api/v1/circles/{circle_id}/rotate-key",
            headers=keep_headers,
            json={
                "member_envelopes": {
                    owner_uid: _sample_envelope("o2"),
                    keep_uid: _sample_envelope("k2"),
                }
            },
        ).status_code
        == 403
    )

    # Complete rotation succeeds -> key_version becomes 2, remaining member gets v2 envelope
    rot_res = client.post(
        f"/api/v1/circles/{circle_id}/rotate-key",
        headers=owner_headers,
        json={
            "member_envelopes": {
                owner_uid: _sample_envelope("owner-v2"),
                keep_uid: _sample_envelope("keep-v2"),
            }
        },
    )
    assert rot_res.status_code == 200
    assert rot_res.json()["key_version"] == 2

    keep_detail = client.get(
        f"/api/v1/circles/{circle_id}", headers=keep_headers
    ).json()
    assert keep_detail["key_version"] == 2
    assert keep_detail["my_encrypted_key_envelope"] == _sample_envelope("keep-v2")

    # Removed member is blocked (403) and old v1 packets are rejected (409)
    assert (
        client.get(f"/api/v1/circles/{circle_id}/locations", headers=removed_headers).status_code
        == 403
    )
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=keep_headers,
            json=loc_v1,
        ).status_code
        == 409
    )
    loc_v2 = {**loc_v1, "key_version": 2}
    assert (
        client.put(
            f"/api/v1/circles/{circle_id}/location",
            headers=keep_headers,
            json=loc_v2,
        ).status_code
        == 200
    )


def test_face_to_face_signed_approval_auto_activates_and_rejects_forged(
    client: TestClient,
) -> None:
    """Owner-signed HMAC face-to-face QR auto-activates joiner with zero second approval."""
    import hashlib
    import hmac
    import time

    owner_headers, _ = _register_user(client, "f2f_owner@example.com", "F2F Owner", 11)
    joiner_headers, _ = _register_user(client, "f2f_join@example.com", "F2F Joiner", 12)
    attacker_headers, _ = _register_user(client, "f2f_bad@example.com", "F2F Attacker", 13)

    owner_env = _sample_envelope("owner-f2f-secret")
    circle = client.post(
        "/api/v1/circles",
        headers=owner_headers,
        json={"name": "F2F Vault", "encrypted_key_envelope": owner_env},
    ).json()
    cid = circle["id"]
    invite = circle["invite_code"]
    exp = int(time.time()) + 300

    # 1. Forged proof is rejected with 403
    forged = client.post(
        "/api/v1/circles/join",
        headers=attacker_headers,
        json={
            "invite_code": invite,
            "direct_approval_exp": exp,
            "direct_approval_proof": "A" * 43,
        },
    )
    assert forged.status_code == 403

    # 2. Expired proof (>24h old) is rejected with 410
    old_exp = int(time.time()) - 90000
    old_mac = hmac.new(
        owner_env.encode("utf-8"),
        f"sp-f2f-v1:{cid}:{invite}:1:{old_exp}".encode("utf-8"),
        hashlib.sha256,
    ).digest()
    old_proof = base64.urlsafe_b64encode(old_mac).decode("ascii").rstrip("=")
    expired = client.post(
        "/api/v1/circles/join",
        headers=attacker_headers,
        json={
            "invite_code": invite,
            "direct_approval_exp": old_exp,
            "direct_approval_proof": old_proof,
        },
    )
    assert expired.status_code == 410

    # 3. Valid owner-signed proof activates immediately (status == active, no second approval!)
    valid_mac = hmac.new(
        owner_env.encode("utf-8"),
        f"sp-f2f-v1:{cid}:{invite}:1:{exp}".encode("utf-8"),
        hashlib.sha256,
    ).digest()
    valid_proof = base64.urlsafe_b64encode(valid_mac).decode("ascii").rstrip("=")
    self_env = _sample_envelope("joiner-self-backup")
    ok = client.post(
        "/api/v1/circles/join",
        headers=joiner_headers,
        json={
            "invite_code": invite,
            "direct_approval_exp": exp,
            "direct_approval_proof": valid_proof,
            "self_encrypted_key_envelope": self_env,
        },
    )
    assert ok.status_code == 201
    body = ok.json()
    assert body["my_status"] == "active"
    assert body["my_encrypted_key_envelope"] == self_env
