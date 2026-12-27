# 01 — Existing ShieldPulse Core Architecture Audit (Ground Truth)

**Audit Date:** December 2026  
**Scope:** Strictly read-only, evidence-based inspection of `shieldpulse_app/` (Flutter Android) and `shieldpulse_backend/` (local FastAPI + SQLite).  
**Core Finding:** ShieldPulse Core is a well-structured, deterministic, zero-knowledge personal safety application with **zero ML/AI models** today — and importantly, **several data pipelines that ML depends on (historical GPS breadcrumbs, completed trip history, ETA targets, battery telemetry, IMU sensors, and notification interaction logs) do not yet exist in code**.

---

## 1. End-to-End System Topology

```mermaid
flowchart LR
    subgraph Android["Android Physical Device (shieldpulse_app)"]
        UI["5-Tab Monochrome UI\nHome / Map / Circles / Activity / You"]
        Riverpod["Riverpod Controllers\nAuth / Circles / Map / Safety / Realtime"]
        Geo["DeviceGpsService (geolocator)\n10s interval, 5m filter, High accuracy"]
        Rules["Deterministic Local Engines\nGeofenceEvaluator + GeofenceTransitionTracker\nRuleBasedMotionClassifier\nRuleBasedSafetyDecisionEngine"]
        Crypto["Client E2EE Crypto\nX25519 + HKDF-SHA256 + AES-256-GCM + AAD"]
        SecStore["Android EncryptedSharedPreferences\nJWT, X25519 PrivKey, Circle Keys,\nActive Check-In, Active Trip"]
        Drift["Drift SQLite (shieldpulse_core.sqlite)\n4 tables: CachedProfiles, CachedCircles,\nSafetyEventLogs, PendingSyncActions"]
        Notif["LocalNotificationService\n(triggers strictly AFTER decryption)"]
    end

    subgraph Laptop["Laptop-Hosted Local Backend (shieldpulse_backend)"]
        API["FastAPI v0.1.0 (32 HTTP + 1 WS routes)"]
        WS["RealtimeHub (WebSocket + Header Auth)"]
        Watchdog["30s Async Overdue Check-In Watchdog"]
        DB["SQLite (shieldpulse_dev.db)\n8 SQLAlchemy tables (FK enforced)"]
    end

    Geo --> Rules
    Rules --> Crypto
    Crypto -->|"Ciphertext only (LAN Wi-Fi)"| API
    Riverpod <-->|"Bearer JWT + WS"| WS
    API <--> DB
    Watchdog <--> DB
    WS -->|"Encrypted Push"| Crypto
    Crypto --> Notif
    Riverpod <--> Drift
    Riverpod <--> SecStore
```

---

## 2. Flutter Mobile Application (`shieldpulse_app/`)

### 2.1 Verified Dependencies (`pubspec.yaml`)
- **UI & Navigation:** `flutter`, `material_ui: ^1.1.0`, `go_router: ^14.6.2`, `flutter_riverpod: ^2.6.1`.
- **Networking & Realtime:** `dio: ^5.7.0`, `web_socket_channel: ^3.0.1` (`IOWebSocketChannel` with `Authorization: Bearer <token>` header on Android; no JWT in URL query params).
- **Local Storage:** `flutter_secure_storage: ^9.2.2` (Android `EncryptedSharedPreferences`), `drift: ^2.22.1`, `sqlite3_flutter_libs: ^0.5.24`.
- **Cryptography:** `cryptography: ^2.7.0` (X25519, HKDF-SHA256, AES-256-GCM).
- **Hardware & OS Integration:** `geolocator: ^13.0.2`, `flutter_map: ^7.0.2`, `latlong2: ^0.9.1`, `qr_flutter: ^4.1.0`, `mobile_scanner: ^6.0.6`, `flutter_local_notifications: ^18.0.1`.
- **Absent Packages (Critical for ML Planning):**
  - **NO** `battery_plus` (battery level is never read).
  - **NO** `sensors_plus` (no accelerometer, gyroscope, magnetometer, or barometer).
  - **NO** `connectivity_plus` (no Wi-Fi vs cellular vs signal-strength telemetry).
  - **NO** `tflite_flutter` / `onnxruntime` / `ml_linalg` (no on-device ML inference runtime).

### 2.2 Verified Screens & User Journeys
- **Onboarding & Auth:** `SplashScreen`, `WelcomeScreen`, `LoginScreen`, `RegisterScreen`, `ProfileSetupScreen`, `PrivacyOnboardingScreen`.
- **5-Tab Navigation Shell (`MainNavigationShell`):**
  1. **Home (`DashboardScreen`):** Hybrid dashboard with greeting, safety status card, active timed check-in card, active monitored trip strip, live `FlutterMap` preview (`LiveMapPreviewCard`), trusted circles + live member avatar strip, 4 quick actions, unified recent activity, and Emergency SOS access.
  2. **Map (`EncryptedMapScreen`):** Always-visible OpenStreetMap (Solo Map Mode even with 0 circles), circle switcher, opt-in live encrypted GPS toggle, interactive polygon & circle safe-zone drawing, origin→destination trip setup, scrollable member detail bottom sheet, overlays toggle, and automatic landscape split view.
  3. **Circles (`CirclesScreen`, `CircleDetailScreen`, `QrInviteScannerScreen`):** Circle creation, QR invite generation & camera scanning, manual code entry, owner-only approval with X25519 key delivery, member removal with atomic key rotation (`key_version++`).
  4. **Activity (`ActivityScreen`, `PulseMomentSheet`):** 6 filters (`All`, `Check-ins`, `Journeys`, `Places`, `Emergencies`, `Pulse Moments`), Today/Yesterday/Earlier grouping, encrypted Pulse Moment composer with live preview, scrollable detail sheets.
  5. **You (`YouScreen`):** Profile & ICE note link, live sharing status, permission links, X25519 fingerprint, Light/Dark/System theme, Reduced Motion toggle, runtime LAN server URL editor, safe logout with active/queued SOS guard.
- **Safety Center (`SafetyCenterScreen`):** Deterministic engine status card, 5-second SOS cancellation countdown, visual 5-stage `SpSosDeliveryStepper` (`Queued → Server → Delivered → Acked → Resolved`), peer SOS acknowledgement, timed check-in presets (`1m`, `15m`, `30m`, `60m`), and local Drift audit log toggle.

### 2.3 Verified Local Deterministic Engines (Already Extensible Interfaces!)
1. **`SafetyDecisionEngine`** (`lib/features/safety/domain/safety_decision_engine.dart`):
   - Abstract interface already exists (`Future<SafetyDecision> evaluate(SafetySignalSnapshot snapshot)`).
   - Current implementation: `RuleBasedSafetyDecisionEngine` (`shieldpulse.rules.v1`).
   - **Verified Implementation Gap:** `SafetySignalSnapshot` defines `int? batteryPercent`, and Rule 4 checks `batteryPercent <= 15`, **but `liveSafetyDecisionProvider` (`safety_controller.dart:544–555`) NEVER passes `batteryPercent` — it is always `null`**.
2. **`MotionClassifier`** (`lib/features/maps/domain/geofence_and_motion_engine.dart`):
   - Abstract interface already exists (`MotionClassification classify(...)`).
   - Current implementation: `RuleBasedMotionClassifier` (`shieldpulse.motion.rules.v1`) using a 3-sample moving average of GPS speed (with Haversine $\Delta d / \Delta t$ fallback when `reportedSpeedMps` is null/0 and `accuracyMeters <= 65.0`, clamped at 220 km/h) and static speed thresholds: `<2.5` km/h Stationary, `<9.0` Walking, `<23.0` Cycling, `>=23.0` Driving.
   - 90-second stuck-driving decay timer in `EncryptedMapController` (`encrypted_map_controller.dart:572–583`).
3. **`GeofenceEvaluator` & `GeofenceTransitionTracker`** (`geofence_and_motion_engine.dart`):
   - Haversine circle check (fixed `12.0m` outer exit hysteresis) + Jordan-curve ray-casting polygon check (zero polygon buffer).
   - Accuracy gate (`accuracyMeters <= 65.0m`), fixed 2-consecutive-sample debounce, and fixed `60s` per-zone transition cooldown.
4. **GPS Ingestion (`DeviceGpsService` & `EncryptedMapController`):**
   - `Geolocator.getPositionStream` uses fixed `AndroidSettings(accuracy: LocationAccuracy.high, distanceFilter: 5, intervalDuration: Duration(seconds: 10))` with an ongoing Android foreground notification (`enableWakeLock: false`).
   - **Verified Telemetry Discarded Today:** `geolocator` `Position` provides `altitude`, `altitudeAccuracy`, `speedAccuracy`, `headingAccuracy`, and `isMocked`, but `DeviceGpsService._toReading()` only copies `latitude`, `longitude`, `accuracyMeters`, `capturedAt`, `speedMetersPerSecond`, and `headingDegrees`.
   - Upload rate is fixed at `>= 8s` throttle (`_lastPublishAt`) plus a `20s` member-location poll fallback.
5. **Monitored Trips (`MonitoredTrip` in `safe_zone_models.dart`):**
   - **Verified Implementation Gap:** Although the UX specification mentions "Expected arrival (ETA)", the actual `MonitoredTrip` model has **only** `originZoneId`, `originZoneName`, `destinationZoneId`, `destinationZoneName`, `startedAt`, `hasDepartedOrigin`, `hasArrivedDestination`, `departedAt`, and `arrivedAt`. **There is NO ETA calculation, NO expected arrival timestamp, NO route geometry, and NO persisted history of completed trips** (only the single active trip JSON is stored in `SecureStorageService` and deleted on cancel/end).

### 2.4 Verified Local Storage & Android Permissions
- **Drift SQLite (`shieldpulse_core.sqlite`, schema v3):** Only 4 tables (`cached_user_profiles`, `cached_circles`, `safety_event_logs`, `pending_sync_actions`). **Zero GPS track history, zero trip history, zero notification open/dismiss telemetry.**
- **Android `EncryptedSharedPreferences` (`SecureStorageService`):** JWT token, API base URL, device master key, X25519 private key per user, versioned AES-256-GCM circle keys, active check-in deadline, active trip snapshot, theme mode, reduced motion, privacy onboarding flag.
- **Offline Sync Queue (`OfflineSyncQueueService`):** FIFO replay in Drift with exponential backoff (`1s..60s`, `maxRetries = 8` for non-SOS; SOS is **never** dropped), client-generated `client_event_id` idempotency keys.
- **Android Manifest (`AndroidManifest.xml`):** Declares `INTERNET`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, `CAMERA`, `POST_NOTIFICATIONS`, `VIBRATE`, `allowBackup="false"`. **Does NOT declare `ACCESS_BACKGROUND_LOCATION`, `RECEIVE_BOOT_COMPLETED`, or `ACTIVITY_RECOGNITION`.**

---

## 3. FastAPI Local Backend (`shieldpulse_backend/`)

### 3.1 Verified Runtime & Dependencies (`requirements.txt`)
- Python 3.10 + FastAPI + Uvicorn + SQLAlchemy 2 + Pydantic v2 + Argon2id (`argon2-cffi`) + PyJWT + SQLite (PostgreSQL-compatible via `psycopg`).
- **Zero ML libraries installed** (`scikit-learn`, `numpy`, `scipy`, `lightgbm`, `onnxruntime` are not in `requirements.txt`).
- **32 REST endpoints + 1 WebSocket (`/api/v1/ws`)** across `auth`, `users`, `keys`, `circles`, `locations`, `safety`, `zones`, and `ws`.
- **SQLite integrity:** `PRAGMA foreign_keys=ON` enabled on connections; non-destructive startup schema upgrade for `client_event_id` and `sos_recipient_receipts`.
- **Background task:** 30-second async `process_overdue_check_ins` watchdog inside FastAPI lifespan.

### 3.2 Verified SQLAlchemy Tables (8 Tables)
1. `users` — identity, Argon2id hash, name, phone, emergency note, X25519 `public_key_b64`.
2. `devices` — `device_identifier`, `platform`, `device_name`, `app_version`, `public_key_b64`, `push_token`, `last_seen_at`.
3. `circles` — `name`, `description`, `owner_id`, `invite_code`, `invite_expires_at`, `key_version`.
4. `circle_members` — `role`, `status` (`pending`/`active`), `encrypted_key_envelope`, `key_version`, `safety_status` (`offline`/`safe`/`attention`/`emergency`).
5. `encrypted_circle_locations` — **ONLY 1 latest ciphertext row per `(circle_id, user_id)`** (`UniqueConstraint`); overwrites on every update; **NO historical coordinate archive**.
6. `safety_events` — `event_type`, `safety_status`, `message`, `check_in_due_at`, `is_resolved`, `client_event_id`, `created_at`.
7. `sos_recipient_receipts` — per-recipient `delivered_at`, `acknowledged_at`, `acknowledgement_note`.
8. `encrypted_circle_zones` & `encrypted_circle_alerts` — opaque AES-256-GCM envelopes (`nonce_b64`, `ciphertext_b64`, `mac_b64`, `key_version`); server cannot inspect zone names, boundaries, alert types, or Pulse Moment content.

---

## 4. What the Existing Architecture Cannot Currently Support (Hard Constraints for ML)

1. **No Historical Mobility Data:** Neither Android Drift nor FastAPI stores past GPS trajectories, completed trips, or past geofence crossings — any supervised travel-time, ETA, route-deviation, or geofence-false-alert model has **zero historical user data today**.
2. **Zero-Knowledge Server Blindness:** Because locations, zones, trips, driving events, and Pulse Moments are E2EE before leaving Android, **the laptop FastAPI server cannot train or run inference on spatial, geofencing, ETA, driving, or alert-content features without breaking ShieldPulse's zero-knowledge guarantee** (which is strictly forbidden).
3. **Laptop Dependency When Away from Home Wi-Fi:** Any model hosted on the laptop FastAPI server is **completely unreachable** when the user leaves local Wi-Fi (precisely when journeys, driving, geofence crossings, and GPS noise occur!).
4. **Missing Sensor Modalities:** Without `battery_plus`, `connectivity_plus`, or `sensors_plus`, battery-aware scheduling, network-type prediction, and IMU-fused driving/stationarity detection lack their primary input signals.
5. **No Implicit/Explicit Feedback Labels:** Users currently have no way to mark a geofence alert as "False alert / I didn't leave", mark a notification as "Helpful / Too noisy", or log actual vs expected arrival times.
