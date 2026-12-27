# The ShieldPulse Core Story — From Zero to a Hardened, Zero-Knowledge Local Safety Platform

**Project:** ShieldPulse Core (`/home/muhammadsalman/Documents/SheildPulse`)  
**Date:** December 17, 2026  
**Codebase Snapshot:** `47` Dart files (`shieldpulse_app/`) • `29` Python files (`shieldpulse_backend/`) • `32` API/WebSocket endpoints • `9` SQLAlchemy tables • `4` Drift SQLite tables  
**Automated Verification:** `21 / 21` Backend `pytest` passing • `44 / 44` Flutter unit & widget tests passing • `0` `flutter analyze` issues  
**Deployment Mode:** 100% Local-First (Laptop FastAPI + SQLite + Local Wi-Fi LAN + Real Android Phones — zero cloud hosting, zero Redis, zero Firebase)

---

## Prologue: The Problem Worth Solving

Most personal-safety and family-tracking apps ask you to make an uncomfortable trade: *“Give our cloud servers your exact GPS history, where your home is, where your university is, when your family leaves, and who you travel with — and trust us to keep you safe.”*

**ShieldPulse Core** began with a stubborn question:

> **What if a personal safety app could give families the real-time awareness of Life360 — live maps, custom campus/home boundaries, origin-to-destination trip alerts, driving detection, timed check-ins, and emergency SOS — while treating the backend server as *blind* to where anyone actually is?**

From Day Zero, five iron rules governed every line of code:
1. **Zero-Knowledge Privacy:** The server never sees private keys, symmetric circle keys, plaintext GPS coordinates, drawn safe-zone shapes/names, or encrypted zone/trip notification bodies.
2. **Never Fake GPS:** Location sharing starts **OFF** (`GPS Standby`). No hardcoded default pin, no simulated coordinates. Real Android GNSS hardware only.
3. **Zero Machine Learning in Core:** Every safety decision, geofence trigger, and driving estimate uses transparent, deterministic rules behind clean interfaces (`SafetyDecisionEngine`, `MotionClassifier`) so future Stage 2 anomaly detection can plug in cleanly without rewriting the app.
4. **Zero Hardcoded Secrets or Paid API Keys:** `.env` secrets on the server, runtime-configurable LAN server URLs on mobile, and OpenStreetMap (`flutter_map`) for zero-cost maps.
5. **No Dead Buttons, No Pretend Features:** Every button had to do real work — and when something wasn't physically tested yet, we would say so honestly.

This is the complete story of how ShieldPulse Core grew from an empty directory into a hardened, tested, local-first Android safety system.

---

## Act I — Laying the Foundation (Phase 1)

### Chapter 1: From Blank Folder to First Phone Boot

We started with nothing more than `SHIELDPULSE_CORE_MASTER_GUIDE.md` and an empty workspace. First, we engineered two clean halves that could talk directly over local Wi-Fi:

- **The Mobile Client (`shieldpulse_app/`):** Flutter + Riverpod + GoRouter + Material Design 3 (`Dark Navy #0B1220/#131E33`, `Shield Blue #2563EB`, `Emerald Green = Safe`, `Warm Amber = Attention`, `Signal Red = Emergency`, `Neutral Grey = Offline/Standby`), backed by Drift/SQLite for offline caching and `flutter_secure_storage` (Android `EncryptedSharedPreferences`) for secrets.
- **The Local Backend (`shieldpulse_backend/`):** FastAPI + SQLAlchemy 2.0 + Pydantic v2 + SQLite (`shieldpulse_dev.db`, PostgreSQL-compatible ORM), using **Argon2id** password hashing and **HS256 JWT** authentication.

We built the full authentication & identity spine:
- `POST /api/v1/auth/register`, `POST /api/v1/auth/login`, `GET /api/v1/users/me`, `PUT /api/v1/users/me`
- Splash screen session restoration (checks `flutter_secure_storage`, validates against the backend, falls back to Drift cache if offline)
- Real registration, login, and Emergency Safety Profile setup (Full Name, Phone Number, Medical/ICE Emergency Note)
- A **Runtime Server Switcher** right inside the app so you could point your physical Samsung `SM A525F` phone at `http://10.4.40.26:8000` over Wi-Fi without recompiling the APK every time your laptop's IP changed.

Then came the first big milestone: waiting through Android SDK Build-Tools 36 and Platform 35 downloads during the first Gradle build, watching the debug APK install onto your physical Android phone over `adb`, and seeing **ShieldPulse Core** boot live on real hardware with working login, profile setup, and dashboard navigation.

---

## Act II — Building the Zero-Knowledge Trust Engine (Phases 2 & 3)

### Chapter 2: Trusted Circles, QR Codes & Blind Cryptography

An app that protects families needs trusted groups — but without letting the server hold the keys. So in **Phase 2**, we designed ShieldPulse's cryptographic backbone:

1. **On-Device Identity (`X25519`):** When a user signs in, their phone generates a user-scoped X25519 keypair inside Android's encrypted storage. Only the 32-byte public key goes to `PUT /api/v1/users/me/public-key`. The private seed never leaves the phone.
2. **Creating a Circle:** The owner's phone invents a brand-new 256-bit **AES-256-GCM Circle Key**, wraps it into an encrypted envelope for themselves, and gets a rotatable invite code (`SP-XXXX-XXXX`, 72-hour expiration).
3. **Joining Without Typing Friction:** First came manual invite-code entry — and then you asked: *"Why not also keep an option of QR code scanning too instead of manually only typing code, and why do I have to refresh every time?"*
   - We built **QR Code generation** (`qr_flutter`, `shieldpulse://join?code=SP-XXXX-XXXX`) on Circle Detail and a **live camera QR scanner** (`mobile_scanner`) with flashlight toggle and graceful camera-denied fallback.
4. **Owner Approval & Key Sealing:** When someone scans the QR code, they enter a `pending` waiting room — with zero access to circle secrets. The owner inspects their name and X25519 fingerprint, taps **Approve & Send Key**, and the owner's phone encrypts the 256-bit Circle Key specifically for the new member's public key using ECDH + HKDF-SHA256 + AES-256-GCM. The server merely forwards the sealed envelope.

*(Along the way, a subtle Flutter lifecycle crash popped up — `A TextEditingController was used after being disposed` and `_dependents.isEmpty` — which we tracked down and fixed cleanly before moving forward.)*

### Chapter 3: Real GPS, Encrypted Maps & Live WebSocket Sync

Next came **Phase 3** — bringing the map alive without sacrificing privacy or requiring manual pull-to-refresh:

- **Opt-In Real Android GPS (`geolocator`):** Starts strictly in `GPS Standby`. If location permission is denied or GPS is turned off, clear actionable banners guide the user (**Allow GPS**, **Enable GPS**, **App Settings**).
- **Encrypted Location Sharing (`PUT /api/v1/circles/{id}/location`):** Every real GPS fix (latitude, longitude, accuracy, speed, heading, travel mode) is encrypted on-device with AES-256-GCM using the Circle Key and bound with Additional Authenticated Data (`circleId:userId:vKeyVersion`). Turning sharing OFF calls `DELETE /location` to immediately wipe the ciphertext from the backend.
- **Interactive OpenStreetMap (`flutter_map`):** Shows live circle members, accuracy rings, freshness badges (**Green `<2m`**, **Amber `2–10m`**, **Grey `>10m`**), and a bottom-sheet member picker.
- **Smooth Live WebSockets (`WS /api/v1/ws`):** We added an in-memory asyncio `RealtimeConnectionHub` on FastAPI and an auto-reconnecting `RealtimeSyncController` on Flutter. Suddenly, join requests, approvals, key unlocks, live pin movements, and SOS alerts flowed across devices automatically without ever touching Refresh.

---

## Act III — Making It a True Personal Safety System (Phases 4, 5 & 6)

### Chapter 4: The Deterministic Safety Brain, Check-Ins & SOS

In **Phase 4**, ShieldPulse became more than a map:
- **`RuleBasedSafetyDecisionEngine` (`shieldpulse.rules.v1`):** Pure, inspectable, non-ML priority rules:
  1. Active Manual SOS → **Emergency (Red)**
  2. Expired Timed Check-In → **Attention (Amber)**
  3. Lost network or low battery (`<= 15%`) during active monitoring → **Attention (Amber)**
  4. Active monitoring, active countdown, or recent safe check-in (`< 4h`) → **Safe (Green)**
  5. Otherwise → **Standby / Offline (Grey)**
- **Check-Ins & Countdowns:** One-tap **"I'm Safe"** check-ins plus timed check-in presets (`1m Test`, `15 min`, `30 min`, `60 min`).
- **One-Tap SOS:** A **5-second cancellable countdown** (`CANCEL SOS` or `Send Now`) to prevent pocket-dial panic, escalating into a red emergency broadcast attaching the user's Medical/ICE Emergency Note and phone number, with one-tap **Mark Myself Safe (Resolve SOS)**.
- **On-Device Audit Log:** Drift SQLite (`SafetyEventLogs`) records a persistent local timeline alongside the live Circle Feed.

### Chapter 5: Offline Resilience & Background Protection

In **Phase 5**, we prepared ShieldPulse for messy real-world networks:
- **Drift Offline Retry Queue (`PendingSyncActions`):** If Wi-Fi drops while checking in, triggering SOS, or crossing a safe zone, actions save locally into SQLite and replay automatically when the WebSocket reconnects.
- **Android Foreground Service:** Configured `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_LOCATION` with an ongoing notification so real GPS tracking keeps working when the user switches apps or locks their screen.
- **Android Hardening:** Set `android:allowBackup="false"` (so cloud backups never extract local keystore data), enabled Android 14+ predictive back (`android:enableOnBackInvokedCallback="true"`), and tuned Gradle builds.

### Chapter 6: Safe Zones, Monitored Trips, Driving Detection & Encrypted Notifications

Then you described a real family scenario:

> *"We want a mode where we can manually draw a boundary on the map — whenever my son leaves NUTECH University or that range an alert triggers, and when he reaches a destination institute another alert triggers — plus detect if he is driving, and encrypt notification data too so it decrypts and triggers locally."*

That became **Phase 6**:
- **Drawn Zero-Knowledge Safe Zones:** Draw custom **Polygons** (3+ tapped vertices around a campus/home) or **Circular Ranges** (`100m – 2,000m`) directly on the map. The zone's name, coordinates, and exit/arrival toggles are **AES-256-GCM encrypted** before upload — the backend never even knows what "NUTECH University" is or where it sits on Earth.
- **Origin → Destination Monitored Trips:** Pick any two Safe Zones (e.g., *NUTECH University → Target Institute*) to trigger encrypted alerts on **Trip Started**, **Departed Origin**, and **Arrived Safely at Destination**.
- **Rule-Based Driving / Motion Classifier (`RuleBasedMotionClassifier`):** A 3-sample smoothed speed classifier distinguishing **Stationary**, **Walking**, **Cycling**, and **Driving** — encrypted inside location packets and shown as travel pills on the map.
- **Decrypt-Then-Trigger Native Notifications:** Encrypted alerts arrive over WebSocket as unreadable ciphertext, decrypt strictly in RAM on the recipient's phone using the Circle Key, and immediately fire native Android notifications (`flutter_local_notifications`).

---

## Act IV — The Moment of Truth: Stopping to Audit Everything Critically

At the end of Phase 6, ShieldPulse looked impressive on paper. It had 29 features, 7 passing backend tests, 22 passing Flutter tests, and `0` analyzer issues.

That's when you made the smartest engineering call of the entire project:

> **Stop adding features. Do a ruthless, read-only audit of the actual code. Find every hidden crack, document a step-by-step stabilization plan, and fix each defect one by one — verifying every single fix with real tests — before ever touching the UI redesign or cloud deployment.**

What that audit uncovered was eye-opening. Beneath the working demo surface lay **14 real, concrete engineering vulnerabilities and failure modes** (`SP-001` through `SP-014`). Fixing them transformed ShieldPulse from a "working prototype" into a **dependable safety platform**.

---

## Act V — The Great Engineering Stabilization (`SP-001` to `SP-013`)

Every single fix below was designed, implemented, tested, and logged step-by-step in [SHIELDPULSE_STABILIZATION_PLAN.md](file:///home/muhammadsalman/Documents/SheildPulse/docs/SHIELDPULSE_STABILIZATION_PLAN.md).

### 1. Stopping GPS From Silently Erasing Emergencies (`SP-001`)
- **The Hidden Bug:** Whenever a phone uploaded a live GPS fix (`PUT /location`), the backend blindly executed `membership.safety_status = "safe"`. That meant if someone triggered a Red **Emergency SOS** while sharing live GPS, their next GPS ping 10 seconds later silently turned them back to Green **Safe**! And turning off GPS blindly forced them to `offline`.
- **The Fix:** We built a deterministic safety-state machine ([safety_state.py](file:///home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend/app/core/safety_state.py)). GPS updates and stops now **never** touch `safety_status` — location sharing is exposed cleanly as its own field (`is_sharing_location` + `location_updated_at`). An active SOS can only be cleared by an explicit `sos_resolved`, and the Flutter map now rejects stale out-of-order location packets (`mergeMemberLocationPacket`).

### 2. Telling the Truth About SOS Delivery (`SP-002`)
- **The Hidden Bug:** If a user pressed SOS with no Wi-Fi, the app queued it locally — and then cheerfully displayed *"Your active Trusted Safety Circles have been notified live."* Worse, retrying offline SOS could create duplicate emergencies, and after 8 failed retries the queue silently deleted the SOS!
- **The Fix:** We built an honest **5-state SOS delivery pipeline**:
  1. `queued_locally` — Amber warning banner: **"SOS Queued Locally — Not Sent Yet"** (never dropped by retry limits!)
  2. `accepted_by_server` — Stored cleanly on FastAPI with `client_event_id` deduplication (zero duplicates on retry)
  3. `delivered_to_recipient` — Peer phone automatically calls `POST /api/v1/safety/sos/{id}/deliver` when the SOS reaches them
  4. `acknowledged_by_recipient` — Peer taps **Acknowledge** (`POST /api/v1/safety/sos/{id}/acknowledge`), tracked per recipient in the new `sos_recipient_receipts` table
  5. `resolved` — Explicitly marked safe

### 3. Hardening the Zero-Knowledge Cryptography & Atomic Key Rotation (`SP-004` & `SP-003`)
- **The Hidden Bugs:**
  - Key envelopes (`v1`) lacked sender authentication and omitted `circleId`/`keyVersion` from AAD — meaning a compromised server could theoretically substitute a forged key envelope or transplant an envelope between circles.
  - Removing a member deleted their row from `circle_members`, **but never rotated the AES-256-GCM Circle Key**, and left their old location row behind!
  - Decryption errors were quietly swallowed.
- **The Fixes:**
  - **Envelope `v2` (`SP-004`):** `CircleKeyExchangeService` now mixes **both** ephemeral ECDH *and* static-static sender ECDH into HKDF-SHA256 (`shieldpulse-circle-key-v2`), binding `(ephemeralPub, recipientPub, senderPub, circleId, keyVersion)` into AES-256-GCM AAD. Both Flutter and FastAPI enforce exact 12-byte nonces, 16-byte MACs, matching `key_version` (`HTTP 409` on mismatch), and visible decryption error banners.
  - **Atomic Key Rotation (`SP-003`):** Removing a member now immediately wipes their `EncryptedCircleLocation`, broadcasts `location.stopped`, generates a brand-new 256-bit key (`key_version + 1`), seals `v2` envelopes for every remaining active member, and commits atomically via `POST /api/v1/circles/{id}/rotate-key`. Removed members cannot decrypt a single byte of future circle traffic. *(And we stayed honest: key rotation cannot undo coordinates a removed member already saw before removal.)*

### 4. Locking Down WebSocket Authentication (`SP-005`)
- **The Hidden Bug:** Flutter connected to `ws://<ip>:8000/api/v1/ws?token=<JWT>` — splashing every user's live bearer token directly into terminal/Uvicorn logs — and the async WS route ran blocking SQLAlchemy queries on the event loop.
- **The Fix:** `buildRealtimeWsUri` now produces clean token-free URLs. Mobile authenticates via the `Authorization: Bearer <JWT>` HTTP upgrade header (and web clients via a 5-second first-message `{"type":"auth","token":"..."}` handshake). Any `?token=` query string is rejected immediately with close code `4401`, and DB auth runs off the event loop via `anyio.to_thread.run_sync`.

### 5. Turning On SQLite's Missing Guardrails (`SP-006`)
- **The Hidden Bug:** Every SQLAlchemy model had `ondelete="CASCADE"`, but SQLite disables foreign-key checks by default unless every connection executes `PRAGMA foreign_keys=ON`. Every cascade in local SQLite was silently doing nothing!
- **The Fix:** Attached a SQLAlchemy `connect` hook in [session.py](file:///home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend/app/db/session.py) enforcing `PRAGMA foreign_keys=ON` (plus WAL mode and a 5s busy timeout) on every SQLite connection — verified with dedicated cascade & `IntegrityError` tests in [test_db_integrity.py](file:///home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend/tests/test_db_integrity.py), while keeping all existing rows in `shieldpulse_dev.db` intact via non-destructive startup upgrades.

### 6. Preventing Account-Switch Data Leakage (`SP-007`)
- **The Hidden Bug:** Signing out of Account A and logging into Account B left Account A's GPS stream, timers, zones, active trip, Drift `SafetyEventLogs`, and profile text fields alive in memory!
- **The Fix:** `EncryptedMapController` now reacts directly to `authControllerProvider` user changes — tearing down GPS streams/timers and wiping map/trip/zone state immediately. `AuthRepository.clearSession()` clears `SafetyEventLogs`, `AuthController.logout()` resets pending sync counts, `ProfileSetupScreen` resyncs fields across users, and signing out during an active or unsent offline SOS now shows an explicit safety confirmation dialog.

### 7. Bulletproofing Offline Sync & Restart Persistence (`SP-008` & `SP-009`)
- **The Hidden Bugs:** Delayed offline check-ins could overwrite newer emergencies; retries had no backoff and could duplicate events; timed check-ins and monitored trips lived only in Dart RAM (killing the app erased them!); and if a user's phone died before a timed check-in expired, nobody was ever alerted.
- **The Fixes:**
  - Added `client_event_id` idempotency + `client_created_at` conflict guards across check-in, overdue, SOS, resolve, and encrypted alert endpoints, plus exponential retry backoff (`2s → 60s`) and startup pending-count hydration.
  - Persisted active timed check-in deadlines and active `MonitoredTrip` JSON to user-scoped secure storage so reopening the app restores them cleanly.
  - Added a lightweight **30-second local FastAPI overdue check-in watchdog** (`process_overdue_check_ins` in `app/main.py` lifespan — zero Redis/Celery) that automatically escalates missed check-ins to `attention` and notifies active circles even if the phone loses power.

### 8. Perfecting Bidirectional Two-User Location Sync & Geofencing (`SP-010`)
You specifically asked us to verify whether **both users can actually see each other's live locations**. That deep check proved bidirectional E2EE sync works end-to-end — and caught **four subtle real-world blockers** we fixed on the spot:
1. **Approval/Rotation Race:** `realtime_sync_service.dart` now finishes unsealing the new Circle Key *before* calling `refreshMemberLocations()`.
2. **Stale Key Version in Live GPS Stream:** `EncryptedMapController` now looks up the circle's current `keyVersion` dynamically on every fix instead of freezing the old version when GPS started.
3. **Reconnect Sync Gap:** Listening peers now always pull fresh member locations and zones whenever the WebSocket reconnects.
4. **Indoor GPS Timeout:** `DeviceGpsService.getCurrentFix()` now gracefully cascades `high (12s)` → `medium (8s)` → recent OS `getLastKnownPosition()` (`< 5 min`) without ever inventing fake coordinates, and disables continuous wake lock (`enableWakeLock: false`) to protect battery.

On top of that, we upgraded geofencing and driving detection:
- Added `GeofenceTransitionTracker`: gates fixes by accuracy (`<= 65m`), requires **2 consecutive fixes** to confirm polygon or circle boundary crossings, and enforces a **60-second cooldown** against GPS jitter spam.
- Fixed Android `speed == 0.0` blocking Haversine speed fallback, added a **90-second stationary-decay timer** so parked cars never stay stuck on `"Driving"`, updated copy to honest `"may be Driving (GPS estimate)"`, and fixed `liveSafetyDecisionProvider`'s offline network flag.

### 9. Android Background Resilience, Notifications & Regression Shield (`SP-011`, `SP-012`, `SP-013`)
- **Android Lifecycle & LAN Config (`SP-011`):**
  - Added local-only [network_security_config.xml](file:///home/muhammadsalman/Documents/SheildPulse/shieldpulse_app/android/app/src/main/res/xml/network_security_config.xml) so dynamic laptop Wi-Fi DHCP IPs work cleanly in local builds (with clear security comments to require TLS before any future public release).
  - Added a **WebSocket pong-liveness watchdog** + `WidgetsBindingObserver` `onAppResumed()` 5-second liveness probe so half-open TCP sockets after Android Doze heal automatically when the phone unlocks.
  - Added camera pause/resume lifecycle hooks to `QrInviteScannerScreen` so backgrounding never freezes the scanner.
- **Notifications (`SP-012`):**
  - Replaced the restart-resetting `_nextNotificationId = 1000` counter with deterministic **FNV-1a hashed IDs** (`stableNotificationId`) + a 200-key deduplication cache.
  - Wired live tap responses and cold-start notification launches straight to GoRouter (`/safety` for SOS, `/maps` for zone/trip/driving alerts).
  - Exposed denied `POST_NOTIFICATIONS` permission cleanly via `notificationPermissionProvider` and added a clear warning banner with an **Enable** button on `DashboardScreen`.
- **Final Backend Correctness & Expanded Automated Tests (`SP-013`):**
  - Fixed a subtle SQL pagination bug in `list_safety_events` where `.limit(limit)` ran *before* filtering out hidden circle scopes in Python.
  - Added `IntegrityError` → `409 Conflict` handling on concurrent registrations and a live `SELECT 1` DB readiness probe on `GET /health`.
  - Built full RBAC, pending/outsider `403` isolation, expired invite `410`, invalid JWT `401`, and `RuleBasedSafetyDecisionEngine` priority-order test suites — bringing our automated safety net from **7 → 21 backend tests** and **22 → 44 Flutter tests** with **`0` analyzer issues** and **`0` Drift warnings**.

---

## Act VI — What ShieldPulse Core Does Today (At a Glance)

| Capability | How It Works Today | Zero-Knowledge? |
|---|---|---|
| **Auth & Safety Profile** | Argon2id + JWT + persistent restore + ICE medical notes + runtime LAN IP switcher | Passwords hashed; ICE notes shared with circles during SOS |
| **Trusted Circles & QR Invites** | X25519 device keys + QR code display & live camera scanner + owner approval + `v2` authenticated key envelopes + atomic key rotation on removal | **Yes** — server never sees private keys or Circle Keys |
| **Bidirectional Live Map** | Opt-in real Android GNSS + AES-256-GCM encrypted location packets + OpenStreetMap + live WebSocket pin updates + accuracy rings & freshness badges | **Yes** — server stores only opaque ciphertext |
| **Drawn Safe Zones & Trips** | Draw custom polygons or circles on map + 2-fix debounced geofencing + Origin → Destination Monitored Trips persisted across restarts | **Yes** — zone names, polygons & radii encrypted before upload |
| **Driving Estimation** | Deterministic 3-sample smoothed speed classifier (with `speed == 0.0` Haversine fallback & 90s stationary decay) | **Yes** — embedded inside encrypted location & alert payloads |
| **Encrypted Notifications** | Ciphertext arrives over WS → decrypted strictly in device RAM → native Android notification with dedup & tap-to-navigate | **Yes** — notification title & body encrypted end-to-end |
| **Check-Ins & Emergency SOS** | One-tap check-ins, persisted timed check-ins + 30s local server watchdog, 5s cancellable SOS, honest 5-state delivery & peer **Acknowledge** | Plaintext SOS note & status intentionally visible to circles for emergency response |
| **Offline Resilience** | Drift SQLite retry queue with idempotency, exponential backoff, conflict ordering, never drops SOS, auto-flushes on WS reconnect | **Yes** — encrypted payloads stay encrypted in queue |

---

## Epilogue — Honest Boundaries & What Comes Next

Every engineering story needs an honest ending — knowing exactly what is proven and what is still ahead:

### Verified Automatically (Proven Today)
- `21 / 21` FastAPI backend tests passing (`pytest -v`)
- `44 / 44` Flutter unit & widget tests passing (`flutter test`)
- `0` static analysis issues (`flutter analyze`)
- Full cryptographic round-trips (`v2` envelopes, tampering rejection, key rotation, bidirectional 2-user E2EE location sync), SQLite FK cascades, RBAC enforcement, offline queue idempotency, and server watchdog logic all verified in code.

### Awaiting Physical Two-Device Hardware Proof (`SP-014`)
No automated test can substitute for walking around with **two real Android phones on your local Wi-Fi**:
- Real indoor/outdoor GNSS lock speed and pin accuracy
- Camera QR code scanning between Phone A and Phone B
- Android 13–15 notification sound/vibration & cold-start tap navigation
- Screen-off Foreground Service survival and Samsung OneUI / OEM Doze battery behavior
- Walking across a real drawn boundary (e.g., leaving a campus or home zone)

### The Next Two Chapters of the Journey
1. **Chapter Next (`SP-014`):** Restart your local FastAPI backend, build the fresh stabilized debug APK, install it on two physical Android phones, and run the 10-scenario local Wi-Fi test checklist in [SHIELDPULSE_STABILIZATION_REPORT.md](file:///home/muhammadsalman/Documents/SheildPulse/docs/SHIELDPULSE_STABILIZATION_REPORT.md).
2. **Chapter After That (Product & Visual Redesign):** Once the two-phone real-world test passes, we shift from *making ShieldPulse dependable* to *making ShieldPulse unmistakable* — elevating the visual design system, Life360-grade map polish, accessibility, device health & privacy control center, and eventually (only when you are ready) TLS & production deployment.

---

*ShieldPulse Core started as a promise: personal safety without mass surveillance. Every phase built the vision; the stabilization phase made that promise structurally real.*
