# 04 — End-to-End Emergency & SOS System Audit

> **Safety Invariant:** Zero recommendations below use ML as a gate for triggering, delivering, or resolving any emergency.

---

## 1. Emergency Path Trace Matrix

| Emergency Type | Trigger Path | Delivery / Offline Behavior | Verified Failure Modes |
| :--- | :--- | :--- | :--- |
| **Manual SOS** | Home 3s `SosCountdownModal` or Safety Center inline 3s countdown → `confirmSosNow()` → `POST /safety/sos` | Online: WS `safety.sos_triggered` + 15s E2EE audio + 30s Dead-Man heartbeat. Offline: Drift `safety_sos` + optional Dual-SIM SMS. | Reconnecting recipient misses SOS (`QP-ADV-004`); offline resolve falsely shows Green Safe & can deadlock queue (`QP-ADV-007`); Dashboard modal swallows cooldown/cap/API errors (`QP-ADV-039`); resolved SOS leaves alarm notification pinned (`QP-ADV-038`). |
| **Hardware Covert SOS (Foreground)** | `Vol Down ×3 → Vol Up ×1` → `StealthModeController.activateCovertSos()` | Disguise overlay + `confirmSosNow()` + live GPS. | `StealthModeController.build()` resets active stealth disguise whenever watched providers emit (`QP-ADV-034`). |
| **Hardware Covert SOS (Background / Screen Off)** | `QuietpaneHardwareTriggerService` → native `HttpURLConnection POST /safety/sos` | 4.5s/5s single HTTP attempt; optional SMS if enabled & `nextCount <= 4`. | **Silently lost forever when offline** (no outbox); increments `bg_sos_count` on failure; 5th trigger skips SMS (`QP-ADV-005`). |
| **Fall / Impact Detection** | `ImpactSensorMonitor.kt` (50 Hz IMU) → `ImpactDetectorPipeline` → 15s `ImpactCheckModal` → `confirmSosNow()` | Runs only while `MainActivity` is alive; Flutter dialog auto-fires at 15s. | Stops when app killed/backgrounded; **auto-fires unseen on locked screen** with no wake/cancel notification; **ML vetoes deterministic physics fallback**; `gps_speed_drop_kmh` always `0.0` (`QP-ADV-015`, `QP-ADV-028`). |
| **Dead-Man's Switch & `shutdown-gasp`** | `ACTION_SHUTDOWN` → `POST /safety/shutdown-gasp` OR 75s missed heartbeat → `process_deadman_switch_timeouts()` | Server creates `device_shutdown_gasp` / `deadman_forced_poweroff` / `deadman_battery_loss`. | Bricked server-wide by any orphaned check-in (`QP-ADV-001`); **false emergency 75s after logout**; low-battery `shutdown-gasp` fires RED alarm; `deadman_battery_loss` unresolvable; WS skips `/deliver` (`QP-ADV-006`). |

---

## 2. Critical & High Emergency Findings

### QP-ADV-004 — Reconnecting Recipients Miss Active SOS Alerts, Notifications, and Delivery Receipts
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/core/network/realtime_sync_service.dart:238-253`, `shieldpulse_app/lib/features/safety/presentation/safety_controller.dart:286-293`
- **Evidence:** On WS `connected`, `safetyController.refreshAll()` is ONLY called if `delivered > 0 || isSosQueuedLocally || sosResolveQueuedOffline`. A guardian who was offline when an SOS fired has `delivered == 0` and both flags `false`, so `refreshAll()` is skipped. Even on manual refresh, `refreshAll()` calls `markSosDelivered` without firing a local alarm notification.
- **Expected vs Actual:** Expected: Every WS `connected` unconditionally refreshes `/safety/events`, fires alarm notifications for unseen active peer SOS, and sends `/deliver`. Actual: Guardian reconnects to `"Connected"` while completely blind to an active SOS, and sender stays stuck on `"Accepted by Server"`.
- **Recommended Correction:** Unconditionally call `safetyController.refreshAll()` and `circlesListController.silentRefresh()` on WS `connected`; fire `showDecryptedSafetyAlert(dedupKey: 'sos:${peerSos.id}')` inside `refreshAll()` for newly discovered undelivered active peer SOS.
- **Suggested Regression Test:** Simulate WS `connected` with `delivered == 0` while backend has an active peer SOS; assert `refreshAll()`, `markSosDelivered()`, and `showDecryptedSafetyAlert()` all run.

### QP-ADV-005 — Background Covert Hardware SOS Silently Dropped When Offline & Cap Corrupted
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/android/app/src/main/kotlin/com/shieldpulse/shieldpulse_app/QuietpaneHardwareTriggerService.kt:384-481`
- **Evidence:** `bg_sos_count` increments BEFORE HTTP/SMS dispatch (`L387`). Offline HTTP fails with zero outbox persistence. If offline SMS is disabled (default) or `nextCount == 5` (`nextCount <= 4`, `L464`), the SOS vanishes permanently.
- **Expected vs Actual:** Expected: Persist offline background SOS into encrypted outbox + schedule `WorkManager` network retry + drain on app startup; count only dispatched/queued triggers. Actual: Silent total loss of emergency SOS.
- **Recommended Correction:** Add durable encrypted outbox + `WorkManager` retry in Kotlin and drain into `OfflineSyncQueueService` on `MainActivity` start; align SMS fallback cap with `MAX_BG_TRIGGERS_PER_SESSION`.
- **Suggested Regression Test:** Android instrumentation test calling `sendBackgroundCovertSos()` offline with `smsEnabled=false`; assert outbox entry persisted and flushed when network returns.

### QP-ADV-006 — Dead-Man's Switch False Emergency on Logout, Low-Battery Red Alarm & Unresolvable `deadman_battery_loss`
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `deadman_heartbeat_controller.dart:51-55`, `safety.py:56-60, 1164-1208, 1254-1288`, `realtime_sync_service.dart:412-444`
- **Evidence:** (1) `logout()` clears JWT before `DeadmanHeartbeatController` can send `watchdog_armed: false`, causing a false `"FORCED POWER-OFF"` 75s later. (2) `post_shutdown_gasp` at `battery <= 5%` writes `event_type="device_shutdown_gasp"` and `reason="shutdown_gasp"`, triggering a RED emergency alarm. (3) `deadman_battery_loss` is created with `is_resolved=False` but excluded from `_EMERGENCY_EVENT_TYPES`, so it can never be resolved. (4) `realtime_sync_service.dart:418` skips `markSosDelivered` for `safety.deadman_triggered`.
- **Recommended Correction:** Disarm server heartbeat inside `logout()` before clearing JWT; emit `deadman_battery_loss` for low-battery `shutdown-gasp`; allow resolving `deadman_battery_loss`; call `markSosDelivered` on `safety.deadman_triggered`.
- **Suggested Regression Test:** Pytest for `POST /shutdown-gasp` with `battery_percent=3` asserting `event_type == "deadman_battery_loss"`; Flutter test asserting `logout()` sends `watchdog_armed: false` before deleting token.

### QP-ADV-007 — Offline SOS Resolution Falsely Shows "Checked In Safe" & Deadlocks Offline Queue
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `safety_controller.dart:294-327, 806-861, 889-903`, `safety_repository.dart:319-343`, `offline_sync_queue.dart:93-147`
- **Evidence:** Offline `resolveSosById`/`resolveActiveSos` mutates local state to `isResolved: true`, `isSosActive: false`, and sets `lastCheckInAt` → UI shows **Green "Checked In Safe"** while server/circles still show **Red SOS**. `getPendingOfflineSosState()` lets a single-SOS resolve hide an unrelated pending `safety_sos`. In `OfflineSyncQueueService`, a 429/4xx on `safety_sos` executes `break;`, permanently deadlocking a `safety_sos_resolve` behind it; `safety_sos_resolve` is silently deleted at `maxRetries`; backed-off items have no timer to re-flush while WS stays connected.
- **Recommended Correction:** Keep SOS visually active as `"Resolve Pending Sync"` until server confirms; protect `safety_sos_resolve` from silent deletion; `continue` instead of `break` on per-item 4xx; schedule a backoff retry `Timer`.
- **Suggested Regression Test:** Queue `safety_sos` (#6, 429) + `safety_sos_resolve` (#1); assert resolve flushes, retry timer fires, and UI never shows Green Safe before server 200.

### QP-ADV-015 — Fall/Impact Detection Dead in Background, Blind Auto-Fire on Locked Screen & ML Veto Over Physics
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `MainActivity.kt:618-653, 684`, `main_navigation_shell.dart:93-119`, `impact_check_modal.dart:64-76`, `impact_detector_pipeline.dart:86-116`
- **Evidence:** (1) `ImpactSensorMonitor` is destroyed with `MainActivity`. (2) When locked/backgrounded, `showImpactCheckModal` counts down 15s invisibly and auto-fires SOS with no wake/alarm notification. (3) `impact_detector_pipeline.dart:86-105` returns `prediction.isPositive` directly when `model != null`, allowing an ML false negative to **suppress** the deterministic physics fall/crash rule!
- **Recommended Correction:** Always trigger human-in-the-loop check-in if deterministic physics thresholds fire (ML must never veto physics); when `!_isAppForeground`, show a high-priority full-screen alarm notification with Cancel/Send actions instead of an invisible dialog.
- **Suggested Regression Test:** Unit test passing a `7.0g`, `80°` tilt, still post-impact sample with a mock ML model returning `prob=0.01`; assert `isImpactDetected == true`.

### QP-ADV-034 — `StealthModeController.build()` Resets Active Covert Disguise Mid-Emergency
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/safety/presentation/stealth_mode_controller.dart:72-159`
- **Evidence:** `build()` watches `apiBaseUrlProvider`, `appPreferencesProvider`, and `circlesListControllerProvider`, always returning `const StealthModeState()`. Any circle key rotation or membership event mid-SOS wipes `isActive`, dropping the stealth disguise overlay in front of an attacker.
- **Recommended Correction:** Use `ref.listen(...)` for native sync side effects instead of `ref.watch(...)` rebuilding `StealthModeState` (reset only on auth user change).
- **Suggested Regression Test:** Activate stealth mode, emit a `circlesListControllerProvider` update, assert `stealthModeProvider.isActive` remains `true`.

### QP-ADV-038 — Resolved SOS Leaves Active Alarm Notification Pinned in Guardian's Shade
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `local_notification_service.dart:146-201`, `realtime_sync_service.dart:400-446`
- **Evidence:** `LocalNotificationService` has no `cancel()` method; `safety.sos_resolved` never dismisses `stableNotificationId('sos:$eventId')`.
- **Recommended Correction:** Add `cancelNotificationByKey(String dedupKey)` and call it on `safety.sos_resolved`.

### QP-ADV-039 — Dashboard `SosCountdownModal` Silently Swallows SOS Dispatch Failures
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `sos_countdown_modal.dart:77-90`, `dashboard_screen.dart`
- **Evidence:** `_fireSosNow()` calls `unawaited(confirmSosNow(...))` and pops `true`; `DashboardScreen` never renders `safetyState.errorMessage`. Cooldown (16s), 5-SOS cap, or 403/500 errors fail silently while the user thinks SOS was sent.
- **Recommended Correction:** Await `confirmSosNow()` (or surface `safetyState.errorMessage` via a persistent error banner / SnackBar on `DashboardScreen`).
