# 03 — Hidden Business-Logic & Cross-Feature Race Audit

Every finding below involves **valid user actions combined in unexpected orders, across multiple circles, or under concurrency/network loss**.

---

## QP-ADV-001 — Removed Member With Circle-Scoped Check-In Permanently Bricks Both Server Watchdogs
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/routers/safety.py:95-99, 1050-1055`, `shieldpulse_backend/app/main.py:27-34`
- **Evidence:** `process_overdue_check_ins()` calls `_update_user_circle_statuses(..., scoped_circle_id=started.circle_id)`. If the user left or was removed from `started.circle_id` before expiry, `my_memberships` is empty and line 96 raises `HTTPException(403)`. `_run_overdue_watchdog_sweep()` has no per-user `try/except`, aborting the entire loop before processing any other user and before calling `process_deadman_switch_timeouts(db)`. Because no `check_in_overdue` row is committed, the same row triggers the same 403 every 10 seconds forever.
- **Reproduction:** User A starts a 1m check-in scoped to Circle C1 → User A leaves C1 before 1m → wait 70s → arm User B's Dead-Man's Switch and let it expire → observe User B's Dead-Man alert never fires.
- **Expected vs Actual:** Expected: Orphaned check-in skipped/closed cleanly; other users and Dead-Man watchdog unaffected. Actual: Persistent server-wide DoS of both safety watchdogs.
- **User Impact:** All users silently lose overdue check-in escalation and forced power-off Dead-Man protection.
- **Recommended Correction:** Isolate each user in `try/except` with `db.rollback()`, isolate `process_overdue_check_ins` from `process_deadman_switch_timeouts`, and close/skip orphaned circle-scoped check-ins when membership no longer exists.
- **Suggested Regression Test:** Pytest: start circle-scoped 1m check-in for A, remove A from circle, expire B's `DeviceHeartbeat`, run `_run_overdue_watchdog_sweep()`, assert B's `deadman_forced_poweroff` is created.

---

## QP-ADV-010 — Deleting a Circle Turns Private Circle-Scoped SOS Events Into GLOBAL Events (`ON DELETE SET NULL`)
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/models/safety.py:44-49`, `shieldpulse_backend/app/routers/circles.py:792-807`, `shieldpulse_backend/app/routers/safety.py:799, 843, 873, 945-951`
- **Evidence:** `SafetyEvent.circle_id` has `ondelete="SET NULL"`. In `list_safety_events` (`safety.py:945-951`), `circle_id IS NULL` means **global** (visible to every circle the user belongs to). Additionally, resolving a single circle-scoped SOS (`safety.py:843, 873`) writes `sos_resolved` with `circle_id=None` and broadcasts to all circles.
- **Reproduction:** Alice is in Family (C1) and Work (C2) → triggers SOS scoped to C1 → C1 owner deletes C1 → SQL sets `circle_id = NULL` → Work members in C2 now see Alice's private Family SOS and can `/acknowledge` it.
- **Expected vs Actual:** Expected: Circle deletion deletes or hides events scoped strictly to that circle; resolving a scoped SOS notifies only that circle. Actual: Private SOS leaks globally to unrelated circles.
- **Security/Privacy Implications:** Severe cross-circle PII & emergency-note disclosure.
- **Recommended Correction:** Delete (or explicitly mark `circle_deleted` and exclude from global queries) `SafetyEvent` rows with `circle_id == deleted_id` before deleting the circle; preserve `target.circle_id` on single-SOS resolution.
- **Suggested Regression Test:** Pytest: Alice in C1 & C2 triggers C1-scoped SOS → delete C1 → assert Bob (in C2 only) sees 0 events and gets `403` on `/acknowledge`.

---

## QP-ADV-011 — Same-Guardian Concurrent `/deliver` vs `/acknowledge` Silently Swallows Acknowledgement
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/routers/safety.py:582-693`, `shieldpulse_backend/app/models/safety.py:74-81`
- **Evidence:** When `safety.sos_triggered` arrives over WS, the client auto-fires `/deliver` while the guardian may simultaneously tap **Acknowledge** (`/acknowledge`). If `/deliver` inserts `SosRecipientReceipt(acknowledged_at=None)` first, `/acknowledge` hits `IntegrityError` on `uq_sos_receipt_event_recipient`, rolls back without retrying an `UPDATE`, leaves `changed = True`, returns HTTP `200 OK` with `acknowledged_count=0`, and broadcasts a misleading `safety.sos_acknowledged` event. Also, neither endpoint checks `if event.is_resolved:`.
- **Reproduction:** Concurrently call `/deliver` and `/acknowledge` for the same `(event_id, guardian_id)` when no receipt row exists yet.
- **Expected vs Actual:** Expected: Atomic upsert (`ON CONFLICT DO UPDATE`) sets `acknowledged_at`; acknowledging a resolved SOS returns `409` or no-ops without broadcasting. Actual: Acknowledgement silently lost while returning 200 OK.
- **User Impact:** Guardian believes they acknowledged an emergency; sender never sees acknowledgement.
- **Recommended Correction:** On `IntegrityError` in `acknowledge_sos`, re-query `existing`, set `acknowledged_at = now` & `acknowledgement_note`, and commit; guard against `event.is_resolved`.
- **Suggested Regression Test:** Pytest simulating `IntegrityError` on insert in `acknowledge_sos` and asserting `acknowledged_count == 1` and `acknowledged_at is not None`.

---

## QP-ADV-012 — `cancelTimedCheckIn()` Broadcasts Fake Green `check_in_ok` ("Safe") Event During Active SOS
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/safety/presentation/safety_controller.dart:407-436`, `shieldpulse_backend/app/routers/safety.py:334-372`
- **Evidence:** `cancelTimedCheckIn()` calls `recordCheckIn(note: 'Timed safety check-in cancelled by user.')`, which inserts `SafetyEvent(event_type="check_in_ok", safety_status="safe", is_resolved=True)` and broadcasts it to all circles — even while the user has an active RED SOS.
- **Reproduction:** Trigger SOS → cancel an active timed check-in → inspect guardians' Activity feed.
- **Expected vs Actual:** Expected: Dedicated `POST /api/v1/safety/check-in/cancel` records `check_in_cancelled` preserving current `safety_status`. Actual: Emits green `"Checked In Safe"` during active emergency.
- **User Impact:** Contradictory "Safe" signal broadcast during an active emergency.
- **Recommended Correction:** Add `POST /api/v1/safety/check-in/cancel` creating `check_in_cancelled` without changing `emergency` status, and recognize `check_in_cancelled` in `process_overdue_check_ins`.
- **Suggested Regression Test:** Pytest: trigger SOS, start & cancel check-in, assert `safety_status` stays `"emergency"` and no `check_in_ok` event is created.

---

## QP-ADV-013 — Cross-Circle `MonitoredTrip` Leaks, Orphaned Trips on Remote Zone Deletion & Global `location.stopped` Eviction
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/maps/presentation/encrypted_map_controller.dart:417, 440, 629-689, 778-810, 1265-1280, 1770-1785`
- **Evidence:**
  1. When another member deletes a zone (`zone.updated`), `refreshZonesAndAlerts()` updates `state.zones` but never cancels `state.activeTrip` referencing that zone (leaving Dead-Man's Switch armed forever) and never prunes `_geofenceTracker` / `_peerZoneTrackers`.
  2. `startMonitoredTrip(origin, destination)` allows choosing Origin from Circle A and Destination from Circle B, leaking zone names across circles and splitting `trip_started` / `trip_arrived`.
  3. Starting a second trip silently overwrites the first without cancellation notice.
  4. Removing user from a circle clears `activeTrip` in memory without calling `deleteActiveMonitoredTripJson(user.id)`.
  5. `handleLiveLocationStopped` filters `loc.userId != userId`, removing a peer globally even if they are still sharing in another circle.
  6. `driving_started` only notifies `state.selectedCircleId`.
- **Recommended Correction:** Enforce `origin.circleId == destination.circleId`, prune deleted zones & cancel orphaned trips in `refreshZonesAndAlerts()`, delete persisted trip JSON on circle removal, filter `handleLiveLocationStopped` by `(circleId, userId)`, and publish `driving_started` to all synced circles.
- **Suggested Regression Test:** Unit test deleting a destination zone via `refreshZonesAndAlerts()` and asserting `activeTrip == null` and persisted storage deleted.

---

## QP-ADV-014 — Multi-Worker / Restart Split-Brain in `RealtimeHub` & Uncoordinated Watchdogs
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/core/realtime.py:16-101`, `shieldpulse_backend/app/routers/safety.py:1211-1305`, `shieldpulse_backend/app/main.py:27-67`
- **Evidence:** `realtime_hub` is process-local RAM (dropping cross-worker WS pushes), and `process_deadman_switch_timeouts` has no `client_event_id` uniqueness key and no atomic `UPDATE ... WHERE alert_fired = FALSE` compare-and-swap (allowing duplicate `deadman_forced_poweroff` emergencies under concurrent workers).
- **Recommended Correction:** Add deterministic `client_event_id = f"deadman-{user_id}-{int(last_hb.timestamp())}"` + atomic conditional update; document/enforce single-worker unless backed by Redis/Postgres `LISTEN/NOTIFY`.
- **Suggested Regression Test:** Concurrently invoke `process_deadman_switch_timeouts` twice on an expired heartbeat; assert exactly 1 `SafetyEvent` is created.

---

## QP-ADV-035 — Account Switch Leaks `SafetyController` In-Memory Cooldown & Pending SOS Note
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/safety/presentation/safety_controller.dart:163-178, 546-561`
- **Evidence:** `_lastSosDispatchedAt`, `_pendingSosNote`, `_overdueEscalatedForCurrentTimer`, and `_capturedAudioEventIds` are instance fields never reset in `build()` when `authControllerProvider` changes. User B signing in within 16s of User A's SOS is blocked by User A's cooldown.
- **Recommended Correction:** Reset all mutable instance fields in `SafetyController.build()` on auth user change.
- **Suggested Regression Test:** User A triggers SOS → logout → User B logs in immediately → assert `confirmSosNow()` succeeds without 16s cooldown error.

---

## QP-ADV-036 — Reinstall / Second-Device Login Loses Active Timed Check-In UI While Server Watchdog Continues
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/safety/presentation/safety_controller.dart:194-221, 253-284`
- **Evidence:** `refreshAll()` restores `checkInDueAt` only from local `SecureStorageService`, never from server `events` (`check_in_started` with `checkInDueAt > now`). After reinstall or second-device login, UI shows `"Standby"` while the server still escalates at the deadline.
- **Recommended Correction:** Hydrate `checkInDueAt` from the latest server `check_in_started` event when local storage is empty.
- **Suggested Regression Test:** Mock empty `SecureStorageService` + server `check_in_started` due in 5m → assert `refreshAll()` hydrates `checkInDueAt` and starts ticker.

---

## QP-ADV-037 — SOS Cooldown Bypass via `client_created_at`, Race Past 5-SOS Cap & Dead-Man Audio Clue Rejection
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/routers/safety.py:479-515, 1320-1325`, `shieldpulse_app/lib/features/safety/presentation/screens/safety_center_screen.dart:224-232`
- **Evidence:**
  1. Passing `client_created_at = now - 20s` bypasses the 16s SOS cooldown because cooldown compares `(now - latest_ts)` against `created_at` (set to `client_created_at`).
  2. Active-SOS count (`_MAX_ACTIVE_SOS_PER_USER = 5`) lacks serialization and excludes `device_shutdown_gasp` / `deadman_forced_poweroff`.
  3. `upload_sos_audio_clue` (`L1321`) rejects Dead-Man emergency types (`event.event_type != "sos_triggered"`).
  4. Safety Center's primary `"Mark Myself Safe (Resolve SOS)"` button resolves only the newest SOS (`resolveSosById`), leaving older SOS alerts active.
- **Recommended Correction:** Compute cooldown from server receive time, count all `_EMERGENCY_EVENT_TYPES` in cap and audio-clue authorization, and label Safety Center's button `"Resolve All Active SOS (N)"` calling `resolveActiveSos()`.
- **Suggested Regression Test:** Send two `POST /safety/sos` calls 1s apart with `client_created_at = now - 30s`; assert HTTP `429`.
