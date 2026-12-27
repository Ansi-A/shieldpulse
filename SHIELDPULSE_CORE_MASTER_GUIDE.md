# ShieldPulse Core — Master Engineering Guide

## 1. Product Overview

**ShieldPulse Core** is an Android-first personal safety application built with **Flutter (Dart)**, **Riverpod**, **Material Design 3**, **Drift/SQLite**, and a **FastAPI + PostgreSQL** backend.

> **Scope constraint:** No machine learning or AI models are included in ShieldPulse Core. Safety decisioning is abstracted behind `SafetyDecisionEngine` so rule-based heuristics (Phase 4) or future models can be swapped cleanly without changing UI or transport layers.

---

## 2. Non-Negotiable Engineering Rules

1. **No fake GPS data as the default mode.** Location features must rely on real device sensors/permissions and surface explicit unavailable/permission states when location cannot be obtained.
2. **No dead or placeholder buttons.** Every interactive element must perform a real action or be clearly scoped/navigable without broken no-op taps.
3. **No hardcoded credentials or API keys.** Backend secrets load strictly from environment variables (`.env` / OS env). Mobile base URLs are configurable via `--dart-define=API_BASE_URL=...` and in-app developer/LAN configuration, and tokens/keys live exclusively in `flutter_secure_storage`.
4. **Zero-knowledge privacy design.** The backend must never store user encryption keys or plaintext normal location coordinates. Client-side AES-256-GCM encryption protects sensitive location payloads before transmission.
5. **Verified quality before phase sign-off.** Run `flutter analyze`, backend compilation/tests, and verification checks before marking any phase complete.

---

## 3. Architecture Overview

### Mobile App (`shieldpulse_app`)
- **State management:** `flutter_riverpod`
- **Routing:** `go_router` with auth-aware redirects
- **Local persistence:** `drift` + `sqlite3_flutter_libs` (offline cache & profile/safety tables) + `flutter_secure_storage` (JWT & local cryptographic key material)
- **Networking:** `dio` with bearer token interceptor & configurable `API_BASE_URL` for local LAN testing
- **Crypto:** `cryptography` (AES-256-GCM utility layer, client-side only)
- **Feature-first modular layout:**
  - `lib/core/` — theme, router, API client, secure storage, Drift database, AES-256-GCM crypto utility
  - `lib/features/auth/` — Splash, Login, Register, User Profile setup
  - `lib/features/dashboard/` — Home dashboard & Material 3 bottom navigation shell
  - `lib/features/circles/` — Trusted Circles (Phase 2)
  - `lib/features/maps/` — Encrypted Location & Map View (Phase 3)
  - `lib/features/safety/` — `SafetyDecisionEngine` interface & safety domain contracts (Phase 4)

### Backend (`shieldpulse_backend`)
- **Framework:** FastAPI + Uvicorn
- **Database:** SQLAlchemy 2.0 + PostgreSQL (with `psycopg[binary]` / `psycopg2-binary`, plus SQLite test harness support)
- **Security:** Password hashing via Argon2/Bcrypt (`passlib`/`pwdlib` + `bcrypt`), JWT access tokens (`PyJWT`), Pydantic v2 validation & `pydantic-settings`
- **Layout:**
  - `app/main.py` — FastAPI app, CORS, health endpoint, router registration
  - `app/core/config.py` — Environment-driven settings (`.env`)
  - `app/core/security.py` — Password hashing & JWT creation/verification
  - `app/db/session.py` — Engine, session factory, declarative `Base`, `get_db`
  - `app/models/user.py` — `User` SQLAlchemy model (zero-knowledge: no keys, no plaintext normal coordinates)
  - `app/models/device.py` — `Device` SQLAlchemy model (device registration & push/platform metadata)
  - `app/routers/auth.py` — `/api/v1/auth/*` and `/api/v1/users/me`

---

## 4. Design System (Material 3)

- **Surfaces:** Deep Dark Navy (`#0B1220`, `#131E33`, `#1B2A47`) paired with crisp White (`#FFFFFF`) and Soft Slate (`#F4F7FB`) surfaces.
- **Primary Accent:** Shield Blue (`#2563EB`) / Sky Blue (`#3B82F6`).
- **Semantic Status Colors:**
  - **Safe:** Emerald Green (`#16A34A`)
  - **Attention:** Warm Amber (`#D97706`)
  - **Emergency:** Signal Red (`#DC2626`)
  - **Offline / Unavailable:** Neutral Grey (`#64748B`)
- **Components:** Rounded cards (`16px` radius), high-contrast typography, clean Material 3 `NavigationBar` bottom navigation shell.

---

## 5. Phase Roadmap & Checklists

### Phase 1 — Foundation, Design System & Authentication
- [x] Inspect local environment (Flutter 3.50.3 / Dart 3.14.3, Python 3.10.12, PostgreSQL 14.24)
- [x] Scaffold `shieldpulse_app` with modular feature architecture (`core`, `auth`, `dashboard`, `circles`, `maps`, `safety`)
- [x] Configure Riverpod, GoRouter, Drift/SQLite, Dio (`API_BASE_URL`), `flutter_secure_storage`, and AES-256-GCM crypto utility skeleton
- [x] Implement Material 3 Design System (Dark Navy & White surfaces, Blue accent, semantic status colors, rounded cards, bottom navigation shell)
- [x] Define abstract `SafetyDecisionEngine` interface in `lib/features/safety/`
- [x] Scaffold `shieldpulse_backend` (`main.py`, `config.py`, `security.py`, `session.py`, `user.py`, `device.py`, `auth.py`, `requirements.txt`, `.env.example`)
- [x] Implement real backend endpoints: `POST /api/v1/auth/register`, `POST /api/v1/auth/login`, `GET /api/v1/users/me`, `PUT /api/v1/users/me`
- [x] Implement Flutter Auth & Profile flow: Splash (JWT restore), Register, Login, Profile Setup, Main Dashboard shell with real user name & clean Phase 2–5 empty states
- [x] Verify FastAPI backend tests and `0.0.0.0:8000` LAN startup instructions
- [x] Run `flutter analyze` and resolve all errors and warnings (0 issues; 6/6 Flutter tests passing)

### Phase 2 — Trusted Safety Circles & Zero-Knowledge Key Management
- [x] Circle creation, invite codes, invite rotation, and member approval/rejection workflows (`POST /api/v1/circles`, `/join`, `/invite/rotate`, `/approve`, `/reject`, `/leave`, `DELETE`)
- [x] Client-side X25519 identity keypair + HKDF-SHA256 + AES-256-GCM circle key generation & encrypted key envelope exchange (`PUT /api/v1/users/me/public-key`; backend stores ciphertext only)
- [x] Circle roster, key fingerprint verification, Drift `CachedCircles` migration (schema v2), live Dashboard circle stats, and member safety status cards (0 analyzer issues, 8/8 Flutter tests, 3/3 pytest)

### Phase 3 — Real-Time GPS Location & Encrypted Map Sharing
- [x] Android location permissions (`ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `CAMERA`) & real GNSS/FusedLocationProvider integration via `geolocator` (no fake default GPS)
- [x] AES-256-GCM encrypted location packet publishing & local decryption (`PUT/GET/DELETE /api/v1/circles/{id}/location(s)` — backend stores ciphertext only, zero plaintext coordinates)
- [x] Interactive `flutter_map` view with zero hardcoded API keys, accuracy circles, live/stale/offline freshness badges, real GPS sharing toggle, Circle QR display + live camera QR scanner (`qr_flutter` + `mobile_scanner`), and real-time WebSocket live sync (`WS /api/v1/ws`) with auto-reconnect (0 analyzer issues, 12/12 Flutter tests, 5/5 pytest)

### Phase 4 — Rule-Based Safety Engine, Check-Ins & SOS Escalation
- [x] Implement concrete deterministic `RuleBasedSafetyDecisionEngine` (`shieldpulse.rules.v1`, no ML/AI — handles Manual SOS, Overdue Check-Ins, Low Battery, Connection Loss, Active GPS/Check-In, and Default Standby)
- [x] One-tap SOS trigger with 5-second cancellation countdown, emergency/medical note broadcast, live WebSocket SOS alerts across active circles, and one-tap SOS resolution (`POST /api/v1/safety/check-in`, `/check-in/overdue`, `/sos`, `/sos/resolve`, `GET /api/v1/safety/events`)
- [x] Timed safety check-in countdown (1m test / 15m / 30m / 60m) with automatic Amber overdue escalation and persistent local Drift SQLite safety audit log (`SafetyEventLogs`) (0 analyzer issues, 18/18 Flutter tests, 6/6 pytest)

### Phase 5 — Background Resilience, Offline Queue & Android Release
- [x] Android foreground service for active live GPS, Safe Zone boundary monitoring & driving detection (`FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`, `ForegroundNotificationConfig` with ongoing notification & wake lock)
- [x] Drift-backed offline event retry queue (`PendingSyncActions`, schema v3 migration, `OfflineSyncQueueService` with automatic FIFO flush on WebSocket reconnect & Dashboard pending sync banner)
- [x] Security hardening audit (`allowBackup="false"`, debug-only cleartext HTTP, zero hardcoded secrets/API keys, core library desugaring for `flutter_local_notifications`, 0 analyzer issues, 22/22 Flutter tests, 7/7 pytest; release APK build command documented for on-device QA)

### Phase 6 — Zero-Knowledge Drawn Safe Zones, Monitored Trips, Driving Detection & Encrypted Notifications
- [x] Zero-knowledge Encrypted Safe Zones & Encrypted Circle Alerts backend (`POST/GET/DELETE /api/v1/circles/{id}/zones`, `POST/GET /api/v1/circles/{id}/alerts`, WebSocket `zone.updated` & `alert.encrypted` — zero plaintext names, polygons, or notification bodies on server)
- [x] Interactive Map Boundary Drawing mode (custom polygon vertices + circle radius slider) with on-device ray-casting & Haversine geofence evaluation + exit hysteresis
- [x] Origin → Destination Monitored Trips (departure & destination arrival encrypted alerts) and deterministic `RuleBasedMotionClassifier` (Stationary / Walking / Cycling / Driving + km/h embedded in AES-256-GCM location packets, future-ready for anomaly detection)
- [x] Decrypt-Then-Trigger native Android local notifications (`flutter_local_notifications` + `POST_NOTIFICATIONS` permission — notifications fire strictly after local AES-256-GCM decryption)
