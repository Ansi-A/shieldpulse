"""Pydantic schemas for Trusted Safety Circles and Zero-Knowledge Key Envelopes."""

import base64
import json
from datetime import datetime
from typing import Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _validate_b64_bytes(value: str, expected_len: int, field_name: str) -> str:
    stripped = value.strip()
    try:
        raw = base64.b64decode(stripped, validate=True)
    except Exception as exc:  # noqa: BLE001
        raise ValueError(f"{field_name} must be valid base64.") from exc
    if len(raw) != expected_len:
        raise ValueError(
            f"{field_name} must decode to exactly {expected_len} bytes."
        )
    return stripped


def _validate_encrypted_envelope(value: str) -> str:
    """Validate JSON ciphertext envelope structure and byte lengths without accessing plaintext."""
    stripped = value.strip()
    if len(stripped) > 4096:
        raise ValueError("Encrypted key envelope is too large.")
    try:
        parsed = json.loads(stripped)
    except json.JSONDecodeError as exc:
        raise ValueError("Encrypted key envelope must be valid JSON.") from exc

    if not isinstance(parsed, dict):
        raise ValueError("Encrypted key envelope must be a JSON object.")

    required_fields = {
        "algorithm",
        "ephemeral_public_key",
        "nonce",
        "ciphertext",
        "mac",
    }
    missing = required_fields - set(parsed.keys())
    if missing:
        raise ValueError(
            f"Encrypted key envelope missing required fields: {sorted(missing)}"
        )
    if parsed.get("algorithm") != "X25519-HKDF-SHA256-AES256-GCM":
        raise ValueError("Unsupported key envelope algorithm.")

    envelope_version = parsed.get("envelope_version", 1)
    if envelope_version not in (1, 2):
        raise ValueError("Unsupported key envelope version.")

    for key in ("ephemeral_public_key", "nonce", "ciphertext", "mac"):
        if not isinstance(parsed.get(key), str) or not parsed[key].strip():
            raise ValueError(f"Envelope field '{key}' must be a non-empty string.")

    _validate_b64_bytes(parsed["ephemeral_public_key"], 32, "ephemeral_public_key")
    _validate_b64_bytes(parsed["nonce"], 12, "nonce")
    _validate_b64_bytes(parsed["mac"], 16, "mac")
    try:
        ct = base64.b64decode(parsed["ciphertext"].strip(), validate=True)
    except Exception as exc:  # noqa: BLE001
        raise ValueError("ciphertext must be valid base64.") from exc
    if len(ct) == 0:
        raise ValueError("ciphertext cannot be empty.")

    if envelope_version == 2:
        sender_pub = parsed.get("sender_public_key")
        if not isinstance(sender_pub, str) or not sender_pub.strip():
            raise ValueError("v2 key envelope requires 'sender_public_key'.")
        _validate_b64_bytes(sender_pub, 32, "sender_public_key")
        if "key_version" in parsed and (
            not isinstance(parsed["key_version"], int) or parsed["key_version"] < 1
        ):
            raise ValueError("Envelope 'key_version' must be a positive integer.")

    return stripped


class PublicKeyUpdateRequest(BaseModel):
    public_key_b64: str = Field(..., min_length=40, max_length=128)

    @field_validator("public_key_b64")
    @classmethod
    def validate_x25519_public_key(cls, value: str) -> str:
        return _validate_b64_bytes(value, 32, "public_key_b64")


class CreateCircleRequest(BaseModel):
    name: str = Field(..., min_length=2, max_length=100)
    description: Optional[str] = Field(default=None, max_length=280)
    encrypted_key_envelope: str = Field(..., min_length=64, max_length=4096)

    @field_validator("name")
    @classmethod
    def normalize_name(cls, value: str) -> str:
        stripped = value.strip()
        if len(stripped) < 2:
            raise ValueError("Circle name must be at least 2 characters.")
        return stripped

    @field_validator("description")
    @classmethod
    def normalize_description(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        stripped = value.strip()
        return stripped if stripped else None

    @field_validator("encrypted_key_envelope")
    @classmethod
    def validate_envelope(cls, value: str) -> str:
        return _validate_encrypted_envelope(value)


class JoinCircleRequest(BaseModel):
    invite_code: str = Field(..., min_length=6, max_length=24)
    direct_approval_exp: Optional[int] = Field(default=None, ge=1)
    direct_approval_proof: Optional[str] = Field(
        default=None,
        min_length=32,
        max_length=128,
    )
    self_encrypted_key_envelope: Optional[str] = Field(
        default=None,
        min_length=64,
        max_length=4096,
    )

    @field_validator("invite_code")
    @classmethod
    def normalize_code(cls, value: str) -> str:
        return value.strip().upper().replace(" ", "")

    @field_validator("self_encrypted_key_envelope")
    @classmethod
    def validate_optional_envelope(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        return _validate_encrypted_envelope(value)


class ApproveMemberRequest(BaseModel):
    encrypted_key_envelope: str = Field(..., min_length=64, max_length=4096)

    @field_validator("encrypted_key_envelope")
    @classmethod
    def validate_envelope(cls, value: str) -> str:
        return _validate_encrypted_envelope(value)


class RotateCircleKeyRequest(BaseModel):
    """Atomic circle key rotation payload mapping active member user_id -> sealed envelope."""

    member_envelopes: Dict[str, str] = Field(..., min_length=1)

    @field_validator("member_envelopes")
    @classmethod
    def validate_all_envelopes(cls, value: Dict[str, str]) -> Dict[str, str]:
        validated: Dict[str, str] = {}
        for uid, env in value.items():
            if not uid or not uid.strip():
                raise ValueError("Member user_id key cannot be empty.")
            validated[uid.strip()] = _validate_encrypted_envelope(env)
        return validated


class CircleMemberResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    user_id: str
    full_name: str
    email: str
    phone_number: Optional[str] = None
    emergency_note: Optional[str] = None
    public_key_b64: Optional[str] = None
    role: str
    status: str
    safety_status: str
    is_sharing_location: bool = False
    location_updated_at: Optional[datetime] = None
    has_encrypted_key: bool
    joined_at: datetime


class CircleSummaryResponse(BaseModel):
    id: str
    name: str
    description: Optional[str] = None
    owner_id: str
    owner_public_key_b64: Optional[str] = None
    my_role: str
    my_status: str
    my_encrypted_key_envelope: Optional[str] = None
    key_version: int
    key_rotation_required: bool = False
    invite_code: Optional[str] = None
    invite_expires_at: Optional[datetime] = None
    active_member_count: int
    pending_member_count: int
    created_at: datetime


class CircleDetailResponse(CircleSummaryResponse):
    members: List[CircleMemberResponse]
