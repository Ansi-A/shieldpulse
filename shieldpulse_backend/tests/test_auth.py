"""Phase 1 end-to-end API tests for authentication and profile endpoints."""

import os
from pathlib import Path
from typing import Iterator

import pytest
from fastapi.testclient import TestClient


@pytest.fixture()
def client(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    db_file = tmp_path / "test_shieldpulse.db"
    monkeypatch.setenv("DATABASE_URL", f"sqlite:///{db_file}")
    monkeypatch.setenv(
        "JWT_SECRET_KEY",
        "test-only-secret-key-with-more-than-thirty-two-characters-123456",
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


def test_health_check(client: TestClient) -> None:
    response = client.get("/health")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert body["service"] == "shieldpulse-core"


def test_register_login_and_profile_flow(client: TestClient) -> None:
    # 1. Register new account
    register_res = client.post(
        "/api/v1/auth/register",
        json={
            "email": "Amina@Example.com",
            "password": "StrongPassword!2026",
            "full_name": "Amina Khan",
        },
    )
    assert register_res.status_code == 201
    reg_body = register_res.json()
    assert reg_body["token_type"] == "bearer"
    assert reg_body["access_token"]
    assert reg_body["user"]["email"] == "amina@example.com"
    assert reg_body["user"]["full_name"] == "Amina Khan"
    assert reg_body["user"]["profile_completed"] is False

    # 2. Duplicate registration rejected
    dup_res = client.post(
        "/api/v1/auth/register",
        json={
            "email": "amina@example.com",
            "password": "AnotherPassword!2026",
            "full_name": "Duplicate",
        },
    )
    assert dup_res.status_code == 409

    # 3. Wrong password rejected
    bad_login = client.post(
        "/api/v1/auth/login",
        json={
            "email": "amina@example.com",
            "password": "WrongPassword",
        },
    )
    assert bad_login.status_code == 401

    # 4. Valid login returns fresh token
    login_res = client.post(
        "/api/v1/auth/login",
        json={
            "email": "AMINA@example.com",
            "password": "StrongPassword!2026",
        },
    )
    assert login_res.status_code == 200
    token = login_res.json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    # 5. Unauthorized /users/me rejected
    unauth_me = client.get("/api/v1/users/me")
    assert unauth_me.status_code == 401

    # 6. GET /users/me returns authenticated profile
    me_res = client.get("/api/v1/users/me", headers=headers)
    assert me_res.status_code == 200
    assert me_res.json()["full_name"] == "Amina Khan"

    # 7. PUT /users/me updates name, phone, and emergency note
    update_res = client.put(
        "/api/v1/users/me",
        headers=headers,
        json={
            "full_name": "Amina R. Khan",
            "phone_number": "+1 555 019 2834",
            "emergency_note": "Type O+, allergic to penicillin.",
        },
    )
    assert update_res.status_code == 200
    updated = update_res.json()
    assert updated["full_name"] == "Amina R. Khan"
    assert updated["phone_number"] == "+1 555 019 2834"
    assert updated["emergency_note"] == "Type O+, allergic to penicillin."
    assert updated["profile_completed"] is True
