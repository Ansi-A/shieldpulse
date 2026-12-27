"""Pydantic schemas for Phase 4 check-ins, overdue alerts, and SOS escalation."""

from datetime import datetime
from typing import List, Optional

from pydantic import BaseModel, Field, field_validator


def _clean_note(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    stripped = value.strip()
    return stripped if stripped else None


class CheckInRequest(BaseModel):
    circle_id: Optional[str] = None
    note: Optional[str] = Field(default=None, max_length=280)
    next_check_in_minutes: Optional[int] = Field(default=None, ge=1, le=720)
    client_event_id: Optional[str] = Field(default=None, min_length=8, max_length=64)
    client_created_at: Optional[datetime] = None

    @field_validator("note", "client_event_id")
    @classmethod
    def normalize_note(cls, value: Optional[str]) -> Optional[str]:
        return _clean_note(value)


class CheckInOverdueRequest(BaseModel):
    circle_id: Optional[str] = None
    note: Optional[str] = Field(default=None, max_length=280)
    client_event_id: Optional[str] = Field(default=None, min_length=8, max_length=64)
    client_created_at: Optional[datetime] = None

    @field_validator("note", "client_event_id")
    @classmethod
    def normalize_note(cls, value: Optional[str]) -> Optional[str]:
        return _clean_note(value)


class SosTriggerRequest(BaseModel):
    circle_id: Optional[str] = None
    note: Optional[str] = Field(default=None, max_length=500)
    include_emergency_note: bool = True
    client_event_id: Optional[str] = Field(default=None, min_length=8, max_length=64)
    client_created_at: Optional[datetime] = None

    @field_validator("note", "client_event_id")
    @classmethod
    def normalize_note(cls, value: Optional[str]) -> Optional[str]:
        return _clean_note(value)


class SosAcknowledgeRequest(BaseModel):
    note: Optional[str] = Field(default=None, max_length=280)

    @field_validator("note")
    @classmethod
    def normalize_note(cls, value: Optional[str]) -> Optional[str]:
        return _clean_note(value)


class SosResolveRequest(BaseModel):
    sos_event_id: Optional[str] = Field(default=None, max_length=36)
    resolution_note: Optional[str] = Field(default=None, max_length=280)
    client_event_id: Optional[str] = Field(default=None, min_length=8, max_length=64)
    client_created_at: Optional[datetime] = None

    @field_validator("sos_event_id", "resolution_note", "client_event_id")
    @classmethod
    def normalize_note(cls, value: Optional[str]) -> Optional[str]:
        return _clean_note(value)


class SosRecipientReceiptResponse(BaseModel):
    recipient_user_id: str
    recipient_full_name: str
    delivered_at: datetime
    acknowledged_at: Optional[datetime] = None
    acknowledgement_note: Optional[str] = None


class SafetyEventResponse(BaseModel):
    id: str
    user_id: str
    user_full_name: str
    user_phone_number: Optional[str] = None
    user_emergency_note: Optional[str] = None
    circle_id: Optional[str] = None
    client_event_id: Optional[str] = None
    event_type: str
    safety_status: str
    delivery_state: str = "accepted_by_server"
    delivered_count: int = 0
    acknowledged_count: int = 0
    receipts: List[SosRecipientReceiptResponse] = Field(default_factory=list)
    message: Optional[str] = None
    check_in_due_at: Optional[datetime] = None
    is_resolved: bool
    created_at: datetime


class DeviceHeartbeatRequest(BaseModel):
    battery_percent: Optional[int] = Field(default=None, ge=0, le=100)
    is_charging: bool = False
    monitoring_mode: str = Field(default="standby", max_length=24)
    watchdog_armed: bool = False
    timeout_seconds: int = Field(default=35, ge=15, le=300)


class DeviceHeartbeatResponse(BaseModel):
    user_id: str
    battery_percent: Optional[int] = None
    is_charging: bool
    monitoring_mode: str
    watchdog_armed: bool
    timeout_seconds: int
    last_heartbeat_at: datetime


class ShutdownGaspRequest(BaseModel):
    battery_percent: Optional[int] = Field(default=None, ge=0, le=100)
    is_charging: bool = False
    monitoring_mode: str = Field(default="sos", max_length=24)
    note: Optional[str] = Field(default=None, max_length=280)


class SosAudioClueCreate(BaseModel):
    circle_id: str = Field(..., min_length=1, max_length=36)
    key_version: int = Field(default=1, ge=1)
    algorithm: str = Field(default="AES-256-GCM", max_length=32)
    nonce_b64: str = Field(..., min_length=12, max_length=64)
    ciphertext_b64: str = Field(..., min_length=8, max_length=2_000_000)
    mac_b64: str = Field(..., min_length=16, max_length=64)
    mime_type: str = Field(default="audio/mp4", max_length=48)
    duration_seconds: int = Field(default=10, ge=1, le=30)
    byte_size: int = Field(default=0, ge=0, le=2_000_000)


class SosAudioClueResponse(BaseModel):
    id: str
    safety_event_id: str
    circle_id: str
    sender_user_id: str
    sender_full_name: str
    key_version: int
    algorithm: str
    nonce_b64: str
    ciphertext_b64: str
    mac_b64: str
    mime_type: str
    duration_seconds: int
    byte_size: int
    created_at: datetime
