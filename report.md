# ShieldPulse Core — Implementation & Architecture Report

**Date:** December 17, 2026  
**Project Workspace:** `/home/muhammadsalman/Documents/SheildPulse`  
**Status:** Phases 1–6 Complete (End-to-End Local MVP Built & Verified)

---

## 1. Executive Summary

**ShieldPulse Core** is an Android-first, zero-knowledge personal safety application built with **Flutter (Dart)**, **Riverpod**, **Material Design 3**, **Drift/SQLite**, and a **FastAPI + SQLAlchemy (PostgreSQL/SQLite)** backend.

Unlike traditional family tracking apps that store plaintext location histories on remote servers, ShieldPulse Core is engineered around five non-negotiable guarantees:

1. **Zero-Knowledge Privacy:** Private identity keys (`X25519`) and symmetric circle keys (`AES-256-GCM`) are generated and stored exclusively on-device inside Android `EncryptedSharedPreferences`. The backend never stores secret keys, plaintext normal GPS coordinates, safe zone names/boundaries, or encrypted notification contents.
2. **No Fake GPS Data:** Live GPS tracking is strictly **OFF by default**. No simulated coordinates or default map pins are ever fabricated; real Android GNSS/FusedLocationProvider permissions and sensors are used.
3. **No Machine Learning / AI Models in Core:** All safety evaluations, geofence boundary checks, and driving/travel mode classifications use transparent, deterministic rules placed behind swappable interfaces (`SafetyDecisionEngine` and `MotionClassifier`) for future Stage 2 anomaly detection.
4. **No Hardcoded Credentials or API Keys:** Backend secrets load strictly from environment variables (`.env`), mobile server URLs are configurable at build time (`--dart-define=API_BASE_URL`) and runtime, and interactive maps run on OpenStreetMap (`flutter_map`) with zero paid map API keys.
5. **No Dead or Placeholder Buttons:** Every UI action is wired to real navigation, API persistence, cryptographic operations, or device settings.

---

## 2. System Architecture & Zero-Knowledge Cryptographic Protocol

### Mobile Application (`shieldpulse_app/`)
- **SDK:** Flutter `3.50.3` / Dart `3.14.3`
- **State & Routing:** `flutter_riverpod`, `go_router` (auth-aware redirects + `StatefulShellRoute.indexedStack`)
- **Design System:** Material Design 3 (`material_ui`) — Dark Navy (`#0B1220`, `#131E33`) & crisp White (`#FFFFFF`) surfaces, Shield Blue (`#2563EB`) primary accent, semantic status tokens (Emerald Green = Safe, Warm Amber = Attention, Signal Red = Emergency, Neutral Grey = Offline/Standby)
- **Local Persistence:**
  - `flutter_secure_storage` (Android `EncryptedSharedPreferences`) for JWT access tokens, user-scoped X25519 private seeds, and user-scoped 256-bit AES-256-GCM Circle Keys
  - `drift` + `sqlite3_flutter_libs` (`schemaVersion = 3`) for offline profile cache, circle metadata cache, safety audit logs, and offline retry queue
- **Networking & Live Sync:** `dio` (REST + JWT interceptor) & `web_socket_channel` (auto-reconnecting authenticated WebSocket with exponential backoff and 25s ping/pong heartbeat)
- **Location, Maps, QR & Notifications:** `geolocator` (with Android Foreground Service config), `flutter_map` + `latlong2`, `qr_flutter`, `mobile_scanner`, `flutter_local_notifications`

### Backend Service (`shieldpulse_backend/`)
- **Runtime:** Python `3.10.12`, FastAPI, Uvicorn, SQLAlchemy 2.0, Pydantic v2, `pydantic-settings`
- **Database:** PostgreSQL-ready (`psycopg[binary]`) with transparent SQLite support for rapid local LAN development and automated tests
- **Security:** Argon2id password hashing (`argon2-cffi`), HS256 JWT tokens (`PyJWT`), strict ciphertext envelope schema validation rejecting plaintext submissions

### Cryptographic Protocol Summary
| Operation | Primitive | Bound AAD / Scope | Stored on Backend |
| :--- | :--- | :--- | :--- |
| User Password | Argon2id (`time=3, mem=64MiB`) | Per-password random salt | Password hash only |
| Device Identity | X25519 keypair (user-scoped) | Private seed stays on device | 32-byte Public Key only |
| Circle Key Delivery | Ephemeral X25519 ECDH → HKDF-SHA256 → AES-256-GCM | `ephemeralPub \|\| recipientPub` | Opaque JSON envelope only |
| Live GPS Packets | AES-256-GCM (256-bit Circle Key, 96-bit random nonce) | `circleId:userId:vKeyVersion` | `nonce`, `ciphertext`, `mac` only |
| Drawn Safe Zones | AES-256-GCM (256-bit Circle Key) | `zone:circleId:vKeyVersion` | `nonce`, `ciphertext`, `mac` only |
| Encrypted Alerts | AES-256-GCM (256-bit Circle Key) | `alert:circleId:senderId:vKeyVersion` | `nonce`, `ciphertext`, `mac` only |

---

## 3. Complete Feature Inventory (What Works Right Now)

### Phase 1 — Foundation, Design System & Authentication
- **Account Registration & Login** with full form validation, loading indicators, error handling, password visibility toggle, and Argon2id + JWT authentication.
- **Persistent Session Restore:** Splash screen checks `flutter_secure_storage`, validates JWT via `GET /api/v1/users/me`, and falls back to Drift cache if offline.
- **Emergency Safety Profile:** Create/update Full Name, Phone Number, and Medical/ICE Emergency Note (`PUT /api/v1/users/me`).
- **Runtime LAN Server Switcher:** Built-in **Server** button on Login/Register and Profile screens to change the backend IP (`http://<LAN-IP>:8000`) on physical Android phones without rebuilding.
- **Main Navigation Shell:** Material 3 bottom navigation across **Home**, **Circles**, **Map**, and **Profile**, displaying the logged-in user's real name and live module summaries.

### Phase 2 — Trusted Safety Circles, QR Invites & Zero-Knowledge Key Exchange
- **Device Keypair & Fingerprint:** Automatically generates a user-scoped X25519 identity keypair and displays its SHA-256 fingerprint (`XXXX-XXXX-XXXX-XXXX`).
- **Create Trusted Safety Circle:** Generates a random 256-bit AES-256-GCM Circle Key locally, seals it to the owner's public key, and issues a rotatable invite code (`SP-XXXX-XXXX`, 72-hour TTL).
- **QR Code Display + Live Camera QR Scanner:**
  - Circle Detail renders a scannable QR code (`shieldpulse://join?code=SP-XXXX-XXXX`) alongside Copy Code and owner Rotate controls.
  - Circles screen provides both **Scan QR** (live camera viewfinder with flashlight toggle via `mobile_scanner`) and **Enter Invite Code Manually**.
- **Owner Approval & Key Sealing:** Join requests start in `pending` state (zero access to circle keys or locations). Owners review the requester's real name and X25519 key fingerprint, then tap **Approve & Send Key** (seals the 256-bit Circle Key to their public key on-device) or **Decline**.
- **Circle Management:** Active member roster with emergency contact details, key sync status, Remove Member, Leave Circle, and Delete Circle.

### Phase 3 — Real-Time GPS Location, Encrypted Map & Live WebSocket Sync
- **Real Android GNSS Integration:** Strictly opt-in (`GPS Standby` by default). Displays actionable permission/GPS-off banners (**Allow GPS**, **Enable GPS**, **App Settings**) when unavailable.
- **Zero-Knowledge Location Sharing:** Encrypts real coordinates, accuracy, speed, heading, and travel mode using AES-256-GCM before uploading (`PUT /api/v1/circles/{id}/location`). Turning Live GPS OFF calls `DELETE /api/v1/circles/{id}/location` to immediately erase ciphertext from the backend.
- **Interactive Encrypted Map (`flutter_map` + OpenStreetMap):**
  - Circle selector chips, Live E2EE GPS toggle, accuracy radius rings, recenter FAB, and tap-to-focus member list.
  - Color-coded freshness indicators: **Green (`Live`, <2m)**, **Amber (`Stale`, 2–10m)**, **Grey (`Offline`, >10m)**.
- **Real-Time WebSocket Live Synchronization (`WS /api/v1/ws`):**
  - Persistent authenticated WebSocket with `Live / Syncing / Offline` status pill and automatic exponential-backoff reconnect.
  - Instantly pushes join requests, owner approvals, key unlocks, invite rotations, live encrypted GPS pin movements, location-stop removals, safe zone changes, encrypted alerts, and SOS broadcasts across connected devices without manual refreshing.

### Phase 4 — Deterministic Rule-Based Safety Engine, Check-Ins & SOS Escalation
- **`RuleBasedSafetyDecisionEngine` (`shieldpulse.rules.v1`, No ML/AI):** Evaluates real signals in strict priority order:
  1. Manual SOS active → **Emergency (Red)**
  2. Timed check-in deadline expired → **Attention (Amber)**
  3. Network loss or low battery (`<= 15%`) during active session → **Attention (Amber)**
  4. Active Live GPS, active check-in timer, or recent safe check-in (`< 4h`) → **Safe (Green)**
  5. Otherwise → **Standby (Grey)**
- **One-Tap Check-Ins & Timed Check-In Countdowns:** Instant **I'm Safe** button on Dashboard/Safety Center plus countdown timers (`1m Test`, `15 min`, `30 min`, `60 min`). Missed deadlines automatically escalate to **Amber Attention** and alert active circles.
- **One-Tap Emergency SOS:** Starts a **5-second cancellable countdown** (`CANCEL SOS` or `Send Now`), then broadcasts a high-priority Red SOS alert (attaching the user's Medical/ICE Emergency Note and phone number) live to all active circle members. Includes one-tap **Mark Myself Safe (Resolve SOS)**.
- **Safety Center & Local Audit Log:** Segmented viewer toggling between live **Circle Feed** and persistent on-device **Drift SQLite Audit Log** (`SafetyEventLogs`).

### Phase 5 — Background Resilience, Offline Retry Queue & Security Hardening
- **Android Foreground Service:** Configured `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, and persistent `ForegroundNotificationConfig` so active live GPS streaming, drawn boundary detection, and driving detection remain active when minimized or screen-locked.
- **Drift Schema v3 Offline Retry Queue (`PendingSyncActions`):** Automatically queues failed check-ins, overdue escalations, SOS alerts, SOS resolutions, and already-encrypted zone/driving alerts in SQLite during network drops. Automatically replays FIFO upon WebSocket reconnect and displays a Dashboard banner with **Sync Now**.
- **Android Hardening:**
  - `android:allowBackup="false"` prevents Android Auto Backup from copying encrypted local key stores.
  - `android:usesCleartextTraffic="true"` exists **only** in the debug manifest; release builds enforce HTTPS.
  - `android:enableOnBackInvokedCallback="true"` enabled for Android 14+ predictive back support.
  - `minSdk >= 23`, Java 17 core library desugaring (`desugar_jdk_libs:2.1.4`), and Gradle memory tuning (`-Xmx2G`, parallel & build caching enabled).

### Phase 6 — Zero-Knowledge Drawn Safe Zones, Monitored Trips, Driving Detection & Decrypt-Then-Trigger Notifications
- **Interactive Map Boundary Drawing:**
  - **Custom Polygon Mode:** Tap 3+ perimeter points directly on the map (e.g., around a university campus or workplace) with live polygon preview and Undo support.
  - **Circle Range Mode:** Tap a center point and adjust radius (`100m – 2,000m`).
  - Configure **Alert on Exit** and **Alert on Arrival**; entire zone definition is encrypted with AES-256-GCM before syncing to the circle.
- **On-Device Deterministic Geofencing:** Ray-casting point-in-polygon and Haversine circle distance evaluation with 12-meter exit hysteresis to prevent GPS border jitter spam.
- **Origin → Destination Monitored Trips:** Pick any two Safe Zones (e.g., `NUTECH University` → `Target Institute`) to automatically trigger encrypted notifications on **Trip Started**, **Departed Origin**, and **Arrived Safely at Destination**.
- **Deterministic Driving / Travel Mode Detection (`RuleBasedMotionClassifier`):** 3-sample smoothed speed classifier (GNSS speed with Haversine Δd/Δt fallback) distinguishing **Stationary (<2.5 km/h)**, **Walking (2.5–9 km/h)**, **Cycling (9–23 km/h)**, and **Driving (>23 km/h)** — embedded inside AES-256-GCM location packets and displayed as live car/speed pills on the map.
- **Decrypt-Then-Trigger Native Android Notifications:** Incoming encrypted alert ciphertext is decrypted locally in RAM using the Circle Key and immediately fires native Android notifications (`flutter_local_notifications`) with sound & vibration.

---

## 4. Backend API Reference (`shieldpulse_backend/`)

| Method | Endpoint | Purpose |
| :--- | :--- | :--- |
| `GET` | `/health` | Service health check |
| `POST` | `/api/v1/auth/register` | Register user (Argon2id hash) & issue JWT |
| `POST` | `/api/v1/auth/login` | Authenticate & issue JWT |
| `GET` / `PUT` | `/api/v1/users/me` | Fetch / update safety profile (name, phone, emergency note) |
| `PUT` | `/api/v1/users/me/public-key` | Publish 32-byte X25519 device public key |
| `POST` / `GET` | `/api/v1/circles` | Create circle (encrypted key envelope) / list user's circles |
| `GET` / `DELETE` | `/api/v1/circles/{id}` | Circle detail & member roster / delete circle (owner) |
| `POST` | `/api/v1/circles/join` | Submit invite code (`SP-XXXX-XXXX`) to request membership |
| `POST` | `/api/v1/circles/{id}/invite/rotate` | Rotate invite code & QR payload (owner) |
| `POST` | `/api/v1/circles/{id}/members/{mid}/approve` | Approve member & deliver X25519-sealed Circle Key envelope |
| `POST` | `/api/v1/circles/{id}/members/{mid}/reject` | Decline pending join request (owner) |
| `DELETE` | `/api/v1/circles/{id}/members/{mid}` | Remove member from circle (owner) |
| `POST` | `/api/v1/circles/{id}/leave` | Leave circle / cancel pending request |
| `PUT` / `GET` / `DELETE` | `/api/v1/circles/{id}/location(s)` | Publish / fetch / erase AES-256-GCM encrypted location packets |
| `POST` / `GET` / `DELETE` | `/api/v1/circles/{id}/zones(/{zid})` | Create / list / delete AES-256-GCM encrypted Safe Zones |
| `POST` / `GET` | `/api/v1/circles/{id}/alerts` | Publish / fetch opaque AES-256-GCM encrypted alert envelopes |
| `POST` | `/api/v1/safety/check-in` | Record safe check-in or start timed check-in |
| `POST` | `/api/v1/safety/check-in/overdue` | Escalate missed check-in to Attention (Amber) |
| `POST` | `/api/v1/safety/sos` | Broadcast active Emergency SOS (Red) to active circles |
| `POST` | `/api/v1/safety/sos/resolve` | Resolve active SOS alerts & mark safe |
| `GET` | `/api/v1/safety/events` | Fetch circle safety feed (active circle members only) |
| `WS` | `/api/v1/ws?token=<JWT>` | Real-time WebSocket hub (`circle.*`, `location.*`, `zone.*`, `alert.encrypted`, `safety.*`) |

---

## 5. Verification & Test Results

| Check | Command | Result |
| :--- | :--- | :--- |
| Flutter Static Analysis | `flutter analyze` | **0 issues** (`No issues found!`) |
| Flutter Unit & Widget Tests | `flutter test` | **22 / 22 passed** (AES-256-GCM, X25519 key exchange, location AAD replay protection, QR codec, WS URI builder, polygon/circle geofencing, driving classifier, rule-based safety engine, Drift offline retry queue, Login/Dashboard/Circles/SafetyCenter widgets) |
| FastAPI Bytecode & API Tests | `python -m compileall` + `pytest` | **7 / 7 passed** (Health, Auth/Profile, Zero-Knowledge Circles, Encrypted Locations, WebSocket Live Sync, Phase 4 Safety/SOS, Phase 6 Encrypted Zones & Alerts) |
| Compiled Android APK | `shieldpulse_app/build/app/outputs/flutter-apk/app-debug.apk` | **Verified (`167 MB`)** — contains Phases 1–6 Dart code + `FlutterLocalNotificationsPlugin` + `mobile_scanner` + `geolocator` |

---

## 6. Quick Start & Two-Phone LAN Testing

### 1. Start FastAPI Backend (accessible over local Wi-Fi)
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend
.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```
*(Ensure `.env` exists from `.env.example` with a generated 32+ char `JWT_SECRET_KEY` and either PostgreSQL or SQLite `DATABASE_URL`.)*

### 2. Install Verified APK on Android Phones
```bash
~/Android/Sdk/platform-tools/adb install -r /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app/build/app/outputs/flutter-apk/app-debug.apk
```
*(To rebuild arm64-only after future edits: `~/flutter/bin/flutter build apk --debug --target-platform android-arm64 --dart-define=API_BASE_URL=http://$(hostname -I | awk '{print $1}'):8000`.)*

---

## 7. Remaining Steps for Real-World Public Production

While ShieldPulse Core is fully functional end-to-end on local Wi-Fi today, the following items are recommended before releasing publicly to families over 4G/5G:

1. **Cloud Deployment, HTTPS & Managed PostgreSQL:** Deploy `shieldpulse_backend` behind TLS (HTTPS/WSS) connected to PostgreSQL with `Alembic` migrations.
2. **Silent Encrypted Push for Killed Apps (FCM):** Add Firebase Cloud Messaging data-only silent pushes carrying AES-256-GCM ciphertext so phones that have completely swiped the app closed still wake up, decrypt locally, and show alerts.
3. **Automatic Circle Key Rotation on Member Removal:** Automatically generate and distribute `key_version + 1` to remaining members whenever a member is removed for strict post-removal forward secrecy.
4. **Release Signing & Branding:** Add custom ShieldPulse launcher icons/splash assets, configure an Android release keystore (`key.jks`), and build a signed Play Store bundle (`flutter build appbundle --release`).
5. **Stage 2 Future Enhancements:** Plug unusual-route / sudden-stop anomaly detection into `SafetyDecisionEngine` and `MotionClassifier`, and add optional SMS/call SOS fallback when cellular signal is present without mobile data.
