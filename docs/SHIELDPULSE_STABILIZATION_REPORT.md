# ShieldPulse Core — Engineering Stabilization Report

**Generated:** 2026-12-17  
**Tracker:** [`docs/SHIELDPULSE_STABILIZATION_PLAN.md`](SHIELDPULSE_STABILIZATION_PLAN.md)  
**Scope:** Local-only engineering stabilization (`shieldpulse_app/` + `shieldpulse_backend/`). No cloud hosting, no Redis/Firebase, no UI redesign, and no deletion of working features.

---

## 1. Executive Summary

All **13 code, security, database, offline, location, Android-configuration, notification, and automated-test stabilization tasks (`SP-001` through `SP-013`)** have been implemented and verified against automated tests and static analysis.

| Metric | Baseline (Before Stabilization) | Stabilized (After `SP-013`) |
|---|---|---|
| Backend automated tests (`pytest -v`) | 7 passed | **21 passed** (`+14` tests) |
| Flutter static analysis (`flutter analyze`) | 0 issues | **0 issues** |
| Flutter unit & widget tests (`flutter test`) | 22 passed | **44 passed** (`+22` tests) |
| Stabilization tasks complete (`SP-001`–`SP-014`) | 0 / 14 | **13 / 14 automated complete**; **`SP-014` pending physical 2-phone hardware session** |

> **Verification Honesty Notice:** Automated backend, cryptographic, offline-queue, widget, and bidirectional two-user E2EE location sync tests all pass. Physical two-device Android hardware verification (`SP-014`: real GNSS outdoors/indoors, camera QR scan, screen-off foreground service, and Samsung/Android OEM battery behavior) has **not** yet been run and is intentionally kept `[ ] Not started` until you test on two physical phones.

---

## 2. Original Issue Inventory & Final Status

| ID | Issue | Priority | Status | Verification Basis |
|---|---|---|---|---|
| **SP-001** | GPS updates/deletes overwrote active Emergency/Attention statuses | P0 | `[x] Completed and verified` | Backend `pytest` + Flutter unit tests |
| **SP-002** | Offline SOS falsely claimed circles were notified live; no delivery/ack states | P0 | `[x] Completed and verified` | Backend `pytest` + Flutter unit & widget tests |
| **SP-003** | No circle encryption key rotation on member removal/departure | P0 | `[x] Completed and verified` | Backend `pytest` + Flutter crypto tests |
| **SP-004** | Key envelope lacked sender authentication & circle/version AAD binding; decrypt errors swallowed | P1 | `[x] Completed and verified` | Backend `pytest` + Flutter crypto tests |
| **SP-005** | WebSocket JWT passed in `?token=` query string (logged by Uvicorn); blocking sync DB check in async handler | P1 | `[x] Completed and verified` | Backend WS `pytest` + Flutter URI tests |
| **SP-006** | SQLite `PRAGMA foreign_keys=ON` never enabled per connection (`CASCADE` ignored) | P0 | `[x] Completed and verified` | Backend `test_db_integrity.py` |
| **SP-007** | Logout/account switch leaked active GPS stream, timers, `SafetyEventLogs`, and stale profile controllers | P0 | `[x] Completed and verified` | Flutter Drift & controller isolation tests |
| **SP-008** | Offline sync queue lacked idempotency, backoff, conflict ordering, and startup pending count | P1 | `[x] Completed and verified` | Backend `pytest` + Flutter queue tests |
| **SP-009** | Timed check-ins & monitored trips lived only in RAM; no overdue watchdog | P1 | `[x] Completed and verified` | Backend watchdog `pytest` + Flutter persistence tests |
| **SP-010** | Geofence jitter, poor-accuracy false alerts, stuck "Driving" state, indoor GPS timeout, bidirectional sync edge cases | P1 | `[x] Completed and verified` | Backend 2-user sync `pytest` + Flutter geofence/motion/E2EE tests |
| **SP-011** | Android local LAN `network_security_config`, Doze half-open WS detection, QR camera lifecycle, honest background docs | P1 | `[x] Completed and verified` *(config & static; hardware in `SP-014`)* | `flutter analyze` + `flutter test` |
| **SP-012** | Swallowed `POST_NOTIFICATIONS` denial, ID collisions on restart, missing dedup & tap-to-navigate routing | P1 | `[x] Completed and verified` | Flutter unit + `DashboardScreen` widget test |
| **SP-013** | Happy-path-only test coverage + `list_safety_events` SQL pre-limit pagination bug + `/health` DB probe | P1 | `[x] Completed and verified` | Full 21 backend + 44 Flutter tests + 0 analyze issues |
| **SP-014** | Physical 2-phone local Wi-Fi end-to-end integration test | P1 | `[ ] Not started` | Awaiting physical 2-phone test session |

---

## 3. Bidirectional Two-User Location Synchronization Audit

Per your explicit request (*"check out the location syncroniztion if both can see each other's location"*):

1. **Confirmed working end-to-end at API, WebSocket, and E2EE layers:** Both User A and User B encrypt their real GPS fixes using the shared AES-256-GCM circle key (`LocationPacketCrypto` with AAD binding `circleId`, `userId`, and `keyVersion`), upload opaque ciphertext to `PUT /api/v1/circles/{id}/location`, receive each other's live packets over `WS /api/v1/ws` (`location.updated`) and `GET /api/v1/circles/{id}/locations`, and decrypt each other's coordinates strictly on-device while the backend stores zero plaintext coordinates.
2. **Four real-world sync defects uncovered and fixed during stabilization:**
   - **Approval/rotation race (`SP-003`):** `realtime_sync_service.dart` now awaits `silentRefresh()` (unsealing the new circle key) *before* calling `refreshMemberLocations()`.
   - **Stale `keyVersion` in live GPS closure (`SP-010`):** `EncryptedMapController` now resolves `_selectedCircleKeyVersion(circleId)` dynamically on every GPS fix so sharing does not break with `HTTP 409` after a key rotation.
   - **Listening-peer reconnect sync gap (`SP-010`):** Every WebSocket `'connected'` event now triggers `refreshMemberLocations()` and `refreshZonesAndAlerts()` even when the local offline queue is empty.
   - **Indoor GPS timeout (`SP-010`):** `DeviceGpsService.getCurrentFix()` now falls back gracefully (`high 12s` → `medium 8s` → OS `getLastKnownPosition()` `< 5 min`) without ever fabricating coordinates.
3. **Physical testing tip:** When two test phones sit side-by-side on the same desk, both real GPS pins share nearly identical coordinates and visually overlap on OpenStreetMap; tap the **`Live (2)`** bottom-sheet list to inspect and center on each member individually, or walk one phone ~20–30 meters away to see separate pins.

---

## 4. Security & Privacy Corrections

1. **Authenticated `v2` Circle Key Envelopes (`SP-004`):** `CircleKeyExchangeService` combines ephemeral X25519 ECDH **and** static-static sender ECDH into HKDF-SHA256 (`shieldpulse-circle-key-v2`), binding `(ephemeralPub, recipientPub, senderPub, circleId, keyVersion)` in AES-256-GCM AAD. Prevents server-side envelope substitution or cross-circle envelope transplants while preserving legacy `v1` unsealing.
2. **Strict Ciphertext & Key-Version Enforcement (`SP-004`):** Both Flutter (`aes_gcm_crypto.dart`) and FastAPI (`schemas/circle.py`, `schemas/location.py`, `routers/locations.py`, `routers/zones.py`) validate exact 12-byte nonces, 16-byte GCM tags, non-empty ciphertext, `AES-256-GCM` algorithm, and matching `key_version == circle.key_version` (`HTTP 409`). Decryption failures now surface visibly instead of disappearing silently.
3. **Atomic Circle Key Rotation on Member Removal (`SP-003`):** Removing a member immediately deletes their `EncryptedCircleLocation` row, broadcasts `location.stopped`, and executes atomic `POST /api/v1/circles/{id}/rotate-key` sealing a fresh AES-256-GCM key (`key_version + 1`) exclusively for remaining active members. Removed members cannot decrypt any future locations, zones, or alerts. *(Note: key rotation cannot revoke historical data a removed member already decrypted prior to removal.)*
4. **WebSocket Authentication Hardening (`SP-005`):** Removed `?token=<JWT>` from WebSocket URLs so JWTs are never exposed in Uvicorn access logs. Backend authenticates via `Authorization: Bearer <JWT>` header (used by Flutter mobile) or first-message `{"type":"auth","token":"..."}` handshake (5s timeout) and rejects query-param tokens with close code `4401`.
5. **RBAC & SQL Scope Isolation (`SP-013`):** Verified active-member-only access (`403` for pending/outsiders), owner-only mutations (`403` for regular members), expired invite rejection (`410`), and fixed `list_safety_events` SQL pre-limit pagination so private-circle events cannot crowd out or leak into another user's feed.
6. **Account Isolation on Logout (`SP-007`):** Signing out or switching accounts immediately stops live GPS streams, cancels timers, clears `SafetyEventLogs`, resets `EncryptedMapController` & `pendingSyncCountProvider`, and prompts explicitly before discarding an unsent offline SOS.

---

## 5. Database & Non-Destructive SQLite Migration Details

All changes preserve existing `shieldpulse_dev.db` rows without requiring table drops:

1. **SQLite Foreign-Key Enforcement (`SP-006`, `app/db/session.py`):** Attached a SQLAlchemy `connect` listener executing `PRAGMA foreign_keys=ON`, `PRAGMA journal_mode=WAL`, and `PRAGMA busy_timeout=5000` on every SQLite connection.
2. **Non-Destructive Startup Upgrades (`init_db()` in `app/db/session.py`):**
   - `safety_events`: Added `client_event_id VARCHAR(64)` + unique index `uq_safety_events_user_client_event_id (user_id, client_event_id)` (`SP-002` / `SP-008`).
   - `sos_recipient_receipts`: Created new table tracking per-recipient `delivered_at` and `acknowledged_at` with `ON DELETE CASCADE` (`SP-002`).
   - `encrypted_circle_alerts`: Added `client_event_id VARCHAR(64)` + unique index `uq_encrypted_alerts_sender_client_event_id (sender_user_id, client_event_id)` (`SP-008`).
3. **Existing Local Dev Database Note:** Read-only `PRAGMA foreign_key_check` on your pre-existing `shieldpulse_dev.db` detected 6 historical orphaned rows (`5` in `encrypted_circle_locations`, `1` in `encrypted_circle_alerts`) created before `SP-006`. These rows were intentionally left untouched per the non-destructive policy; all new writes and deletes enforce foreign-key cascades strictly.

---

## 6. Files Created & Modified

### Backend (`shieldpulse_backend/`)
- **Created:**
  - `app/core/safety_state.py` — Deterministic safety-state transition table (`SP-001`)
  - `tests/test_db_integrity.py` — SQLite FK enforcement & cascade tests (`SP-006`)
  - `tests/test_security_and_rbac.py` — RBAC, pending isolation, expired invite, `/health`, and SQL pagination tests (`SP-013`)
- **Modified:**
  - `app/main.py` — 30s local overdue check-in watchdog (`SP-009`), `/health` DB probe & description (`SP-013`)
  - `app/db/session.py` — SQLite `PRAGMA foreign_keys=ON`/WAL/busy_timeout hook (`SP-006`), non-destructive schema upgrades (`SP-002`, `SP-008`)
  - `app/core/realtime.py` — Retained asyncio task references (`SP-005`)
  - `app/models/safety.py`, `app/models/zone.py` — `client_event_id` & `SosRecipientReceipt` (`SP-002`, `SP-008`)
  - `app/schemas/circle.py`, `app/schemas/safety.py`, `app/schemas/zone.py` — `is_sharing_location`, `owner_public_key_b64`, `RotateCircleKeyRequest`, 5-state SOS delivery schemas, idempotency fields (`SP-001`–`SP-004`, `SP-008`)
  - `app/routers/auth.py` — `IntegrityError` → `409 Conflict` guard (`SP-013`)
  - `app/routers/circles.py` — Atomic `POST /rotate-key`, location cleanup on remove/leave, owner pubkey & sharing fields (`SP-001`, `SP-003`, `SP-004`)
  - `app/routers/locations.py` — Decoupled GPS from `safety_status`, strict `key_version` check (`SP-001`, `SP-004`)
  - `app/routers/safety.py` — Transition guard, SOS deliver/ack endpoints, idempotency & stale conflict resolution, overdue watchdog, SQL pre-limit pagination fix (`SP-001`, `SP-002`, `SP-008`, `SP-009`, `SP-013`)
  - `app/routers/zones.py` — Strict `key_version` check & alert idempotency (`SP-004`, `SP-008`)
  - `app/routers/ws.py` — Header/handshake JWT auth, query-token `4401` rejection, `anyio.to_thread.run_sync` (`SP-005`)
  - `tests/test_circles.py`, `tests/test_locations.py`, `tests/test_realtime_ws.py`, `tests/test_safety.py`, `tests/test_zones_and_alerts.py` — Regression & 2-user bidirectional sync coverage

### Flutter Android App (`shieldpulse_app/`)
- **Created:**
  - `android/app/src/main/res/xml/network_security_config.xml` — Local-only LAN cleartext config (`SP-011`)
- **Modified:**
  - `android/app/src/main/AndroidManifest.xml` — Wired `networkSecurityConfig` (`SP-011`)
  - `lib/core/crypto/aes_gcm_crypto.dart`, `lib/core/crypto/circle_key_exchange.dart` — Strict length/algorithm validation, `v2` sender-authenticated envelopes, versioned key storage (`SP-003`, `SP-004`)
  - `lib/core/storage/secure_storage_service.dart` — Versioned circle keys, persisted check-in deadline & monitored trip (`SP-003`, `SP-009`)
  - `lib/core/network/offline_sync_queue.dart` — Never drop `safety_sos`, exponential backoff, startup pending-count hydration (`SP-002`, `SP-008`)
  - `lib/core/network/realtime_sync_service.dart` — Header/handshake WS auth, pong liveness watchdog, `onAppResumed()`, approval/rotation sync ordering, reconnect location refresh, SOS delivery ack & deduped `/safety` notification routing (`SP-002`, `SP-003`, `SP-005`, `SP-010`, `SP-011`, `SP-012`)
  - `lib/core/notifications/local_notification_service.dart` — Deterministic FNV-1a IDs, 200-key dedup cache, `NotificationPermissionStatus` provider, live & cold-start tap-to-navigate routing (`SP-012`)
  - `lib/features/auth/data/auth_repository.dart`, `lib/features/auth/presentation/auth_controller.dart`, `lib/features/auth/presentation/screens/profile_setup_screen.dart` — Clean logout/switch isolation & active/queued SOS logout warning (`SP-007`)
  - `lib/features/circles/domain/circle_models.dart`, `lib/features/circles/data/circles_repository.dart`, `lib/features/circles/presentation/screens/qr_invite_scanner_screen.dart` — `v2` key sealing, auto key rotation on member removal, QR camera pause/resume lifecycle (`SP-001`, `SP-003`, `SP-004`, `SP-011`)
  - `lib/features/dashboard/presentation/widgets/main_navigation_shell.dart`, `lib/features/dashboard/presentation/screens/dashboard_screen.dart` — App-resume WS/permission hooks & notification-denied warning banner (`SP-011`, `SP-012`)
  - `lib/features/maps/data/device_gps_service.dart`, `lib/features/maps/data/encrypted_location_repository.dart`, `lib/features/maps/data/encrypted_zones_repository.dart`, `lib/features/maps/domain/geofence_and_motion_engine.dart`, `lib/features/maps/domain/safe_zone_models.dart`, `lib/features/maps/presentation/encrypted_map_controller.dart` — Indoor GPS fallback, `enableWakeLock: false`, `GeofenceTransitionTracker` (accuracy gate, 2-fix debounce, 60s cooldown), `speed == 0.0` Haversine fallback, 90s stationary decay, trip persistence, account-switch teardown, dynamic key version, stale packet rejection, visible decrypt errors (`SP-001`, `SP-003`, `SP-004`, `SP-007`, `SP-009`, `SP-010`, `SP-012`)
  - `lib/features/safety/domain/safety_event_models.dart`, `lib/features/safety/data/safety_repository.dart`, `lib/features/safety/presentation/safety_controller.dart`, `lib/features/safety/presentation/screens/safety_center_screen.dart` — 5-state SOS delivery tracking, offline SOS honest UI, peer `Acknowledge` button, check-in persistence, fixed `hasNetworkConnection` (`SP-002`, `SP-008`, `SP-009`, `SP-010`)
  - `test/crypto_and_safety_test.dart`, `test/auth_and_dashboard_widget_test.dart` — Expanded from 22 to 44 tests

### Documentation (`docs/`)
- `docs/SHIELDPULSE_STABILIZATION_PLAN.md` — Living engineering task tracker (`SP-001`–`SP-014`)
- `docs/SHIELDPULSE_STABILIZATION_REPORT.md` — This final engineering report

---

## 7. Exact Automated Verification Results

Executed after completing `SP-013`:

1. **Backend test suite:**
   ```bash
   cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend
   .venv/bin/pytest -v
   ```
   **Actual Result:** `21 passed, 2 warnings in 17.80s` *(2 pre-existing upstream deprecation warnings from `opentelemetry._logs` and `starlette.testclient`)*

2. **Flutter static analysis:**
   ```bash
   cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
   /home/muhammadsalman/flutter/bin/flutter analyze
   ```
   **Actual Result:** `No issues found! (ran in 3.8s)`

3. **Flutter unit & widget tests:**
   ```bash
   cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
   /home/muhammadsalman/flutter/bin/flutter test
   ```
   **Actual Result:** `00:05 +44: All tests passed!` *(0 Drift warnings, 0 failures)*

---

## 8. Remaining Known Limitations

1. **Physical Two-Phone Verification Pending (`SP-014`):** Real Android GNSS lock time indoors, camera QR scanning, Android 13–15 notification channels/taps, and Samsung/OEM Doze behavior must be confirmed on physical hardware.
2. **Cleartext Local LAN Transport:** Local Wi-Fi testing uses `http://` and `ws://` (explicitly scoped for local-only development in `network_security_config.xml`). GPS coordinates, safe zones, and zone alerts are AES-256-GCM encrypted end-to-end, but passwords, JWTs, and SOS plaintext notes traverse the local Wi-Fi without TLS until optional local HTTPS/WSS is introduced later.
3. **Android OS Background & Reboot Restrictions:** Foreground location tracking (`FOREGROUND_SERVICE_LOCATION`) continues with screen off once enabled in-app, but Android does not auto-restart tracking after an OS force-stop or device reboot until the user reopens ShieldPulse; aggressive OEM battery killers (Samsung OneUI / Xiaomi MIUI) require granting **Unrestricted** battery usage for best background reliability.
4. **Device Replacement / Key Recovery:** X25519 private keys stay strictly in Android Keystore (`flutter_secure_storage`, `allowBackup="false"`). Reinstalling the app or switching phones generates a new device keypair, requiring the Circle Owner to re-seal the circle key.
5. **Real Battery Percentage Sensor:** `RuleBasedSafetyDecisionEngine`'s `<= 15%` low-battery rule is verified by unit tests, while native Android battery-level polling was intentionally deferred to avoid adding new native plugins during stabilization.

---

## 9. Local Testing & `SP-014` Two-Phone Verification Guide

### Step 1: Start (or restart) your local FastAPI backend on your laptop
*(Restarting loads the new `SP-001`–`SP-013` backend fixes and automatically runs the non-destructive SQLite schema upgrades on startup.)*
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend
.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```
Verify health from your laptop:
```bash
curl http://127.0.0.1:8000/health
# Expect: {"status":"ok","database":"ok","service":"shieldpulse-core","version":"0.1.0"}
```

### Step 2: Rebuild the updated local debug APK and install on both Android phones
Check your laptop's current local Wi-Fi IP (`hostname -I | awk '{print $1}'`), then build:
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
LAN_IP=$(hostname -I | awk '{print $1}')
~/flutter/bin/flutter build apk --debug --dart-define=API_BASE_URL=http://${LAN_IP}:8000
```
Install on connected USB phone(s) (or copy `build/app/outputs/flutter-apk/app-debug.apk` to the second phone):
```bash
~/Android/Sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-debug.apk
```
*(You can also change the laptop LAN IP at runtime on the Login screen or Profile screen without rebuilding the APK.)*

### Step 3: Execute the 10-Scenario `SP-014` Physical Two-Phone Checklist
1. **Circle Creation & QR Invite:** Phone A creates a circle → Phone B scans QR code → Phone A approves → verify both show E2EE key synced without pulling to refresh.
2. **Bidirectional Live E2EE Location:** Enable **Share Live Location** on BOTH Phone A and Phone B → confirm `Live (2)` appears on both maps and each phone sees the other's real GPS position.
3. **Emergency Integrity Over GPS (`SP-001`):** Trigger SOS on Phone A while live GPS is active → confirm Phone A stays red **Emergency** on Phone B even as new GPS fixes arrive.
4. **SOS Delivery & Recipient Acknowledgement (`SP-002`):** Confirm Phone B receives the high-priority SOS notification, taps it to open `/safety`, and taps **Acknowledge** → confirm Phone A updates to **Acknowledged by Recipient**, then resolves cleanly.
5. **Safe Zone & Monitored Trip:** Draw a Safe Zone on Phone A → confirm Phone B sees it automatically via WebSocket → start a Monitored Trip and verify state persists after closing & reopening the app (`SP-009`).
6. **Offline SOS & Reconnect (`SP-002` / `SP-008`):** Put Phone A in Airplane Mode → trigger SOS → verify UI honestly shows **SOS Queued Locally — Not Sent Yet** → turn Airplane Mode off → confirm automatic single delivery (no duplicates).
7. **Member Removal & Key Rotation (`SP-003`):** Remove Phone B from the circle on Phone A → confirm Phone B's pin disappears immediately, circle `key_version` increments, and Phone B cannot read new locations/zones.
8. **Notification Permission Banner (`SP-012`):** Deny notification permission on Android 13+ → confirm `DashboardScreen` shows the **Notifications are disabled** banner with working **Enable** button.
9. **Account Switching Isolation (`SP-007`):** Sign out of Account A on Phone A and sign into Account C → confirm zero Account A map pins, zones, trips, or safety logs appear.
10. **Background Screen-Off Tracking (`SP-011`):** Lock Phone A's screen for 5 minutes with live location enabled → confirm ongoing foreground notification remains visible and unlocks heal the WebSocket immediately.

---

## 10. Recommended Next Steps

1. **Run `SP-014` on two physical Android devices** using the checklist above and record the hardware results in `docs/SHIELDPULSE_STABILIZATION_PLAN.md`.
2. **Proceed to the Visual & UX Product Redesign Phase** (only after `SP-014` passes, keeping the stabilized backend/crypto/offline core intact).
3. **Optional Next Engineering Upgrades (Post-Stabilization):**
   - Wire real Android battery-level sensor into `liveSafetyDecisionProvider`.
   - Add local self-signed TLS option for LAN testing before any future public deployment.
   - Add automated Flutter integration tests running against a live local `uvicorn` instance.
   - Initialize a Git repository in `/home/muhammadsalman/Documents/SheildPulse` to protect future iterations with version control.
