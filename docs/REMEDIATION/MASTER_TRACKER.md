# ShieldPulse / Quietpane — Master Remediation Tracker & Consolidated Batch Log

**Baseline Established:** 2026-12-28 (`3d2d640`)  
**Baseline Backup:** `/tmp/shieldpulse_baseline_20261228.tar.gz` (1.2 MB)  

---

## 1. Final Verified Full-Suite Results (After All 11 Batches)

| Suite | Baseline (Before Remediation) | Final (After All Batches) |
| :--- | :--- | :--- |
| **Backend (`pytest -q`, all 10 files)** | 29 passed, 0 failed | **33 passed, 0 failed** (+4 new adversarial watchdog tests) |
| **Flutter Static Analysis (`flutter analyze`)** | 0 issues | **0 issues** |
| **Flutter Tests (`flutter test`, ALL 8 files)** | 130 passed, **2 FAILED** (`dashboard_screen.dart:2232` overflow + permissions test) | **132 passed, 0 failed** (**100% pass across all 8 files**) |
| **Android Kotlin (`:app:compileReleaseKotlin`)** | BUILD SUCCESSFUL | **BUILD SUCCESSFUL** |

---

## 2. Batch-by-Batch Completion Log (11 of 11 Batches)

| Batch | Scope | Finding IDs Closed | Status |
| :--- | :--- | :--- | :--- |
| **P0-1** | Server-side Safety Watchdog Isolation & Idempotency (`main.py`, `safety.py`, `test_watchdog_adversarial.py`) | `QP-ADV-001`, `QP-ADV-014` | `VERIFIED` |
| **P0-2** | Unconditional Reconnect SOS Sync + Notifications + Cold-Start Notification Deep Link (`realtime_sync_service.dart`, `safety_controller.dart`, `app_router.dart`, `local_notification_service.dart`) | `QP-ADV-004`, `QP-ADV-009` | `VERIFIED` |
| **P0-3** | Dead-Man Logout Disarm, Low-Battery Gasp Classification, Honest Offline SOS Resolve & Non-Deadlocking Queue (`safety.py`, `auth_controller.dart`, `safety_controller.dart`, `offline_sync_queue.dart`, `realtime_sync_service.dart`) | `QP-ADV-006`, `QP-ADV-007` | `VERIFIED` |
| **P0-4** | Durable Offline Outbox for Background Covert Hardware SOS + Auto-Drain (`QuietpaneHardwareTriggerService.kt`, `MainActivity.kt`, `device_hardware_service.dart`, `main_navigation_shell.dart`) | `QP-ADV-005` | `VERIFIED` |
| **P0-5** | Durable `key_rotation_required` Column + Non-Destructive DB Upgrade + Auto-Rotate on Sync + Auto Invite-Code Rotation + Audio `key_version` Enforcement (`models/circle.py`, `db/session.py`, `schemas/circle.py`, `routers/circles.py`, `routers/safety.py`, `circle_models.dart`, `circles_controller.dart`) | `QP-ADV-002`, `QP-ADV-017` | `VERIFIED` |
| **P0-6** | Authenticated SMS Ping v2: HKDF-Derived Subkey, 128-Bit MAC, Random Nonce, Persistent Replay Cache, `<= 2m` Skew, Authenticated `SP-LOC-RES:` Replies, Removed App-Presence Leak (`SmsLocationPingReceiver.kt`) | `QP-ADV-003`, `QP-ADV-019`, `QP-ADV-042` | `VERIFIED` |
| **P0-7** | Unique Per-Transition `peer-zone` `dedupKey`, Server-Time Freshness (`< 3m` Live / `< 12m` Stale aligned with `< 2m` Zero-Change Suppressor), GPS Failure Recovery & Honest SMS Pin Badges (`encrypted_location_models.dart`, `encrypted_map_controller.dart`, `encrypted_map_screen.dart`) | `QP-ADV-008`, `QP-ADV-029`, `QP-ADV-030`, `QP-ADV-031`, `QP-ADV-032` | `VERIFIED` |
| **P1-1** | Stop Circle-Delete Global SOS Leak, Fix Concurrent `/deliver` vs `/acknowledge` Race, Dedicated `/check-in/cancel` Endpoint, Deterministic Fall Physics Independence (ML Never Vetoes), `gpsSpeedDropKmhOverride`, Background Impact Alarm & NaN Guards (`circles.py`, `safety.py`, `safety_controller.dart`, `impact_detector_pipeline.dart`, `gps_quality_pipeline.dart`, `main_navigation_shell.dart`) | `QP-ADV-010`, `QP-ADV-011`, `QP-ADV-012`, `QP-ADV-015`, `QP-ADV-028B`, `QP-ADV-028C` | `VERIFIED` |
| **P1-2** | Enforce v2 Authenticated Key Envelopes (`requireAuthenticatedSender: true`), `FLAG_SECURE`, Remove `showWhenLocked`, Private Lock-Screen Notifications, Cancel Resolved SOS Notifications, Atomic `clearNativeCovertState` on Logout, Startup Temp Audio Scrub, `v11+` Key Sweep & `SafetyController` Account-Switch Reset (`AndroidManifest.xml`, `MainActivity.kt`, `SmsLocationPingReceiver.kt`, `local_notification_service.dart`, `secure_storage_service.dart`, `device_hardware_service.dart`, `auth_controller.dart`, `safety_controller.dart`, `circles_repository.dart`, `realtime_sync_service.dart`) | `QP-ADV-016`, `QP-ADV-018`, `QP-ADV-020`, `QP-ADV-024`, `QP-ADV-027`, `QP-ADV-035`, `QP-ADV-038` | `VERIFIED` |
| **P1-3** | Fix `DashboardScreen` `RenderFlex` Overflow, Honest `"All clear"` Header (Acknowledged SOS & Offline), Fix `ActivityScreen` `zone_exited`/`trip_started` Categorization, Opt-In Map Consent (Removed `autoStartSharingIfPermitted`), Remote Zone Delete Trip Cleanup, Scoped `location.stopped` & Permissions Test Alignment (`dashboard_screen.dart`, `activity_screen.dart`, `circle_detail_screen.dart`, `encrypted_map_controller.dart`, `theme_and_permissions_regression_test.dart`) | `QP-ADV-013`, `QP-ADV-028`, `QP-ADV-033`, `QP-ADV-034B`, `QP-ADV-034C` | `VERIFIED` |
| **P2-1** | Trusted-Proxy `X-Forwarded-For` Check, Polygon Exit Hysteresis & Model 4 Smoothed Speed (`rate_limit.py`, `geofence_and_motion_engine.dart`, `encrypted_map_controller.dart`) | `QP-ADV-023`, `QP-ADV-034D`, `QP-ADV-041` | `VERIFIED` |

---

## 3. Honest Remaining Residual Items & Physical-Device Verification Checklist

### Remaining Lower-Priority P2/P3 Items (Deferred Cleanly for v1.1)
- `QP-ADV-021` (client UUIDv4 `circle_id` on create), `QP-ADV-022` (cross-circle SOS receipt filtering & `joined_at` history bound), `QP-ADV-025` (SQLCipher encrypted Drift DB), `QP-ADV-026` (`DELETE /users/me` account deletion endpoint), `QP-ADV-034` (`StealthModeController` `ref.listen` refactor), `QP-ADV-034E` (per-model isolate loading), `QP-ADV-036` (server check-in hydration on reinstall), `QP-ADV-037` (server-time SOS cooldown), `QP-ADV-039` (Dashboard modal error banner), `QP-ADV-040` (strict mock-GPS rejection), `QP-ADV-043` (rate limits on `/shutdown-gasp`), `QP-ADV-044` (hemisphere labels & dark-mode contrast tweaks).
- Single-worker constraint: `RealtimeHub` remains in-memory single-process per local-laptop architecture constraint (run FastAPI with `--workers 1`).

### Required Physical-Device Field Tests (2 Android Phones)
1. **SOS Offline → Reconnect:** Trigger SOS with Guardian offline → reconnect Guardian → verify alarm notification + delivery receipt.
2. **Offline Background Covert SOS:** Screen off + Airplane Mode → `Vol Down ×3 + Vol Up ×1` → restore data + open app → verify outbox drains to server.
3. **Safe Zone Repeat Crossing:** Member leaves Hostel (Guardian notified), returns, leaves again 5+ minutes later → verify 2nd Guardian notification fires.
4. **Offline SMS Ping v2:** Send SMS ping between 2 phones → verify authenticated reply plots as `"Offline SMS Snapshot • Plaintext GSM"` and replay of old `SP-LOC-REQ` is rejected.
5. **Departure Key Rotation:** Member leaves circle while Owner is offline → Owner opens app → verify `key_rotation_required` triggers automatic rotation and old `invite_code` returns 404.
