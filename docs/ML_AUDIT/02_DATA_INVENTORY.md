# 02 — Complete Data Inventory & Privacy Legitimacy Map

This inventory maps **every actual data element** verified in the ShieldPulse Core codebase (`shieldpulse_app/` and `shieldpulse_backend/`), strictly separating what exists today from what is encrypted, ephemeral, or off-limits for ML.

---

## 1. Master Data Inventory Matrix

| Data Asset | Origin | Where Processed | Where Stored | Encrypted? | Offline Available? | Current Retention | Contains PII? | Legitimate for On-Device ML? | Additional Consent Needed? |
|---|---|---|---|---|---|---|---|---|---|
| **User Profile** (`id`, `email`, `full_name`, `phone_number`, `emergency_note`) | User input (`Register` / `ProfileSetup`) | Flutter + FastAPI | Backend `users` + Drift `cached_user_profiles` | TLS/LAN in transit; plaintext in SQLite | Yes (Drift cache) | Until account deletion / logout | **Yes (Direct PII + sensitive medical/ICE text)** | **NO** — Never train ML models on identity/medical/ICE text | N/A (prohibited) |
| **Auth Credentials** (`password`, `password_hash`, JWT `access_token`) | User input / FastAPI JWT | FastAPI (`Argon2id`) + Flutter | Backend `users.password_hash`; Android `EncryptedSharedPreferences` | Hashed (Argon2id) / OS-encrypted | Token cached offline | Session / account lifetime | **Yes (Security secret)** | **NO — Strictly prohibited** | N/A (prohibited) |
| **Cryptographic Keys** (X25519 private seed, circle AES-256-GCM keys, device master key) | On-device `cryptography` CSPRNG | Flutter only | Android `EncryptedSharedPreferences` only | OS keystore / EncryptedSharedPreferences | Yes | Until logout/key deletion | **Secret key material** | **NO — Strictly prohibited** | N/A (prohibited) |
| **Live Real GNSS Fix** (`lat`, `lng`, `accuracyMeters`, `capturedAt`, `speedMps`, `headingDeg`) | Android GNSS / FusedLocation (`DeviceGpsService`) | Flutter (`EncryptedMapController`, `GeofenceTransitionTracker`, `RuleBasedMotionClassifier`) | **Ephemeral in RAM** on device; **only latest encrypted row** in backend `encrypted_circle_locations` | **E2EE AES-256-GCM** with AAD before leaving device | Only current fix while sharing is active | Overwritten every 8–10s; cleared on stop sharing | **Yes (High-sensitivity location PII)** | **Yes — Strictly ON-DEVICE ONLY** (derived non-identifying kinematics or opt-in local personal model; never upload plaintext) | **Yes** — Explicit opt-in for any local historical retention beyond active session |
| **In-Memory Speed Window** (`_recentSpeedsMps`, max 5 floats) | Derived on-device from GNSS | Flutter (`EncryptedMapController`) | RAM only | Local RAM | While active | Cleared on stop/restart | Low (ephemeral scalar speeds) | **Yes (On-device only)** | Covered by active sharing; opt-in if persisted |
| **Safe Zone Definitions** (`name`, `shape`, `clat/clng/rad` or `polygonPoints`, `notifyOnEnter`, `notifyOnExit`) | User drawing on `EncryptedMapScreen` | Flutter (encrypted before POST; decrypted after GET) | Backend `encrypted_circle_zones` (ciphertext); Flutter RAM | **E2EE AES-256-GCM** | Only cached in RAM while session active (not persisted in Drift) | Until user deletes zone | **Yes (Reveals Home, University, Work)** | **Yes — Strictly ON-DEVICE ONLY** (distance-to-boundary / radius geometry for local geofence filtering) | **Yes** for adaptive boundary learning |
| **Monitored Trip Snapshot** (`originZoneId/Name`, `destinationZoneId/Name`, `startedAt`, `hasDepartedOrigin`, `hasArrivedDestination`, `departedAt`, `arrivedAt`) | User trip setup + local geofence engine | Flutter (`EncryptedMapController`) | `SecureStorageService` (`sp_active_trip_<userId>`) while active only | OS-encrypted (`EncryptedSharedPreferences`) | Yes (while active) | Deleted on cancel/reset; **completed trips are NOT archived** | **Yes (Routine origin/destination & schedule)** | **Yes — Strictly ON-DEVICE ONLY** (if user opts into local trip history for ETA) | **Yes** — Separate opt-in for local trip history persistence |
| **Encrypted Circle Alerts & Pulse Moments** (`eventType`, `title`, `body`, `zoneName`, `travelMode`, `speedKmh`, `createdAt`) | Triggered locally or composed in `PulseMomentSheet` | Flutter (encrypt before POST; decrypt before Android notification) | Backend `encrypted_circle_alerts` (ciphertext); Flutter RAM (last 30); Drift `safety_event_logs` (plaintext local audit text) | **E2EE in transit & on backend**; plaintext summary in local Drift `safety_event_logs` | Yes (Drift audit log) | Indefinite in backend & Drift until cleared | **Yes (Personal messages, places, movement times)** | **Limited — On-device metadata only** (event type, timestamp, duplicate cadence; never mine free-text Pulse Moment prose) | **Yes** for adaptive notification filtering |
| **Safety Events (SOS & Check-Ins)** (`event_type`, `safety_status`, `message`, `check_in_due_at`, `is_resolved`, `client_event_id`, `created_at`) | `SafetyController` / FastAPI overdue watchdog | Flutter + FastAPI | Backend `safety_events` + Drift `safety_event_logs` | Plaintext in SQLite (by design for server watchdog & SOS receipts) | Local log in Drift | Indefinite until deleted | **Yes (Emergency notes & timestamps)** | **Metadata only** (e.g., preferred check-in duration presets `15/30/60m`, overdue rates); **NEVER feed into automated SOS triggers** | **Yes** for personalized reminder defaults |
| **SOS Recipient Receipts** (`delivered_at`, `acknowledged_at`, `acknowledgement_note`) | FastAPI + peer ACK calls | FastAPI + Flutter | Backend `sos_recipient_receipts` | Plaintext in SQLite | Cached in RAM during session | Indefinite | Moderate (social response times & free text) | **Delivery latency metadata only** (network reliability diagnostics; never rank/judge people) | Transparent notice in Privacy Dashboard |
| **Offline Sync Queue** (`action_type`, `http_method`, `endpoint_path`, `payload_json`, `retry_count`, `created_at`) | `OfflineSyncQueueService` on network failure | Flutter only | Drift `pending_sync_actions` | Encrypted payloads stay ciphertext; SOS JSON plaintext | Yes (core offline mechanism) | Deleted immediately on successful replay (or after 8 retries for non-SOS) | Contains queued payloads | **Yes — Queue metadata only** (retry count, failure timing, success latency if logged to a tiny local metrics table) | Low risk (operational telemetry); disclose in Privacy Guide |
| **WebSocket Connection State** (`connected` / `connecting` / `disconnected`, reconnect attempts, ping/pong timeouts) | `RealtimeSyncController` | Flutter + FastAPI (`RealtimeHub`) | RAM only (not persisted) | Transport metadata | Observable offline | Ephemeral | Low (session timing metadata) | **Yes — On-device** (connectivity stability & retry scheduling) | Low risk; disclose locally |
| **Device Metadata** (`device_identifier`, `platform`, `device_name`, `app_version`, `last_seen_at`) | Auth / device registration | FastAPI | Backend `devices` | Plaintext | No | Account lifetime | Moderate (device ID) | Hardware tier detection (choose lightweight vs standard on-device model) | No new personal data |
| **UI Preferences** (`theme_mode`, `reduced_motion`, `privacy_onboarding_seen`) | `YouScreen` | Flutter only | `SecureStorageService` | OS-encrypted | Yes | Until changed | No | Can guide accessibility adaptation; explicit user control always wins | No |
| **Notification Deduplication & Permission Status** (`_recentDedupKeys`, `granted`/`denied`) | `LocalNotificationService` | Flutter only | RAM only | Local RAM | Yes | Cleared on app kill (max 200 keys) | No | **Yes — On-device** (with explicit opt-in feedback for alert usefulness) | **Yes** if interaction history is persisted |

---

## 2. Six-Category Architectural Separation

### Category 1 — Data Available to Flutter (On-Device)
- **Live plaintext access (only on authorized devices):** Real-time GNSS fixes (`lat`, `lng`, `accuracy`, `timestamp`, `speed`, `heading`), decrypted circle member locations, decrypted Safe Zone polygons/circles, active `MonitoredTrip`, decrypted alerts & Pulse Moments, Drift `SafetyEventLogs`, Drift `PendingSyncActions`, WebSocket status, notification permission status, UI preferences.
- **Implication:** **100% of spatial, geofence, motion, ETA, notification, and personalization intelligence MUST execute on Android**, because only Android holds plaintext decrypted payloads.

### Category 2 — Data Available to FastAPI (Laptop Backend)
- **Plaintext only:** `users`, `devices`, `circles`, `circle_members` (`role`, `status`, `safety_status`), `safety_events` (`event_type`, `check_in_due_at`, `is_resolved`, `created_at`), `sos_recipient_receipts` (`delivered_at`, `acknowledged_at`), plus transport metadata (HTTP/WS request timestamps, ciphertext sizes, active socket counts).
- **Zero-knowledge blindness:** FastAPI **never** sees coordinates, speeds, headings, safe zone names/shapes, driving alerts, trip milestones, or Pulse Moment content.
- **Implication:** FastAPI should **only** be considered for non-sensitive operational diagnostics (e.g., server-side delivery latency analytics or offline model artifact distribution), **never** for location/ETA/geofence ML.

### Category 3 — Data Persisted in SQLite (Drift vs Backend)
- **Android Drift (`shieldpulse_core.sqlite`):** Only 4 tables (`cached_user_profiles`, `cached_circles`, `safety_event_logs`, `pending_sync_actions`). **Zero time-series telemetry tables exist today.**
- **Backend SQLite (`shieldpulse_dev.db`):** 8 tables; `encrypted_circle_locations` keeps only the **single latest row** per user/circle.

### Category 4 — Data Available Only While a Feature Is Active (Ephemeral)
- Live GNSS stream (`DeviceGpsService.positionStream()`) — exists **only** while user explicitly enables Live Sharing or starts a Monitored Trip.
- `_recentSpeedsMps` (5-float ring buffer) and `_geofenceTracker` state — lost on stop-sharing or process death.
- WebSocket reconnect intervals, pong timeouts, and notification dedup keys — RAM only.
- **Key Privacy Feature:** ShieldPulse's opt-in ephemeral design is a **strength**, not a flaw. Any future ML feature collection must remain strictly opt-in, bounded in retention (e.g., rolling 30–60 day ring buffer), and local-only.

### Category 5 — Data Inaccessible Because of Encryption (Zero-Knowledge Boundary)
- On the backend, `encrypted_circle_locations`, `encrypted_circle_zones`, `encrypted_circle_alerts`, and `circle_members.encrypted_key_envelope` are cryptographically opaque AES-256-GCM / X25519 ciphertexts.
- **Non-Negotiable Rule:** ShieldPulse will **never** escrow keys, add server-side decryption, or upload plaintext GPS/zone/message features to FastAPI or cloud services to feed an ML pipeline.

### Category 6 — Data That Must NEVER Be Used for Model Training
1. Passwords, Argon2id hashes, JWT tokens, X25519 private keys, AES-256-GCM circle keys.
2. Free-text `emergency_note` (medical conditions, allergies, blood group), `phone_number`, `email`, `full_name`.
3. Free-text Pulse Moment message content or SOS `acknowledgement_note` prose (privacy boundary — treat human messages as sacred, never mine them for sentiment/profiling).
4. Peer circle members' decrypted locations for building behavioral profiles of *other people* without their explicit consent. (Local models should learn from the **device owner's own** signals, not covertly profile family members.)
5. Raw social graph structure (who belongs to which circle) for commercial targeting or risk scoring.
