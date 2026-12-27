# Batch Report: P0-1 — Server-Side Safety Watchdog Isolation & Idempotency

- **Batch Identifier:** `P0-1`
- **Status:** `VERIFIED`
- **Audit Finding IDs:** `QP-ADV-001` (Critical), `QP-ADV-014` (High — watchdog concurrency/idempotency scope)
- **Date:** 2026-12-28

---

## 1. Root Cause
1. **`QP-ADV-001`:** `process_overdue_check_ins()` called `_update_user_circle_statuses(..., scoped_circle_id=started.circle_id)` without checking whether the user was still an active member of `started.circle_id`. If the user left or was removed from that circle before the deadline, `_update_user_circle_statuses()` raised `HTTPException(403)`. Because neither `process_overdue_check_ins()` nor `_run_overdue_watchdog_sweep()` isolated per-user or per-watchdog errors, a single departed member permanently crashed both overdue check-in escalation AND Dead-Man's Switch timeout detection for every user on the server every 10 seconds.
2. **`QP-ADV-014`:** `process_deadman_switch_timeouts()` updated `hb.alert_fired = True` via ORM mutation without an atomic conditional `UPDATE ... WHERE alert_fired = FALSE AND last_heartbeat_at = :raw` claim and created `SafetyEvent` without a deterministic `client_event_id`, allowing overlapping sweeps or concurrent workers to emit duplicate `deadman_forced_poweroff` alerts.

---

## 2. Files Changed
- `shieldpulse_backend/app/main.py` (+17/-4 lines): Isolated `process_overdue_check_ins(db)` and `process_deadman_switch_timeouts(db)` into independent `try/except` blocks with `db.rollback()` inside `_run_overdue_watchdog_sweep()`.
- `shieldpulse_backend/app/routers/safety.py`:
  - Added per-user `try/except` + `db.rollback()` + structured exception logging (no PII/secrets) in both `process_overdue_check_ins` and `process_deadman_switch_timeouts`.
  - Added `"check_in_cancelled"` to `newer_event` suppression check in `process_overdue_check_ins`.
  - Added active-membership check for circle-scoped check-ins: orphaned check-ins are closed with `event_type="check_in_cancelled"`, `is_resolved=True`, `client_event_id=f"watchdog-{started.id}"` instead of raising 403.
  - Added atomic conditional SQL `UPDATE` claim (`claim_result.rowcount == 1`) and microsecond-precision deterministic `client_event_id = f"deadman-{hb.user_id}-{int(last_hb_utc.timestamp() * 1_000_000)}"` + `IntegrityError` rollback guard in `process_deadman_switch_timeouts`.
- `shieldpulse_backend/tests/test_watchdog_adversarial.py` (new, 4 adversarial tests).

---

## 3. Adversarial Scenarios Executed
1. **Departed member with circle-scoped check-in + sibling overdue check-in + sibling expired Dead-Man Switch:** Verified Member A's orphaned check-in closes cleanly (`check_in_cancelled`), Member C escalates (`check_in_overdue`), Member B triggers `deadman_forced_poweroff`, and a second sweep produces 0 new events.
2. **Owner removes member mid-check-in:** Verified sweep closes orphaned check-in without crashing or escalating.
3. **Simulated unexpected exception in `process_overdue_check_ins`:** Verified `_run_overdue_watchdog_sweep()` still runs `process_deadman_switch_timeouts()` cleanly.
4. **Overlapping Dead-Man sweeps + sub-second / multi-window re-arm:** Verified two sessions on the same silence window emit exactly 1 alert, and re-arming with a new heartbeat fires a distinct alert with a unique `client_event_id` (regression testing also caught and fixed a 1-second timestamp truncation collision in `test_deadman_switch_forced_poweroff_low_battery_and_shutdown_gasp`).

---

## 4. Full Verification Results
- **New targeted tests (`tests/test_watchdog_adversarial.py`):** **4 passed, 0 failed**.
- **Complete backend suite (`pytest -q`, 10 files):** **33 passed, 0 failed** (up from 29 baseline).
- **Flutter suite / Kotlin build:** Not re-executed in this batch (zero Flutter or Kotlin files were modified; baseline remains `130 passed / 2 pre-existing failures` in Flutter, `0` analyze issues, Kotlin `BUILD SUCCESSFUL`).

---

## 5. Before-and-After Behavior
- **Before:** One departed member's circle-scoped check-in threw `HTTP 403` every 10s, permanently disabling both watchdogs server-wide; concurrent Dead-Man sweeps could duplicate emergencies.
- **After:** Orphaned circle-scoped check-ins close cleanly once; per-user and per-watchdog failures are isolated; Dead-Man's Switch claims atomically with microsecond-unique `client_event_id`.

---

## 6. Remaining Limitations, Known Risks & Physical Tests Required
- **Single-worker constraint (`RealtimeHub`):** Per local-laptop architecture rule (no Redis), `RealtimeHub` remains in-memory single-process. Run FastAPI with a single worker (`--workers 1`) locally.
- **Database schema:** Zero schema changes required.
- **Physical-device test still required:** End-to-end 2-phone test verifying Dead-Man's Switch fires on Guardian's phone when Protected phone loses signal during an active SOS.
