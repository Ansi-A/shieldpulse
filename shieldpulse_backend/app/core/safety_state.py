"""Deterministic safety-state transition rules for ShieldPulse Core.

SP-001 invariant:
- Location telemetry (`location_updated`, `location_stopped`) is tracked
  separately via `EncryptedCircleLocation` and MUST NEVER alter a member's
  `safety_status`.
- An active `emergency` state (SOS) can ONLY exit `emergency` through an
  explicit `sos_resolved` transition — never via GPS updates, GPS deletion,
  check-ins, or overdue notifications.
- Stale out-of-order events (`event_timestamp < current_updated_at`) cannot
  downgrade or overwrite newer safety states.
"""

from datetime import datetime, timezone
from typing import Final

VALID_SAFETY_STATUSES: Final[frozenset[str]] = frozenset(
    {"offline", "safe", "attention", "emergency"}
)

SAFETY_TRIGGER_LOCATION_UPDATED: Final[str] = "location_updated"
SAFETY_TRIGGER_LOCATION_STOPPED: Final[str] = "location_stopped"
SAFETY_TRIGGER_CHECK_IN_OK: Final[str] = "check_in_ok"
SAFETY_TRIGGER_CHECK_IN_STARTED: Final[str] = "check_in_started"
SAFETY_TRIGGER_CHECK_IN_OVERDUE: Final[str] = "check_in_overdue"
SAFETY_TRIGGER_SOS_TRIGGERED: Final[str] = "sos_triggered"
SAFETY_TRIGGER_SOS_RESOLVED: Final[str] = "sos_resolved"

VALID_SAFETY_TRIGGERS: Final[frozenset[str]] = frozenset(
    {
        SAFETY_TRIGGER_LOCATION_UPDATED,
        SAFETY_TRIGGER_LOCATION_STOPPED,
        SAFETY_TRIGGER_CHECK_IN_OK,
        SAFETY_TRIGGER_CHECK_IN_STARTED,
        SAFETY_TRIGGER_CHECK_IN_OVERDUE,
        SAFETY_TRIGGER_SOS_TRIGGERED,
        SAFETY_TRIGGER_SOS_RESOLVED,
    }
)


def _as_utc(dt: datetime | None) -> datetime | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def normalize_safety_status(raw_status: str | None) -> str:
    """Normalize stored safety_status strings into the canonical enum set."""
    if not raw_status:
        return "offline"
    normalized = raw_status.strip().lower()
    return normalized if normalized in VALID_SAFETY_STATUSES else "offline"


def resolve_safety_status_transition(
    current_status: str | None,
    trigger: str,
    *,
    current_updated_at: datetime | None = None,
    event_timestamp: datetime | None = None,
) -> str:
    """Compute the next canonical `CircleMember.safety_status` for a trigger.

    Transition rules:
    1. `location_updated` / `location_stopped`:
       Never mutate `safety_status`. Always return normalized `current_status`.
    2. Out-of-order / stale timestamp protection:
       When both `current_updated_at` and `event_timestamp` are provided and
       `event_timestamp < current_updated_at`, reject non-SOS overwrites and
       reject stale `sos_resolved` while currently in `emergency`.
    3. `sos_triggered`:
       Always transitions to `emergency` (highest priority).
    4. `sos_resolved`:
       Explicitly resolves `emergency` (or confirms safety) -> `safe`.
    5. `check_in_overdue`:
       Transitions `offline` / `safe` / `attention` -> `attention`.
       Never downgrades `emergency` -> `attention`.
    6. `check_in_ok` / `check_in_started`:
       Transitions `offline` / `safe` / `attention` -> `safe`.
       Never silently clears `emergency` (must use explicit `sos_resolved`).
    """
    current = normalize_safety_status(current_status)
    if trigger not in VALID_SAFETY_TRIGGERS:
        raise ValueError(f"Unsupported safety status trigger: {trigger!r}")

    # Location telemetry is strictly decoupled from human safety status.
    if trigger in (
        SAFETY_TRIGGER_LOCATION_UPDATED,
        SAFETY_TRIGGER_LOCATION_STOPPED,
    ):
        return current

    # Guard against stale / out-of-order events overwriting newer safety state.
    cur_ts = _as_utc(current_updated_at)
    evt_ts = _as_utc(event_timestamp)
    if cur_ts is not None and evt_ts is not None and evt_ts < cur_ts:
        if trigger != SAFETY_TRIGGER_SOS_TRIGGERED:
            return current

    if trigger == SAFETY_TRIGGER_SOS_TRIGGERED:
        return "emergency"

    if trigger == SAFETY_TRIGGER_SOS_RESOLVED:
        return "safe"

    if trigger == SAFETY_TRIGGER_CHECK_IN_OVERDUE:
        if current == "emergency":
            return "emergency"
        return "attention"

    if trigger in (SAFETY_TRIGGER_CHECK_IN_OK, SAFETY_TRIGGER_CHECK_IN_STARTED):
        if current == "emergency":
            return "emergency"
        return "safe"

    return current
