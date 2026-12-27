"""Pydantic schemas for zero-knowledge Encrypted Safe Zones & Encrypted Alerts."""

import base64
from datetime import datetime
from typing import Optional

from pydantic import BaseModel, Field, field_validator


def _validate_base64(
    value: str,
    field_name: str,
    expected_len: int | None = None,
) -> str:
    stripped = value.strip()
    try:
        raw = base64.b64decode(stripped, validate=True)
    except Exception as exc:  # noqa: BLE001
        raise ValueError(f"{field_name} must be valid base64.") from exc
    if len(raw) == 0:
        raise ValueError(f"{field_name} cannot be empty.")
    if expected_len is not None and len(raw) != expected_len:
        raise ValueError(
            f"{field_name} must decode to exactly {expected_len} bytes."
        )
    return stripped


class _AesGcmEnvelopePayload(BaseModel):
    key_version: int = Field(default=1, ge=1, le=10000)
    algorithm: str = Field(default="AES-256-GCM")
    nonce: str = Field(..., min_length=12, max_length=64)
    ciphertext: str = Field(..., min_length=16, max_length=32768)
    mac: str = Field(..., min_length=16, max_length=64)

    @field_validator("algorithm")
    @classmethod
    def validate_algorithm(cls, value: str) -> str:
        if value != "AES-256-GCM":
            raise ValueError("Only AES-256-GCM ciphertext envelopes are accepted.")
        return value

    @field_validator("nonce")
    @classmethod
    def validate_nonce(cls, value: str) -> str:
        return _validate_base64(value, "nonce", expected_len=12)

    @field_validator("mac")
    @classmethod
    def validate_mac(cls, value: str) -> str:
        return _validate_base64(value, "mac", expected_len=16)

    @field_validator("ciphertext")
    @classmethod
    def validate_ciphertext(cls, value: str) -> str:
        return _validate_base64(value, "ciphertext")


class EncryptedZoneCreateRequest(_AesGcmEnvelopePayload):
    pass


class EncryptedZoneResponse(BaseModel):
    id: str
    circle_id: str
    created_by_user_id: str
    created_by_name: str
    key_version: int
    algorithm: str
    nonce: str
    ciphertext: str
    mac: str
    created_at: datetime
    updated_at: datetime


class EncryptedAlertPublishRequest(_AesGcmEnvelopePayload):
    client_event_id: Optional[str] = Field(default=None, min_length=8, max_length=64)


class EncryptedAlertResponse(BaseModel):
    id: str
    circle_id: str
    sender_user_id: str
    sender_full_name: str
    client_event_id: Optional[str] = None
    key_version: int
    algorithm: str
    nonce: str
    ciphertext: str
    mac: str
    created_at: datetime
