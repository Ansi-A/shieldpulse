"""Pydantic schemas for zero-knowledge AES-256-GCM encrypted location packets."""

import base64
from datetime import datetime

from pydantic import BaseModel, Field, field_validator


def _validate_base64(value: str, field_name: str, expected_len: int | None = None) -> str:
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


class EncryptedLocationPublishRequest(BaseModel):
    key_version: int = Field(default=1, ge=1, le=10000)
    algorithm: str = Field(default="AES-256-GCM")
    nonce: str = Field(..., min_length=12, max_length=64)
    ciphertext: str = Field(..., min_length=16, max_length=8192)
    mac: str = Field(..., min_length=16, max_length=64)

    @field_validator("algorithm")
    @classmethod
    def validate_algorithm(cls, value: str) -> str:
        if value != "AES-256-GCM":
            raise ValueError("Only AES-256-GCM encrypted location packets are supported.")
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


class EncryptedLocationPacketResponse(BaseModel):
    circle_id: str
    user_id: str
    full_name: str
    role: str
    key_version: int
    algorithm: str
    nonce: str
    ciphertext: str
    mac: str
    updated_at: datetime
