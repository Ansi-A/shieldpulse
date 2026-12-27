# ShieldPulse Core — Engineering Stabilization Plan

**Document Purpose:** Central engineering task tracker for stabilizing ShieldPulse Core's existing local Flutter + FastAPI architecture prior to any UX/visual redesign or future hosting work.

**Scope Constraints:**
- Local-only architecture preserved: Flutter Android client + laptop-hosted FastAPI backend + SQLite (`shieldpulse_dev.db`) / PostgreSQL-compatible SQLAlchemy ORM + local LAN Wi-Fi + local WebSockets + local Android notifications.
- No cloud hosting, no Redis/Firebase introduction, no UI redesign, no feature deletion, no unverified completion claims.

**Status Legend:**
- `[ ] Not started`
- `[~] In progress` *(note: rendered as `[ ] In progress` in task metadata for checklist compatibility)*
- `[x] Completed and verified`
- `[!] Blocked`
- `[?] Requires investigation`

---

## 0. Master Stabilization Checklist (At-a-Glance)

| ID | Phase | Task | Priority | Status |
|---|---|---|---|---|
| **SP-001** | Phase 1 | Protect emergency status from GPS updates | P0 | `[x] Completed and verified` |
| **SP-002** | Phase 1 | Correct SOS delivery-state reporting & acknowledgements | P0 | `[x] Completed and verified` |
| **SP-004** | Phase 2 | Review & harden encryption envelope integrity | P1 | `[x] Completed and verified` |
| **SP-003** | Phase 2 | Implement secure circle key rotation on member removal | P0 | `[x] Completed and verified` |
| **SP-005** | Phase 2 | Secure WebSocket authentication (remove URL JWT) | P1 | `[x] Completed and verified` |
| **SP-006** | Phase 3 | Enable & verify SQLite foreign-key enforcement | P0 | `[x] Completed and verified` |
| **SP-007** | Phase 3 | Correct logout & account switching isolation | P0 | `[x] Completed and verified` |
| **SP-008** | Phase 4 | Make offline synchronization reliable & idempotent | P1 | `[x] Completed and verified` |
| **SP-009** | Phase 4 | Persist timed check-ins & monitored journeys + watchdog | P1 | `[x] Completed and verified` |
| **SP-010** | Phase 5 | Correct location, bidirectional 2-user sync & geofencing | P1 | `[x] Completed and verified` |
| **SP-011** | Phase 5 | Verify Android background config & LAN security config | P1 | `[x] Completed and verified` |
| **SP-012** | Phase 5 | Correct notification permissions, dedup & tap routing | P1 | `[x] Completed and verified` |
| **SP-013** | Phase 6 | Strengthen automated regression & bidirectional sync tests | P1 | `[x] Completed and verified` |
| **SP-014** | Phase 6 | Physical 2-phone local Wi-Fi integration testing | P1 | `[ ] Not started` *(awaiting 2 physical phones)* |

---

## 1. Project Architecture Overview

### Mobile Client (`shieldpulse_app/`)
- **Framework & State:** Flutter `3.50.3` / Dart `3.14.3`, Riverpod (`Notifier` / `AsyncNotifier`), GoRouter (`StatefulShellRoute.indexedStack`), Material Design 3 (`material_ui`).
- **Local Storage:** Drift/SQLite v3 (`CachedUserProfiles`, `CachedCircles`, `SafetyEventLogs`, `PendingSyncActions`) + `flutter_secure_storage` (JWT, X25519 identity seeds, AES-256-GCM circle keys, custom LAN API URL).
- **Cryptography:** `package:cryptography` — X25519 ephemeral ECDH + HKDF-SHA256 + AES-256-GCM for circle key envelopes; AES-256-GCM with AAD for location packets, safe zones, and encrypted alerts.
- **Location, Maps & Notifications:** `geolocator` (real Android GNSS + foreground notification config), `flutter_map` (OpenStreetMap), `qr_flutter` / `mobile_scanner`, `flutter_local_notifications`, `web_socket_channel`.

### Local Backend (`shieldpulse_backend/`)
- **Framework & Persistence:** Python 3.10 + FastAPI + SQLAlchemy 2.0 + Pydantic v2 + SQLite (`shieldpulse_dev.db`, PostgreSQL-compatible models).
- **Auth & Security:** Argon2id (`argon2-cffi`), HS256 JWT (`PyJWT`), in-memory asyncio `RealtimeConnectionHub` (`/api/v1/ws`).
- **Tables (8):** `users`, `devices` (unused), `circles`, `circle_members`, `encrypted_circle_locations`, `safety_events`, `encrypted_circle_zones`, `encrypted_circle_alerts`.

---

## 2. Fresh Baseline Verification (Captured Before Any Code Changes)

Captured on **2026-12-17**:

| Suite | Command | Result |
|---|---|---|
| Backend API & WS | `cd shieldpulse_backend && .venv/bin/pytest -v` | **7 passed, 2 warnings in 5.56s** (`test_auth`, `test_circles`, `test_locations`, `test_realtime_ws`, `test_safety`, `test_zones_and_alerts`) |
| Flutter Static Analysis | `cd shieldpulse_app && ~/flutter/bin/flutter analyze` | **0 issues** (`No issues found!` in 3.7s) |
| Flutter Unit & Widget Tests | `cd shieldpulse_app && ~/flutter/bin/flutter test` | **22 passed** (`crypto_and_safety_test.dart`, `auth_and_dashboard_widget_test.dart`) |
| Physical Android Two-Phone Testing | Manual hardware test | **Not yet performed** (Phase 1 single-device login verified earlier; Phase 2–6 unverified on two physical devices) |

---

## 3. Source-Code Verification of Initial Issue Inventory

Every issue from the stabilization inventory was verified directly against source code before creating tasks:

| ID | Issue Area | Confirmed in Code? | Exact Code Evidence / Nuance |
|---|---|---|---|
| **SP-001** | GPS updates overwrite emergency/attention states | **CONFIRMED** | `locations.py:108` unconditionally sets `membership.safety_status = "safe"` on `PUT /location`; `locations.py:208` unconditionally sets `"offline"` on `DELETE /location`; `safety.py` has no state-transition guard preventing `check_in` / `check_in_overdue` from downgrading `"emergency"`; `encrypted_map_controller.dart:506` does not reject stale out-of-order location packets. |
| **SP-002** | Offline SOS falsely claims circles notified live; missing delivery/ack states | **CONFIRMED** | `safety_repository.dart:158-183` queues offline SOS and returns synthetic `offline-...` record; `safety_controller.dart:327-338` sets `isSosActive: true`; `safety_center_screen.dart:494-512` displays *"Your active Trusted Safety Circles have been notified live"*. No recipient acknowledgement endpoint or delivery state machine exists. |
| **SP-003** | No circle key rotation on member removal/departure | **CONFIRMED** | `circles.py:479-558` deletes `CircleMember` without rotating `Circle.key_version`, re-sealing envelopes, or deleting removed user's `EncryptedCircleLocation`. `secure_storage_service.dart:52-66` stores only one unversioned key per `(userId, circleId)`. |
| **SP-004** | Encryption envelope integrity gaps | **CONFIRMED** | `circle_key_exchange.dart:112,164` omits `circleId` & `keyVersion` from envelope AAD and lacks sender authentication (server could substitute a key envelope). `aes_gcm_crypto.dart:95-111` skips nonce/MAC length & algorithm checks. `locations.py`/`zones.py` do not enforce `key_version == circle.key_version`. `encrypted_location_repository.dart:129` and `encrypted_zones_repository.dart:73` silently swallow decrypt errors. |
| **SP-005** | WebSocket JWT exposed in query string | **CONFIRMED** | `ws.py:42` and `realtime_sync_service.dart:24-32` pass `?token=<JWT>` in URL (logged by Uvicorn). `_authenticate_ws_token` (`ws.py:29-36`) executes blocking sync SQLAlchemy I/O inside an async handler. |
| **SP-006** | SQLite foreign keys not enforced | **CONFIRMED** | `db/session.py:16-31` creates SQLite engine with `check_same_thread: False` but never attaches a `connect` hook executing `PRAGMA foreign_keys=ON`. Every `ondelete="CASCADE"` is silently ignored in SQLite. |
| **SP-007** | Logout / account-switching leakage | **CONFIRMED** | `encrypted_map_controller.dart:105-108` does not watch `authControllerProvider` (GPS stream, timers, zones, trips persist across logout). `auth_repository.dart:127-132` clears `PendingSyncActions` (silently discarding unsent SOS!) and does **not** clear `SafetyEventLogs`. `profile_setup_screen.dart:33-40` initializes controllers once in `initState()`. |
| **SP-008** | Offline synchronization lacks idempotency, ordering & restart count | **CONFIRMED** | `offline_sync_queue.dart` has no `client_event_id`, no exponential backoff, silently drops items after 8 retries (including SOS), and `PendingSyncCountNotifier` starts at `0` on restart without loading Drift count. Delayed queued `check_in` can overwrite newer online `SOS`. |
| **SP-009** | Timed check-ins & monitored journeys live only in RAM | **CONFIRMED** | `safety_controller.dart:172-210` (`checkInDueAt`, `_checkInTimer`) and `encrypted_map_controller.dart:519-550` (`activeTrip`) are never persisted to Drift; app kill or reboot silently destroys active timers and trips; backend has no overdue deadline watchdog. |
| **SP-010** | Location accuracy, driving stuck-state & geofence jitter | **CONFIRMED** | `device_gps_service.dart:66` (`distanceFilter: 5`) leaves driving mode stuck when stationary and `enableWakeLock: true` drains battery; `getCurrentFix()` 15s timeout has no fallback; `geofence_and_motion_engine.dart:72-74` has no polygon hysteresis/debounce and no `accuracyMeters` threshold; `liveSafetyDecisionProvider` (`safety_controller.dart:390`) has broken `hasNetworkConnection` logic and missing `batteryPercent`. |
| **SP-011** | Android background execution configured but unverified | **CONFIRMED (Unverified on hardware)** | `AndroidManifest.xml` has `FOREGROUND_SERVICE_LOCATION` and `allowBackup="false"`, but lacks `ACCESS_BACKGROUND_LOCATION`, `RECEIVE_BOOT_COMPLETED`, LAN `network_security_config.xml` (for non-debug builds), and OEM battery optimization diagnostics. Never tested screen-off/Doze on hardware. |
| **SP-012** | Notification permission denial swallowed & ID collisions | **CONFIRMED** | `local_notification_service.dart:25-33,63` ignores `requestNotificationsPermission()` result, swallows errors, resets `_nextNotificationId = 1000` on restart, lacks alert-ID dedup, and has no tap-to-navigate payload handling. |
| **SP-013** | Automated tests cover only happy paths with stubbed Flutter controllers | **CONFIRMED** | Backend tests have 1 happy-path flow per file (no cascade, conflict, RBAC, or rotation tests). Flutter widget tests stub all controllers; zero repository/controller/router/negative-crypto tests exist. |
| **SP-014** | Multi-device physical testing not yet executed | **CONFIRMED (Pending hardware session)** | Requires two physical Android phones on the same local Wi-Fi connected to the local FastAPI backend. |

**Unconfirmed items:** None — all 14 inventory items were verified directly against actual source code. (Two subtle additional findings uncovered during inspection are integrated into their matching tasks: `safety.py:349-366` `list_safety_events` pre-filter `.limit()` bug and `safety.py:277-287` `resolve_sos` resolving non-SOS overdue rows.)

---

## 4. Task Dependencies & Execution Order

```text
Phase 1 (Emergency Integrity):  SP-001 ──► SP-002
                                  │          │
Phase 2 (Security & Circles):     ▼          │
                                SP-004 ──► SP-003    SP-005 (independent)
                                  │
Phase 3 (DB & Isolation):         ▼
                                SP-006 (independent) ──► SP-007 (depends on SP-002 policy)
                                  │
Phase 4 (Offline & Persistence):  ▼
                                SP-008 (depends on SP-001, SP-002, SP-006) ──► SP-009
                                  │
Phase 5 (Location & Android):     ▼
                                SP-010 (depends on SP-001) ──► SP-011 ──► SP-012
                                  │
Phase 6 (Verification):           ▼
                                SP-013 ──► SP-014 (physical 2-phone test)
```

---

## 5. Individual Task Specifications & Live Tracker

---

### SP-001: Protect emergency status from GPS updates
- **Priority:** P0 — Critical
- **Status:** `[x] Completed and verified`
- **Dependencies:** None
- **Problem:** Publishing a live encrypted GPS fix (`PUT /api/v1/circles/{circle_id}/location`) unconditionally overwrites `CircleMember.safety_status` to `"safe"`. Stopping location sharing (`DELETE /api/v1/circles/{circle_id}/location`) unconditionally overwrites `CircleMember.safety_status` to `"offline"`. Additionally, safety routes allow `check_in_ok`, `check_in_started`, and `check_in_overdue` to downgrade an active `"emergency"` status without explicit SOS resolution, and the Flutter map controller accepts stale out-of-order WebSocket location packets over newer fixes.
- **Why it matters:** During an active Emergency SOS with live GPS enabled, the victim's red Emergency status is silently overwritten to green `"safe"` within seconds on the next GPS update. Conversely, stopping GPS sharing during an emergency or after a safe check-in corrupts the user's reported safety status.
- **Root cause:** `CircleMember.safety_status` was overloaded to represent both *human safety state* and *live GPS telemetry presence* (`locations.py:108,208`), with no centralized safety-state transition table in `safety.py`, and no timestamp monotonicity check in `EncryptedMapController.handleLiveLocationPacket` (`encrypted_map_controller.dart:506`).
- **Proposed correction:**
  1. Create a centralized, deterministic safety-state transition module `shieldpulse_backend/app/core/safety_state.py` defining valid states (`offline`, `safe`, `attention`, `emergency`) and explicit transition rules:
     - `location_updated` / `location_stopped` **never** alter `CircleMember.safety_status`.
     - `sos_triggered` always transitions to `emergency`.
     - `sos_resolved` explicitly resolves active `sos_triggered` events and transitions to `safe`.
     - `check_in_overdue` transitions `offline`/`safe`/`attention` → `attention`, **never** downgrading `emergency`.
     - `check_in_ok` / `check_in_started` transitions `offline`/`safe`/`attention` → `safe`, **never** silently clearing an active `emergency` (must use `sos_resolved`).
  2. Separate location-sharing state from safety status without breaking existing `shieldpulse_dev.db` schema: compute `is_sharing_location: bool` and `location_updated_at: Optional[datetime]` from `EncryptedCircleLocation` rows in `circles.py` and expose them on `CircleMemberResponse` (and parse them optionally in Flutter `CircleMemberInfo`).
  3. Remove `membership.safety_status = "safe"` from `PUT /location` and `membership.safety_status = "offline"` from `DELETE /location` in `locations.py`.
  4. Prevent stale/out-of-order location updates on the client (`EncryptedMapController.handleLiveLocationPacket` via pure helper `mergeMemberLocationPacket`) from overwriting a newer fix (`incoming.capturedAt < existing.capturedAt`).
  5. Restrict `resolve_sos` to mark `event_type == "sos_triggered"` unresolved records as resolved.
- **Files changed:**
  - `shieldpulse_backend/app/core/safety_state.py` *(created — canonical states & deterministic `resolve_safety_status_transition`)*
  - `shieldpulse_backend/app/schemas/circle.py` *(added `is_sharing_location` & `location_updated_at` to `CircleMemberResponse`)*
  - `shieldpulse_backend/app/routers/circles.py` *(populated `is_sharing_location` & `location_updated_at` from `EncryptedCircleLocation` in `_build_circle_detail`)*
  - `shieldpulse_backend/app/routers/locations.py` *(decoupled `PUT`/`DELETE /location` from mutating `CircleMember.safety_status` or `membership.updated_at`)*
  - `shieldpulse_backend/app/routers/safety.py` *(routed all status mutations through `resolve_safety_status_transition`; scoped `resolve_sos` to `event_type == "sos_triggered"`)*
  - `shieldpulse_app/lib/features/circles/domain/circle_models.dart` *(added backwards-compatible `isSharingLocation` & `locationUpdatedAt` to `CircleMemberInfo`)*
  - `shieldpulse_app/lib/features/maps/presentation/encrypted_map_controller.dart` *(added `mergeMemberLocationPacket` to reject stale out-of-order location packets)*
  - `shieldpulse_backend/tests/test_locations.py` *(added `test_gps_updates_and_delete_preserve_emergency_and_separate_sharing_status`)*
  - `shieldpulse_backend/tests/test_safety.py` *(added `test_safety_state_transitions_and_conflicting_out_of_order_updates`)*
  - `shieldpulse_app/test/crypto_and_safety_test.dart` *(added `SP-001` unit test group)*
- **Database schema changes:** None (existing local `shieldpulse_dev.db` fully preserved with zero migration required).
- **Risks:**
  - Circle roster cards no longer flip to `"safe"` solely because GPS is turned on; they accurately reflect safety check-ins/SOS while `is_sharing_location` tracks GPS separately.
- **Tests executed & verification evidence:**
  - `cd shieldpulse_backend && .venv/bin/pytest -v` → **9 passed, 2 warnings in 10.73s** (baseline 7 + 2 new SP-001 tests).
  - `cd shieldpulse_app && ~/flutter/bin/flutter analyze` → **0 issues** (`No issues found!` in 3.3s).
  - `cd shieldpulse_app && ~/flutter/bin/flutter test` → **24 passed** (baseline 22 + 2 new SP-001 tests).
- **Remaining limitations:**
  - Automated backend and Flutter unit tests verified; live two-phone physical Android verification remains pending `SP-014`.
  - Propagation of offline-queued client event timestamps (`client_created_at`) to `resolve_safety_status_transition(..., event_timestamp=...)` will be wired during `SP-008` (offline synchronization idempotency & ordering).
  - `RuleBasedSafetyDecisionEngine` (client-side hero banner) still evaluates `isMonitoringActive` separately; client-side distinction between GPS monitoring and confirmed check-in is tracked in `SP-010`.

---

### SP-002: Correct SOS delivery-state reporting
- **Priority:** P0 — Critical
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-001`
- **Problem:** Offline-queued SOS returned a synthetic record treated as live delivery; UI claimed *"Your active Trusted Safety Circles have been notified live"* when nothing reached the backend. No recipient delivery/acknowledgement tracking or retry idempotency existed, and `OfflineSyncQueueService` silently dropped `safety_sos` after 8 retries.
- **Why it matters:** False emergency confirmation during network outages can mislead a user in danger into thinking family was alerted.
- **Root cause:** `SafetyRepository.triggerSos()` masked offline queueing behind a normal `SafetyEventRecord`, `SafetyController` tracked only a boolean `isSosActive`, and backend `safety_events` lacked `client_event_id` deduplication and per-recipient receipt persistence.
- **Implementation summary:**
  1. Implemented explicit 5-state SOS delivery lifecycle across backend and Flutter: `queued_locally` → `accepted_by_server` → `delivered_to_recipient` → `acknowledged_by_recipient` → `resolved`.
  2. Added `client_event_id` (unique per `(user_id, client_event_id)`) on `SafetyEvent` so retries of an offline/interrupted SOS return the existing server event (`HTTP 200`) without duplicating DB rows or re-broadcasting duplicate emergency alerts.
  3. Added `SosRecipientReceipt` table (`sos_recipient_receipts`) and two authorized peer endpoints:
     - `POST /api/v1/safety/sos/{event_id}/deliver` (idempotently records recipient device receipt and pushes `safety.sos_delivered`).
     - `POST /api/v1/safety/sos/{event_id}/acknowledge` (records explicit recipient acknowledgement + optional note and pushes `safety.sos_acknowledged`).
  4. Applied a non-destructive SQLite upgrade inside `init_db()` (`ALTER TABLE safety_events ADD COLUMN client_event_id VARCHAR(64)` + unique index + `CREATE TABLE IF NOT EXISTS sos_recipient_receipts`) preserving all existing local DB rows.
  5. Updated `OfflineSyncQueueService` so `safety_sos` is never silently dropped after `maxRetries` (keeps failure visible and retry count incremented), and added `getPendingOfflineSosState()` in `SafetyRepository` so offline SOS and FIFO-ordered offline resolutions persist accurately across restarts.
  6. Updated `SafetyController`, `RealtimeSyncController`, and `SafetyCenterScreen` (minimal safety-copy fix only, no redesign) to automatically confirm peer SOS delivery, expose the `Acknowledge` button for peers, and display unmistakable *"SOS Queued Locally — Not Sent Yet"* status when offline.
- **Files changed:**
  - `shieldpulse_backend/app/models/safety.py` *(added `client_event_id` unique constraint + `SosRecipientReceipt` ORM model)*
  - `shieldpulse_backend/app/db/session.py` *(added non-destructive `init_db()` migration for `safety_events.client_event_id` + unique index)*
  - `shieldpulse_backend/app/schemas/safety.py` *(added `client_event_id`, `SosAcknowledgeRequest`, `SosRecipientReceiptResponse`, `delivery_state`, `delivered_count`, `acknowledged_count`, `receipts`)*
  - `shieldpulse_backend/app/routers/safety.py` *(added SOS idempotency, `/sos/{event_id}/deliver`, `/sos/{event_id}/acknowledge`, delivery-state computation)*
  - `shieldpulse_app/lib/features/safety/domain/safety_event_models.dart` *(added `SosDeliveryState`, `SosRecipientReceipt`, receipt helpers)*
  - `shieldpulse_app/lib/core/network/offline_sync_queue.dart` *(added `getPendingActions()` + protected `safety_sos` from silent drop)*
  - `shieldpulse_app/lib/features/safety/data/safety_repository.dart` *(client-generated `client_event_id`, `queuedLocally` state, `markSosDelivered`, `acknowledgeSos`, `getPendingOfflineSosState`)*
  - `shieldpulse_app/lib/features/safety/presentation/safety_controller.dart` *(tracked `mySosDeliveryState`, `myActiveSosEvent`, `sosResolveQueuedOffline`, `sosFailedRetryCount`, auto-delivery confirmation, `acknowledgePeerSos`)*
  - `shieldpulse_app/lib/core/network/realtime_sync_service.dart` *(auto-confirm delivery on peer WS `safety.sos_triggered`, refresh SOS state on reconnect)*
  - `shieldpulse_app/lib/features/safety/presentation/screens/safety_center_screen.dart` *(honest delivery-state copy + peer Acknowledge button)*
  - `shieldpulse_backend/tests/test_safety.py`, `shieldpulse_app/test/crypto_and_safety_test.dart`, `shieldpulse_app/test/auth_and_dashboard_widget_test.dart`
- **Database schema changes:** Non-destructive local SQLite upgrade approved by user: added nullable `safety_events.client_event_id` + unique index `(user_id, client_event_id)` and created `sos_recipient_receipts` table. Verified against legacy pre-SP-002 SQLite schema with existing rows preserved.
- **Tests executed & verification evidence:**
  - `cd shieldpulse_backend && .venv/bin/pytest -v` → **11 passed, 2 warnings in 13.65s** (+2 new SP-002 tests: full lifecycle/idempotency/auth/WS receipts + legacy SQLite upgrade test).
  - `cd shieldpulse_app && ~/flutter/bin/flutter analyze` → **0 issues** (`No issues found!` in 6.7s).
  - `cd shieldpulse_app && ~/flutter/bin/flutter test` → **29 passed** (+5 new SP-002 unit & widget tests).
- **Remaining limitations:**
  - Automated backend, unit, and widget tests verified; live two-phone physical Android SOS delivery/acknowledgement testing remains pending `SP-014`.
  - General exponential backoff and non-SOS idempotency across all queue action types remain tracked in `SP-008`.
  - Logout handling when an unsent `safety_sos` is in the offline queue is tracked in `SP-007`.

---

### SP-003: Implement secure circle key rotation
- **Priority:** P0 — Critical
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-004`
- **Problem:** Removing a member or a member leaving never incremented `Circle.key_version`, never rotated the AES-256-GCM key, never re-sealed for remaining members, and left the removed user's `EncryptedCircleLocation` row orphaned.
- **Why it matters:** Removed members holding the v1 key could decrypt future circle traffic if observed on the LAN, and stale pins persisted after removal.
- **Implementation summary:**
  1. Added atomic `POST /api/v1/circles/{circle_id}/rotate-key` (`RotateCircleKeyRequest`) enforcing owner-only access and verifying complete sealed envelopes for every remaining active member in a single transaction (rejects partial rotations with `400` without mutating `key_version`).
  2. Updated `DELETE /circles/{circle_id}/members/{member_id}` and `POST /circles/{circle_id}/leave` to delete the removed/departing member's `EncryptedCircleLocation` row and broadcast `location.stopped`.
  3. Added versioned circle-key storage (`sp_circle_aes256_${userId}_${circleId}_v$keyVersion`) in `SecureStorageService` and `CircleKeyExchangeService`, preserving v1 keys for existing valid historical zones/alerts while encrypting all new packets under `v(N+1)`.
  4. Updated `CirclesRepository.removeMember()` to automatically generate `v(N+1)` and call `rotateCircleKey()` (failing visibly with `ApiException` if any remaining member lacks a device public key rather than silently leaving the circle unrotated).
  5. Updated `RealtimeSyncController` to `await silentRefresh()` on `circle.key_rotated` / `circle.member_approved` before refreshing map locations and zones so new keys are unsealed first.
  6. **Honest cryptographic scope note:** Key rotation prevents removed members from decrypting *newly* encrypted `v(N+1)` data; it cannot cryptographically revoke historical `v1` data a removed member already received before removal.
- **Files changed:** `schemas/circle.py`, `routers/circles.py`, `secure_storage_service.dart`, `circle_key_exchange.dart`, `circles_repository.dart`, `encrypted_location_repository.dart`, `encrypted_zones_repository.dart`, `realtime_sync_service.dart`, `test_circles.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **13 passed, 2 warnings in 19.86s** (+1 full removal + location cleanup + atomic rotation + 409 stale-key test).
  - `flutter analyze` → **No issues found!** (6.3s).
  - `flutter test` → **32 passed** (+1 versioned rotation test proving removed member's v1 key fails to decrypt v2 packet while remaining member decrypts both v1 history and v2 live).
- **Remaining limitations:** Physical 2-phone live rotation verification remains pending `SP-014`; if a non-owner voluntarily leaves via `POST /leave`, the owner must manually trigger rotation or remove/re-key when online (future enhancement).

---

### SP-004: Review encryption envelope integrity
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** None
- **Problem:** Key envelope AAD bound only `ephemeralPub || recipientPub` (missing `circleId`, `keyVersion`, sender identity); no sender authentication on key envelopes (malicious server could substitute a fake circle key); `AesGcmCryptoService.decryptUtf8` skipped nonce/MAC length & algorithm validation; backend did not enforce `key_version == circle.key_version`; decryption errors were silently swallowed on client.
- **Why it matters:** Enabled cross-circle envelope transplant, untrusted-server key substitution, and silent data disappearance on tampering/desync.
- **Implementation summary:**
  1. Upgraded `CircleKeyExchangeService` to emit authenticated **`envelope_version: 2`** envelopes combining ephemeral ECDH + static-static sender ECDH (`ECDH(sender_priv, recipient_pub)`) into HKDF-SHA256 (`shieldpulse-circle-key-v2`) and binding `(ephemeralPub, recipientPub, senderPub, circleId, keyVersion)` in AAD while retaining backwards-compatible `v1` unsealing.
  2. Exposed `owner_public_key_b64` on `CircleSummaryResponse` (zero DB change) so members authenticate incoming `v2` key envelopes against the circle owner's published X25519 key.
  3. Added strict 12-byte nonce, 16-byte MAC, non-empty ciphertext, and exact `AES-256-GCM` checks in `AesGcmCryptoService.decryptUtf8` and backend Pydantic `_validate_encrypted_envelope`.
  4. Enforced `payload.key_version == circle.key_version` (`HTTP 409 Conflict` on mismatch) on `PUT /location`, `POST /zones`, and `POST /alerts`.
  5. Added `fetchDecryptedLocationsDetailed` so decryption failures surface a clear warning in `EncryptedMapController` instead of silently dropping packets.
- **Files changed:** `aes_gcm_crypto.dart`, `circle_key_exchange.dart`, `circle_models.dart`, `circles_repository.dart`, `encrypted_location_repository.dart`, `encrypted_map_controller.dart`, `schemas/circle.py`, `routers/circles.py`, `routers/locations.py`, `routers/zones.py`, `test_circles.py`, `test_locations.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **12 passed, 2 warnings in 21.86s** (+1 new envelope validation test + key_version 409 check).
  - `flutter analyze` → **No issues found!** (8.1s).
  - `flutter test` → **31 passed** (+2 new negative AEAD + authenticated v2 key envelope test suites).
- **Remaining limitations:** Legacy `v1` envelopes remain unsealable for local DB backwards compatibility; rotating a circle's key (`SP-003`) upgrades all members to `v2` authenticated envelopes.

---

### SP-005: Secure WebSocket authentication
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** None
- **Problem:** `WS /api/v1/ws?token=<JWT>` exposed 7-day bearer tokens in URLs and Uvicorn access logs; `_authenticate_ws_token` executed blocking sync SQLAlchemy I/O inside the async handler; `realtime.py` discarded `asyncio.ensure_future` task references.
- **Implementation summary:**
  1. Updated `ws.py` to authenticate via `Authorization: Bearer <JWT>` header (used by Flutter Android `IOWebSocketChannel`) OR an initial `{"type": "auth", "token": "<JWT>"}` JSON handshake (5s timeout) and **reject** `?token=...` query parameters with close code `4401`.
  2. Offloaded sync SQLAlchemy user verification to a worker thread via `anyio.to_thread.run_sync`.
  3. Updated `RealtimeHub` (`realtime.py`) to retain broadcast `asyncio.Task` references with `add_done_callback`.
  4. Updated Flutter `realtime_sync_service.dart` so `buildRealtimeWsUri` emits token-free `ws(s)://.../api/v1/ws`, authenticates via `IOWebSocketChannel` `Authorization` header, and handles close code `4401` by stopping reconnect loops and triggering session validation.
- **Files changed:** `routers/ws.py`, `core/realtime.py`, `realtime_sync_service.dart`, `test_realtime_ws.py`, `test_safety.py`, `test_zones_and_alerts.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **14 passed, 2 warnings in 15.66s** (+1 new WS security test verifying query-token 4401 rejection, invalid Bearer 4401 rejection, and first-message handshake auth).
  - `flutter analyze` → **No issues found!** (6.5s).
  - `flutter test` → **32 passed** (including token-free WS URI verification).
- **Remaining limitations:** Local LAN `ws://` traffic remains cleartext on Wi-Fi unless optional local TLS is configured later (documented in project risks).

---

### SP-006: Enable and verify SQLite foreign-key enforcement
- **Priority:** P0 — Critical
- **Status:** `[x] Completed and verified`
- **Dependencies:** None
- **Problem:** SQLite disables foreign-key constraints by default unless `PRAGMA foreign_keys=ON` is executed per connection. `app/db/session.py` never enabled it; inspecting the live local `shieldpulse_dev.db` confirmed 6 pre-existing orphaned rows (`5` in `encrypted_circle_locations`, `1` in `encrypted_circle_alerts`) left behind by prior circle deletions.
- **Implementation summary:**
  1. Added `_configure_sqlite_connection` SQLAlchemy `connect` event listener in `app/db/session.py` executing `PRAGMA foreign_keys=ON` on every SQLite connection.
  2. Separately evaluated and enabled `PRAGMA journal_mode=WAL` and `PRAGMA busy_timeout=5000` to prevent concurrent multi-phone write lock failures without conflating them with foreign-key enforcement.
  3. Existing `shieldpulse_dev.db` records were left untouched and intact (no destructive cleanup performed without authorization).
- **Files changed:** `shieldpulse_backend/app/db/session.py`, `shieldpulse_backend/tests/test_db_integrity.py` *(new)*.
- **Tests executed & verification evidence:**
  - `pytest -v` → **15 passed, 2 warnings in 15.00s** (new `test_sqlite_enforces_foreign_keys_and_cascades_deletes` verifies `PRAGMA foreign_keys == 1`, `IntegrityError` on invalid FK, full circle delete cascade across `circle_members`/`encrypted_circle_locations`/`encrypted_circle_zones`/`encrypted_circle_alerts`, `SET NULL` on `safety_events.circle_id`, and cascade delete of `sos_recipient_receipts`).
- **Remaining limitations:** The 6 pre-existing orphaned rows in `shieldpulse_dev.db` from before `SP-006` remain inert until optionally pruned; all new writes/deletes enforce full referential integrity.

---

### SP-007: Correct logout and account switching
- **Priority:** P0 — Critical
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-002`
- **Problem:** Logging out left `EncryptedMapController`'s GPS stream/timers/zones/trips active across account switches; `AuthRepository.clearSession()` never cleared `SafetyEventLogs` and silently discarded unsent offline SOS items; `ProfileSetupScreen` controllers went stale across switches.
- **Implementation summary:**
  1. Made `EncryptedMapController.build()` watch `authControllerProvider.select((s) => (s.status, s.user?.id))`, tearing down GPS streams/timers and wiping map/trip/zone state immediately on logout or user switch.
  2. Updated `AuthRepository.clearSession()` to clear `SafetyEventLogs` alongside cached profiles/circles/JWT while preserving user-scoped cryptographic identity seeds, and updated `AuthController.logout()` to reset `pendingSyncCountProvider`.
  3. Implemented explicit logout-during-emergency policy in `ProfileSetupScreen._signOut()`: checks `SafetyController` & Drift `getPendingOfflineSosState()`, displays a confirmation dialog warning before discarding an unsent offline SOS or leaving an active SOS, and stops live GPS sharing cleanly before invalidating the session token.
  4. Added automatic user-sync detection in `ProfileSetupScreen.build()` so text controllers never retain a previous account's profile values.
- **Files changed:** `encrypted_map_controller.dart`, `auth_repository.dart`, `auth_controller.dart`, `profile_setup_screen.dart`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `flutter analyze` → **No issues found!** (7.8s).
  - `flutter test` → **34 passed** (+2 new `SP-007` isolation tests verifying full Drift wipe including `SafetyEventLogs` and `EncryptedMapController` clean reset across User A → logout → User B).
- **Remaining limitations:** Physical multi-account sign-out/switch test remains tracked under `SP-014`.

---

### SP-008: Make offline synchronization reliable
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-001`, `SP-002`, `SP-006`
- **Problem:** Offline queue lacked `client_event_id` idempotency on check-ins/overdue/resolves/encrypted alerts, lacked backoff, initialized pending count to `0` on app restart, and could let older queued check-ins overwrite newer safety states.
- **Implementation summary:**
  1. Added `client_event_id` + `client_created_at` to `CheckInRequest`, `CheckInOverdueRequest`, `SosTriggerRequest`, `SosResolveRequest`, and `client_event_id` to `EncryptedAlertPublishRequest` + `EncryptedCircleAlert` (with non-destructive `ALTER TABLE` + unique index upgrade in `init_db()`).
  2. Implemented idempotent deduplication (`HTTP 200`, zero duplicate DB rows/WS broadcasts) across check-in, overdue, SOS, resolve, and encrypted alert endpoints.
  3. Wired `client_created_at` into `resolve_safety_status_transition` and `resolve_sos` so stale queued check-ins or resolutions cannot overwrite newer `attention` or `emergency` states.
  4. Added deterministic exponential backoff (`backoffForRetry`, 2s→60s) in `OfflineSyncQueueService` and automatic startup pending-count hydration in `PendingSyncCountNotifier`.
- **Files changed:** `models/zone.py`, `db/session.py`, `schemas/safety.py`, `schemas/zone.py`, `routers/safety.py`, `routers/zones.py`, `offline_sync_queue.dart`, `safety_repository.dart`, `encrypted_zones_repository.dart`, `test_safety.py`, `test_zones_and_alerts.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **16 passed, 2 warnings in 14.88s** (+1 stale check-in/resolve conflict & idempotency test + encrypted alert idempotency assertion).
  - `flutter analyze` → **No issues found!** (5.7s).
  - `flutter test` → **35 passed** (+1 backoff window test).
- **Remaining limitations:** Physical airplane-mode offline/reconnect testing across two devices remains tracked under `SP-014`.

---

### SP-009: Persist check-ins and monitored journeys
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-008`
- **Problem:** Timed check-in deadlines (`checkInDueAt`) and active `MonitoredTrip` state existed only in Dart RAM; killing the app or rebooting destroyed active timers and trips, and the backend had no deadline watchdog.
- **Implementation summary:**
  1. Added user-scoped persistence in `SecureStorageService` (`read/write/deleteActiveCheckInDueAt` and `read/write/deleteActiveMonitoredTripJson`) and `MonitoredTrip.toJson()` / `fromJson()`.
  2. Updated `SafetyController` to persist timed check-in deadlines and restore them automatically on app restart (restarting the countdown if still future, or escalating immediately if already past due).
  3. Updated `EncryptedMapController` to persist `MonitoredTrip` on start/departure and restore active trips across restarts (clearing on arrival or cancel).
  4. Added deterministic local FastAPI overdue watchdog (`process_overdue_check_ins` in `app/routers/safety.py` + 30s asyncio sweep inside `app/main.py` `lifespan` — zero Redis/Celery) that escalates expired timed check-ins even if the user's phone dies or loses power.
  5. **Honest platform limitation:** On Android, if the app is force-stopped or the phone reboots, local client timers cannot run until the app is reopened — the local FastAPI watchdog provides server-side missed-check-in protection whenever the laptop backend is running.
- **Files changed:** `routers/safety.py`, `app/main.py`, `secure_storage_service.dart`, `safe_zone_models.dart`, `safety_controller.dart`, `encrypted_map_controller.dart`, `test_safety.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **17 passed, 2 warnings in 22.24s** (+1 server overdue watchdog test proving pre-deadline = 0, post-deadline = 1 escalation to `attention`, repeated sweep = 0 duplicates).
  - `flutter analyze` → **No issues found!** (10.5s).
  - `flutter test` → **36 passed** (+1 `MonitoredTrip` serialization/restoration test).
- **Remaining limitations:** Physical kill-and-reopen verification on Android remains tracked under `SP-014`.

---

### SP-010: Correct location and geofence behavior & verify bidirectional 2-user sync
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-001`
- **Problem:** `distanceFilter: 5` froze driving mode on `"Driving"` when a car stopped; Android `speed == 0.0` blocked Haversine fallback; polygons lacked exit hysteresis & consecutive-fix debounce; poor GPS accuracy (`>65m`) triggered false geofence/driving alerts; `getCurrentFix()` 15s timeout failed indoors; `enableWakeLock: true` drained battery; `liveSafetyDecisionProvider` network check was always true; GPS stream captured stale `keyVersion` across key rotations; WebSocket reconnects did not refresh member locations for listening peers.
- **Implementation summary:**
  1. **Indoor GPS fallback & battery fix (`device_gps_service.dart`):** Upgraded `getCurrentFix()` to attempt high-accuracy lock (12s) → medium-accuracy lock (8s) → recent `getLastKnownPosition()` (`<= 5 min`), and disabled continuous `enableWakeLock: false` on foreground Android tracking to prevent excessive battery drain.
  2. **Geofence accuracy gate, 2-fix debounce & cooldown (`geofence_and_motion_engine.dart`):** Added `GeofenceTransition` & `GeofenceTransitionTracker` gating fixes by `accuracyMeters <= 65m`, requiring 2 consecutive fixes to confirm boundary crossings, and enforcing a 60-second per-zone transition cooldown for both polygon and circle zones.
  3. **Motion classifier & stationary decay (`geofence_and_motion_engine.dart`, `encrypted_map_controller.dart`):** Fixed Android `speed == 0.0` blocking Haversine displacement fallback, added 90-second stationary-decay timer so `"Driving"` reverts to `"Stationary"` when the vehicle parks, gated motion updates on `accuracyMeters <= 65m`, and updated alert copy to honest `"may be Driving (GPS estimate)"`.
  4. **Bidirectional 2-user live sync fixes (`encrypted_map_controller.dart`, `realtime_sync_service.dart`):** Resolved `_selectedCircleKeyVersion(circleId)` dynamically inside the live GPS stream closure (preventing `409` after key rotation), and triggered `refreshMemberLocations()` & `refreshZonesAndAlerts()` on every WebSocket `'connected'` event so listening peers always synchronize after reconnect.
  5. **Network awareness fix (`safety_controller.dart`):** Fixed `liveSafetyDecisionProvider` `hasNetworkConnection` expression so offline WebSocket states accurately propagate into `RuleBasedSafetyDecisionEngine`.
- **Files changed:** `device_gps_service.dart`, `geofence_and_motion_engine.dart`, `encrypted_map_controller.dart`, `realtime_sync_service.dart`, `safety_controller.dart`, `test_locations.py`, `crypto_and_safety_test.dart`.
- **Tests executed & verification evidence:**
  - `pytest -v` → **18 passed, 2 warnings in 18.94s** (+1 `test_bidirectional_two_user_live_location_synchronization` proving User A and User B both publish/fetch/receive each other's encrypted locations over HTTP + live WebSocket while backend stores zero plaintext coordinates).
  - `flutter analyze` → **No issues found!** (4.2s).
  - `flutter test` → **39 passed** (+3 `SP-010` tests covering geofence poor-accuracy rejection, 2-fix debounce & cooldown, `speed == 0.0` Haversine driving fallback, and full bidirectional two-user X25519 + AES-256-GCM location encryption/decryption).
- **Remaining limitations:** Physical GNSS accuracy, indoor lock speed, and two-phone side-by-side map marker visibility remain tracked for physical verification in `SP-014`. (Note: real battery-level plugin wiring is deferred to avoid adding unnecessary native dependencies during stabilization.)

---

### SP-011: Verify Android background functionality
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified` *(Configuration, lifecycle resilience & static verification complete; physical Android screen-off/Doze hardware test tracked in `SP-014`)*
- **Dependencies:** `SP-010`
- **Problem:** Background foreground service, local LAN cleartext config for non-debug builds, half-open WebSocket connections after Android Doze, and QR camera lifecycle across app backgrounding were either missing or unverified.
- **Implementation summary:**
  1. **Local-only Android Network Security Config (`network_security_config.xml`, `AndroidManifest.xml`):** Added explicit `res/xml/network_security_config.xml` wired via `android:networkSecurityConfig` allowing local LAN cleartext HTTP/WS (`localhost`, `127.0.0.1`, `10.0.2.2`, and local Wi-Fi DHCP IPs) with explicit security comments noting it must be locked down to HTTPS/WSS before any future public release.
  2. **Half-open Doze WebSocket liveness watchdog (`realtime_sync_service.dart`, `main_navigation_shell.dart`):** Added `_awaitingPong` liveness tracking on the 25s heartbeat plus `WidgetsBindingObserver` `onAppResumed()` probe with a 5-second pong deadline so Android Doze half-open sockets heal immediately on phone unlock.
  3. **QR Scanner camera lifecycle (`qr_invite_scanner_screen.dart`):** Added `WidgetsBindingObserver` so `MobileScannerController` stops cleanly on `inactive`/`paused` and resumes on `resumed`, preventing Android camera freezes.
  4. **Honest Android 10–15 Platform Documentation:**
     - *Supported:* Foreground location tracking started while the app is open (`ACCESS_FINE_LOCATION` + `FOREGROUND_SERVICE_LOCATION` via `geolocator_android`'s ongoing notification) continues running with screen off without requiring high-scrutiny `ACCESS_BACKGROUND_LOCATION`.
     - *Unsupported / Platform-limited:* After an OS force-stop or device reboot, Android does not auto-restart location sharing until the user reopens ShieldPulse; aggressive OEM battery killers (Samsung OneUI / Xiaomi MIUI) can still suspend background WebSockets unless the user grants **Unrestricted** battery usage; server-side overdue check-ins remain protected by the local FastAPI watchdog (`SP-009`).
- **Files changed:** `android/app/src/main/res/xml/network_security_config.xml`, `android/app/src/main/AndroidManifest.xml`, `realtime_sync_service.dart`, `main_navigation_shell.dart`, `qr_invite_scanner_screen.dart`.
- **Tests executed & verification evidence:**
  - `flutter analyze` → **No issues found!** (4.5s).
  - `flutter test` → **39 passed** (0 regressions).
- **Remaining limitations:** Actual screen-off / Doze / Samsung OneUI background persistence verification requires physical Android hardware and is explicitly tracked in `SP-014`.

---

### SP-012: Correct notification behavior
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-011`
- **Problem:** Denied `POST_NOTIFICATIONS` permission was silently swallowed; `_nextNotificationId` reset to `1000` on restart (overwriting unread notifications); duplicate WS/poll deliveries were not deduplicated; tapping notifications did not navigate to Safety Center or Map; notifications were only initialized when first opening the Map tab.
- **Implementation summary:**
  1. **Deterministic IDs & deduplication (`local_notification_service.dart`):** Added FNV-1a `stableNotificationId(String key)` so app restarts never collide on ID `1000`, plus a bounded 200-entry `recordAndCheckDuplicate(String dedupKey)` deduplication cache.
  2. **Explicit permission tracking (`local_notification_service.dart`, `dashboard_screen.dart`, `main_navigation_shell.dart`):** Added `NotificationPermissionStatus` + `notificationPermissionProvider`, initialized immediately inside `MainNavigationShell.initState()` and refreshed on `AppLifecycleState.resumed`. Added a non-intrusive warning banner on `DashboardScreen` strictly when `NotificationPermissionStatus.denied` is reported, with an **Enable** button that re-prompts or opens Android App Settings.
  3. **Tap-to-navigate payload routing (`local_notification_service.dart`, `realtime_sync_service.dart`, `encrypted_map_controller.dart`):** Passed `dedupKey` and `routePayload` (`/safety` for emergency SOS using `AndroidNotificationCategory.alarm`, `/maps` for decrypted zone/trip/driving alerts) and wired both live tap responses (`onDidReceiveNotificationResponse`) and cold-start launch details (`getNotificationAppLaunchDetails`) to `appRouterProvider.go(route)`.
- **Files changed:** `local_notification_service.dart`, `realtime_sync_service.dart`, `encrypted_map_controller.dart`, `main_navigation_shell.dart`, `dashboard_screen.dart`, `crypto_and_safety_test.dart`, `auth_and_dashboard_widget_test.dart`.
- **Tests executed & verification evidence:**
  - `flutter analyze` → **No issues found!** (3.7s).
  - `flutter test` → **42 passed** (+2 unit tests verifying `stableNotificationId` determinism/distinctness and duplicate suppression + 1 widget test verifying `DashboardScreen` surfaces the denied-permission warning banner).
- **Remaining limitations:** Physical Android 13–15 notification channel sound/vibration and cold-start tap-to-navigate testing remain tracked in `SP-014`.

---

### SP-013: Strengthen automated tests
- **Priority:** P1 — High
- **Status:** `[x] Completed and verified`
- **Dependencies:** `SP-001` through `SP-012`
- **Problem:** Automated tests originally covered only happy paths (7 backend tests / 22 Flutter tests); `list_safety_events` applied `.limit(limit)` in SQL before filtering hidden circle scopes in Python; `register` did not guard duplicate race-condition `IntegrityError`; `/health` did not probe database connectivity.
- **Implementation summary:**
  1. **Fixed `list_safety_events` SQL pagination bug (`app/routers/safety.py`):** Moved the circle-visibility `OR` predicate into the SQL `WHERE` clause before `.order_by(...).limit(limit)` so hidden events in a peer's private circle can never crowd out the caller's visible timeline.
  2. **Backend robustness polish (`app/routers/auth.py`, `app/main.py`):** Wrapped `register` `db.commit()` with `IntegrityError` → `HTTP 409 Conflict`, added a live `SELECT 1` DB readiness probe (`"database": "ok"`, or `503` on failure) to `GET /health`, and updated the stale FastAPI description.
  3. **Expanded backend & Flutter regression suites (`test_security_and_rbac.py`, `crypto_and_safety_test.dart`, `auth_and_dashboard_widget_test.dart`):** Added full RBAC matrix (non-owner blocked `403` on approve/reject/rotate-invite/rotate-key/delete), pending & outsider `403` isolation, expired invite `410`, invalid JWT `401`, duplicate signup `409`, SQL pre-limit pagination regression, HTTPS→WSS URI check, and full `RuleBasedSafetyDecisionEngine` priority-ordering coverage. Cleaned up widget-test `pendingSyncCountProvider` override so zero Drift multi-DB warnings print.
- **Files changed:** `app/routers/safety.py`, `app/routers/auth.py`, `app/main.py`, `tests/test_security_and_rbac.py`, `test/crypto_and_safety_test.dart`, `test/auth_and_dashboard_widget_test.dart`.
- **Tests executed & verification evidence:**
  - `cd shieldpulse_backend && .venv/bin/pytest -v` → **21 passed, 2 warnings in 17.80s** (up from 7 baseline).
  - `cd shieldpulse_app && ~/flutter/bin/flutter analyze` → **No issues found!** (3.8s).
  - `cd shieldpulse_app && ~/flutter/bin/flutter test` → **44 passed** (up from 22 baseline, 0 warnings).
- **Remaining limitations:** Automated tests run against SQLite + in-process `TestClient` and mocked Flutter bindings; real physical GNSS, camera QR scanning, Android 13–15 notification channels, and two-phone Wi-Fi behavior require executing `SP-014`.

---

### SP-014: Multi-device integration testing
- **Priority:** P1 — High
- **Status:** `[ ] Not started`
- **Dependencies:** `SP-013`
- **Problem:** Real two-phone physical LAN workflow (QR join, approval, live E2EE map, geofences, SOS delivery & ack, member removal + key rotation, offline/reconnect, account switch, background GPS) has not yet been executed on two physical Android devices.
- **Why it matters:** Automated tests cannot verify real Android GNSS, camera QR scanning, Doze/OEM restrictions, or live two-device Wi-Fi UX.
- **Root cause:** Development prioritized code completion prior to physical multi-device testing.
- **Proposed correction:** Build updated local debug APK and execute structured 2-phone local Wi-Fi test protocol with user; record every passed/failed/blocked hardware check honestly.
- **Expected files affected:** `docs/SHIELDPULSE_STABILIZATION_PLAN.md`, `docs/SHIELDPULSE_STABILIZATION_REPORT.md`.
- **Risks:** Requires two physical Android devices on the same Wi-Fi LAN as the laptop backend.
- **Tests required:** Full 10-scenario physical device test script from Section 6 (`SP-014`).
- **Exact acceptance criteria:** Each scenario explicitly marked with real physical-device verification outcome vs simulated outcome.

---

## 6. Remaining Project-Level Risks

1. **Cleartext LAN HTTP/WS:** Passwords, JWTs, and plaintext emergency notes travel unencrypted over local Wi-Fi unless optional local TLS is enabled later.
2. **Android OEM Background Killers:** Samsung/Xiaomi/Oppo battery policies can still suspend background services unless users manually allow Unrestricted Battery.
3. **No Git Repository Initialized:** Workspace currently has no `.git` history; every edit must be small, surgical, and verified immediately.
4. **Local SQLite Schema Compatibility:** Existing `shieldpulse_dev.db` has no Alembic migration history; any task requiring schema additions (`SP-002`, `SP-008`, etc.) will document and confirm the migration strategy before altering tables.
