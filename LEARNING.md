# ShieldPulse — Complete Engineering Retrospective & Learning Dossier (Zero → Now)

> **How to use this document:**
> This file captures **everything** we built, broke, audited, fixed, and shipped in **ShieldPulse** from day zero to its current state. You can paste this into ChatGPT (or any AI tutor) with prompts like *"Quiz me on Section 3"*, *"Explain the cryptography in Section 4 like I'm in a Google SWE interview"*, or *"Grill me like an FYP external examiner on every bug in Section 7"*.

---

## 1. What ShieldPulse Is (The Big Picture)

**ShieldPulse** is a **Zero-Knowledge, End-to-End Encrypted (E2EE) Personal Safety & Emergency Response Platform** built across three layers:

1. **Mobile Client (`shieldpulse_app`):** Flutter (Dart + Riverpod + GoRouter + FlutterMap) with a deep **Native Android (Kotlin)** layer for hardware sensors, screen-off volume-button triggers, SIM-level SMS, and encrypted audio capture.
2. **Backend (`shieldpulse_backend`):** FastAPI (Python) REST + WebSocket realtime sync server that acts as a **zero-knowledge relay** — it stores and routes *ciphertext* for locations, safe zones, and emergency audio without ever holding decryption keys.
3. **On-Device AI Engine (Pure Dart, Zero Cloud ML):** 3 SHA-256-verified **LightGBM** gradient-boosted decision tree models running 100% locally in `< 1 ms` with zero TFLite/ONNX binary bloat and zero external API costs.

---

## 2. Chronological Engineering Journey (Zero → Now)

### Phase 1 — Core App, Auth, Circles & Zero-Knowledge Crypto
- Built user authentication (JWT), Trusted Circles (invite + QR code onboarding + Guardian/Protected roles), and Activity feed (Check-ins, Journeys, Safe Zone alerts, Pulse Moments, Emergency SOS).
- Designed **Circle-scoped End-to-End Encryption**: each circle shares a symmetric 256-bit key exchanged via **X25519 ECDH** during QR/approval handshake. All GPS payloads, Safe Zone geometries, and SOS audio clips are encrypted with **AES-256-GCM** on-device before leaving the phone.

### Phase 2 — Covert Hardware SOS & Screen-Off Reliability
- Built a stealth pocket trigger: **Volume Down ×3 → Volume Up ×1** within 2.1 seconds (`CovertComboDetector.kt`).
- Wired an Android **Accessibility Service** (`QuietpaneHardwareTriggerService.kt`) so the hardware combo works **even when the app is closed or the phone screen is completely off**.
- Added **Blackout / Fake-Off & Calculator Disguise** modes (`stealth_mode_controller.dart`) + strong vibration confirmation so the user knows the SOS fired without looking at the screen.
- Enforced SOS safety guardrails: **16-second minimum cooldown** between manual/hardware SOS dispatches and a **maximum of 5 SOS bursts per incident**, plus optional **15-second encrypted Black-Box Ambient Audio** (`NativeBlackBoxAudioHelper.kt`) that records asynchronously after the instant SOS alert and attaches to the active incident (or remains standalone if resolved early).

### Phase 3 — Offline GSM Resilience (Zero-Internet Safety)
- Built **Offline GSM SMS Fallback** (`OfflineSmsHelper.kt`): when Wi-Fi and mobile data are dead, the phone automatically sends an emergency SMS with GPS coordinates directly via the user's own Dual-SIM carrier (up to 5 contacts, selectable SIM 1 / SIM 2 / Auto, zero paid SMS APIs).
- Built **Encrypted Two-Way Offline SMS Location Ping** (`SmsLocationPingReceiver.kt`): a trusted Guardian can tap **SMS Ping** on a specific circle member; the app sends an HMAC-authenticated SMS using the shared Circle Key; the recipient's app verifies the cryptographic tag, wakes GPS, and replies via SMS with their coordinates + battery — completely without internet!

### Phase 4 — UI/UX Overhaul, Permissions Hub & Dedicated Zones Screen
- Upgraded the bottom navigation to 5 clean destinations: **Home · Zones · Circle · Activity · Settings**.
- Built a **Permissions Readiness Card** in Settings (`x/7 active`) that dynamically checks Accessibility, Location, Notifications, Microphone, SIM SMS, Camera, and Fall & Crash AI — and routes each row straight to its **exact Android system setting** (`ACTION_ACCESSIBILITY_SETTINGS`, `ACTION_LOCATION_SOURCE_SETTINGS`, `ACTION_APP_NOTIFICATION_SETTINGS`, `ACTION_APPLICATION_DETAILS_SETTINGS`).
- Added **Refresh GPS** for both circle members and your own card, distinct pin colors for "You" vs circle members, and fixed UI contrast issues (such as invisible selected-chip checkmarks).

### Phase 5 — Performance Tuning, Stress Testing & Remote Access
- Tuned backend & mobile sync for low-latency realtime updates (WebSocket push + optimized polling + DB pooling/indexing).
- Stress-tested the live backend with **`k6`** and exposed the local server over HTTPS using **Cloudflare Tunnel (`cloudflared`)** for remote multi-device testing.
- Conducted a full **Business Logic & Security Audit** (fixing 6 real logic flaws + 4 deep edge-case bugs).

### Phase 6 — On-Device Machine Learning (3 LightGBM Models) + AI Sensor Lab
- Built a pure-Dart **LightGBM Tree Walker** (`lgbm_tree_model.dart`) with **Platt probability calibration**, **SHA-256 integrity pinning**, and **10-vector Colab↔Dart numerical parity tests (`< 1e-6`)**.
- Integrated:
  1. **Model 1 (`gps_quality_v1.json`):** Rejects GPS teleports, indoor drift, and mocked locations.
  2. **Model 2 (`geofence_filter_v1.json`):** Eliminates false Safe Zone enter/exit flapping with a mandatory deterministic safety override on deep sustained exits.
  3. **Model 3 (`impact_detector_v1.json`):** 50 Hz Accelerometer + Gyroscope **Fall & Crash Detector** (14 orientation-invariant physics features, 90 trees, `threshold = 0.636`, zero cooldown between candidates, 15-second vibrating *"Are you okay?"* human-in-the-loop countdown modal).
- Built the **AI Sensor Lab** inside Settings (`ai_sensor_lab_screen.dart`): live 50 Hz G-force oscilloscope (`CustomPainter`), glowing green **`CRASH / FALL DETECTED`** in-graph alert, live metrics (`Live G`, `Peak G`, `Gyro`, `Tilt`), AI inference latency, 6-clue physics breakdown, Safe Test Mode (suppresses real SOS while testing), and session accuracy history.

---

## 3. Deep Dive: Cryptography & Zero-Knowledge Architecture

### What "Zero-Knowledge" Actually Means Here
- **What the server CANNOT see:** Exact latitude/longitude, Safe Zone polygons/names, and 15-second SOS audio recordings. All are encrypted client-side with **AES-256-GCM** (authenticated encryption: confidentiality + tamper detection).
- **How both sides get the key when only one scans the QR:**
  1. Each user generates an **X25519** keypair on-device (private key stays in Android Keystore / `FlutterSecureStorage`).
  2. When Member B scans Member A's Circle QR (or requests to join), B's public key is sent to the server.
  3. When Guardian A approves B, A computes the shared secret via `X25519(A_priv, B_pub)`, wraps the Circle's AES-256 symmetric key for B, and uploads only the wrapped key envelope.
  4. B unwraps the Circle key locally using `X25519(B_priv, A_pub)`. The server never sees the plaintext Circle key!
- **Honest Security Limitation (Metadata vs Payload):**
  - Just like WhatsApp or Signal, **E2EE hides payload content, NOT network metadata** (IP addresses, timestamps, who is in which circle, and when an HTTP/WebSocket request occurred).
  - *Interview gold:* Always distinguish **Content Confidentiality** (solved by E2EE) from **Metadata Anonymity** (which requires onion routing like Tor or Sealed Sender).

### Offline SMS Ping Security
- **Threat we caught:** *"Wait — could ANY stranger with ShieldPulse add my phone number and ping my location over SMS?"*
- **Defense:** Every SMS Ping includes a short **HMAC** computed using the shared Circle Key. `SmsLocationPingReceiver.kt` verifies the HMAC against synced circle keys on the device before ever replying — unknown senders are silently dropped.

---

## 4. Deep Dive: Native Android Systems Engineering

Why couldn't we do everything in pure Flutter? Because OS-level hardware hooks require native Kotlin:

1. **MethodChannel & EventChannel Bridge (`MainActivity.kt` ↔ `device_hardware_service.dart`):**
   - `MethodChannel('quietpane/hardware')`: Imperative commands from Dart → Kotlin (start/stop sensors, trigger vibration, send SMS, open exact system settings, record audio).
   - `EventChannel('quietpane/hardware_events')`: Continuous push stream from Kotlin → Dart (covert volume combos, incoming SMS location replies, 50 Hz impact candidates, 25 Hz live oscilloscope telemetry).
   - **Important pattern:** Wrap the single Android `EventSink` inside a Dart `StreamController.broadcast()` so multiple Riverpod listeners never cancel each other!
2. **Screen-Off Hardware Trigger (`QuietpaneHardwareTriggerService.kt`):**
   - Android `AccessibilityService` intercepts `onKeyEvent` (hardware volume keys) even when the app is closed or screen is locked, and dispatches SOS + vibration directly in native code if Flutter isn't awake.
3. **Android 13+ Restricted Settings Trap (Real-World Discovery):**
   - When sideloading an APK (outside Play Store), Android grays out Accessibility & SMS permissions with *"Restricted setting — For your security, this setting is currently unavailable."*
   - **Fix:** Guide the user to **App Info → ⋮ (top-right) → Allow restricted settings**, and provide direct deep-links via `ACTION_APPLICATION_DETAILS_SETTINGS`.
4. **Native Vibrator APIs (`VibratorManager` on Android 12+ vs `Vibrator` on older):**
   - Flutter's `HapticFeedback.heavyImpact()` is only a subtle UI tap. Real emergency alerts require `VibrationEffect.createOneShot(durationMs, VibrationEffect.DEFAULT_AMPLITUDE)` via Android's native vibration motor.
5. **50 Hz IMU Feature Extraction (`ImpactSensorMonitor.kt`):**
   - Registers `TYPE_ACCELEROMETER` + `TYPE_GYROSCOPE` at `SENSOR_DELAY_GAME` (~50 Hz) ONLY when opted in (zero battery drain when off).
   - Maintains a 2.5s rolling `ArrayDeque` buffer. On any shock `>= 2.8g`, waits 1.0s to measure **post-impact stillness**, computes 14 orientation-invariant features, and immediately resumes listening (**0s cooldown** so a speed bump never blinds the detector to a real crash 2 seconds later).

---

## 5. Deep Dive: On-Device Machine Learning

### Why Pure-Dart LightGBM Instead of TensorFlow Lite?
- **Size:** All 3 models combined are ~2.2 MB of JSON vs 15–30 MB of TFLite native `.so` binaries.
- **Speed:** Walking 90 shallow trees (`max_depth=5`) in Dart takes **~0.3 ms** on a budget phone CPU.
- **Auditability & Determinism:** Every split threshold is human-readable, SHA-256 pinned, and verified against 10 Python Colab golden vectors to `< 1e-6` floating-point error!
- **Platt Calibration:** Raw LightGBM log-odds are passed through `sigmoid(platt_a * raw + platt_b)` so output scores are true calibrated probabilities (`0%–100%`).

### The 14 Physics Features of Model 3 (`impact_detector_v1.json`)
Because phones can be in any orientation (pocket, hand, dashboard), every feature is **SO(3) 3D-rotation invariant**:
- `peak_acc_g`, `min_acc_g`, `mean_acc_g`, `std_acc_g`
- `max_jerk_g_per_s` (rate of change of acceleration — distinguishes sharp collisions from gentle motion)
- `impact_energy_g2` (integral of `(a - 1g)² dt`)
- `freefall_duration_ms` (contiguous time `< 0.45g` before peak)
- `post_impact_std_g` & `post_impact_mean_g` (measures stillness 0.3s–1.1s after impact — the killer feature that separates a **true fall** from **dropping your phone and picking it right back up**)
- `peak_gyro_rad_s`, `mean_gyro_rad_s` (rotational tumble; trained with 15% no-gyro dropout so budget phones without a gyroscope still work!)
- `orientation_change_deg` (angle between pre-impact and post-impact gravity vectors via `arccos(dot(v_pre, v_post))`)
- `spike_count_above_2_5g` (separates single-impact falls from rhythmic running/jumping/shaking)
- `gps_speed_drop_kmh` (distinguishes car/motorcycle crashes)

### Model 1 (`gps_quality_v1.json`) & Model 2 (`geofence_filter_v1.json`) — Why Indoor GPS Drifted 200m
- **The real-world problem we hit:** Two phones sitting in the *same room* showed one friend **200 meters away**!
- **Why GPS fails indoors:** GPS satellites require line-of-sight. Indoors, signals bounce off concrete walls (**multipath reflection**), or Android falls back to coarse Wi-Fi/cell-tower triangulation with `accuracy_m = 60m–250m` and sudden "teleport" spikes.
- **Model 1 (`gps_quality_v1.json` — 10 features, `threshold = 0.24`):**
  - Features: `accuracy_m`, `reported_speed_mps`, `speed_accuracy_mps`, `dt_prev_s`, `implied_speed_mps`, `speed_discrepancy_mps`, `implied_accel_mps2`, `heading_delta_deg`, `acc_rolling_mean_3`, `dist_over_acc_ratio`.
  - **Key trick:** Compares `implied_speed_mps` (distance jumped ÷ time elapsed) against the GPS chip's own Doppler `reported_speed_mps`. A 250m jump in 10 seconds while `reported_speed_mps = 0.1 m/s` screams *"indoor teleport glitch"* → rejected without poisoning the next clean fix!
  - **Hard security rule:** Mocked Android locations (`isMocked == true`, e.g., Fake GPS spoofing apps) are **always** rejected (`probability = 0.0`) regardless of accuracy.
- **Model 2 (`geofence_filter_v1.json` — 10 features):**
  - Features: `signed_dist_to_edge_m`, `signed_dist_over_acc`, `accuracy_m`, `gps_quality_prob`, `consecutive_opposite_count`, `time_on_opposite_s`, `radial_velocity_mps`, `speed_mps`, `zone_is_polygon`, `zone_area_log10_m2`.
  - **Why it matters:** Without hysteresis/ML filtering, a user sitting near the edge of a Safe Zone (e.g., Campus or Home) triggers 15 annoying *"Left Home / Entered Home"* notifications in 10 minutes due to GPS jitter.
  - **Mandatory Deterministic Safety Override:** Even if Model 1 or Model 2 gives a low score, if the user is **deep outside the zone for sustained fixes** (`signed_dist_to_edge_m < -max(150m, 3 * accuracy)` for `>= 3` consecutive fixes), a **hard deterministic safety override** forces the exit alert to fire. *Lesson: In safety-critical ML, always wrap probabilistic models in deterministic safety invariants!*

### The Famous "Moon-Gravity Bug" (Best ML Lesson of the Entire Project!)
- **What happened:** During our first synthetic dataset upgrade in Colab, the model got `99.9%` AUC in Python — looked "perfect" on paper!
- **How we caught it:** When we audited the golden vectors before shipping, we noticed `post_impact_mean_g = 0.25g–0.59g` on positive falls, while negative desk slams were `1.00g`!
- **Root cause:** The synthetic script had overwritten `az[80:] = np.random.uniform(-0.8, -0.2)` while leaving `ax=0, ay=0` — so the resting gravity magnitude was `0.3g` (the Moon!) instead of `1.0g` (Earth!). The LightGBM model cheated by learning *"if gravity < 0.7g, it's a fall"* — which would have **completely failed on Earth!**
- **Fix:** Rewrote the simulator to generate unit-norm 3D gravity vectors (`||g|| = 1.0g` at any tilt angle), applied pocket damping only to *linear* acceleration (never gravity), and added hard Earth-gravity assertions (`0.85g <= post_impact_mean_g <= 1.15g`).
- **Golden ML Lesson:** *Never trust high ROC-AUC on synthetic data without inspecting feature distributions, split gain dominance, and physical sanity of golden vectors!*

---

## 6. Deep Dive: 15s Black-Box Audio & Covert Stealth State Machine

### Instant SOS + Asynchronous 15-Second Encrypted Audio
- **Core design rule:** **Never delay an SOS alert waiting for audio to finish recording.**
  1. **T = 0s:** SOS triggers immediately (online API + WebSocket broadcast, or offline GSM SMS fallback if internet is dead). Phone vibrates to confirm dispatch.
  2. **T = 0s → 15s:** If the user opted in to *"15s encrypted SOS audio"*, `NativeBlackBoxAudioHelper.kt` records 15 seconds of ambient `.m4a` audio in the background, encrypts it locally with the Circle's **AES-256-GCM** key, and uploads the ciphertext attached to that `sos_event_id`.
  3. **Edge case handled:** If the user taps *"I'm Safe"* and resolves the SOS *before* the 15 seconds finish, the audio still uploads cleanly as a standalone encrypted evidence clip instead of crashing or failing a foreign-key constraint.
  4. **Spam & Battery Guardrails:** Minimum **16-second gap** between SOS dispatches (so audio recording + upload can complete without colliding) and a **maximum of 5 SOS bursts** per active incident.

### Covert Stealth & Disguise UX
- **Fake-Off Blackout** vs **Calculator Disguise:** Lets a user in danger trigger SOS without an attacker seeing a bright red emergency screen.
- **`FLAG_EXCLUDE_FROM_RECENTS`:** Optionally hides ShieldPulse from Android's recent-apps switcher while stealth is active.
- **State-machine fix:** Earlier, pressing the volume combo on the Android Home screen opened the app visibly and then flashed black twice. Separating **foreground stealth** (overlay inside Flutter) from **screen-off / app-closed covert SOS** (100% native in `QuietpaneHardwareTriggerService.kt` + vibration confirmation, without launching the UI) eliminated the flicker completely.

---

## 7. Deep Dive: Backend Performance, Realtime Sync & `k6` Stress Testing

### Architecture & Realtime Data Flow (`shieldpulse_backend`)
- **FastAPI (ASGI / `uvicorn`):** Async Python web framework handling JWT auth, Circle management, encrypted location blobs, Safe Zones, Activity feed, SOS incidents, and **WebSocket** live channels per circle.
- **How Real-Time Sync Works Without Draining Battery:**
  - When the app is open, a WebSocket pushes new encrypted locations & SOS events immediately (`< 100ms` latency).
  - Manual **Refresh GPS** triggers an on-demand location ping for a single circle member (or yourself) instead of forcing everyone to poll every second.
  - Individual raw GPS pings are intentionally excluded from the Activity history feed so the database and UI stay clean and fast.

### What `k6` Stress Testing Taught Us
- **Why stress-test early?** An app that feels "instant" with 2 phones on Wi-Fi can collapse under 50–200 concurrent users due to:
  1. **Database write-lock contention** (SQLite allows only 1 writer at a time — great for local dev/FYP, bottleneck under heavy concurrent writes).
  2. **Missing DB indexes** on `circle_id`, `user_id`, and `created_at` (full table scans slow down linearly as rows grow).
  3. **Synchronous blocking inside `async def` routes** (blocking the single Python `asyncio` event loop freezes all other concurrent requests).
  4. **Unbounded connection pools / rate limits** under burst traffic.
- **How to scale ShieldPulse from 100 → 100,000+ concurrent users (System Design Gold):**
  1. **Database:** Migrate from SQLite → **PostgreSQL** (e.g., Neon / RDS) with **PgBouncer** connection pooling + composite indexes `(circle_id, created_at DESC)`.
  2. **Multi-worker WebSockets:** Run multiple `uvicorn`/`gunicorn` workers behind Nginx/Cloudflare + **Redis Pub/Sub** so a WebSocket message arriving on Worker 1 reaches a family member connected to Worker 4.
  3. **Object Storage:** Move encrypted 15s audio blobs from DB/local disk → **S3 / Cloudflare R2 / Neon Object Storage** via presigned URLs.
  4. **Edge Caching & Rate Limiting:** Put Cloudflare WAF + Redis sliding-window rate limiter in front of auth/SOS endpoints.

### Cloudflare Tunnel (`cloudflared`) — Remote Testing Without Paid Servers
- Quick tunnels (`cloudflared tunnel --url http://localhost:8000`) create an instant HTTPS URL (`https://<random>.trycloudflare.com`) routed straight to your laptop's port `8000` over QUIC/HTTP2 — zero router port-forwarding, works on mobile 4G/5G anywhere in the world!
- **Gotcha we hit (`Error 1033`):** Happens if the quick tunnel process stopped, rotated its URL, or `uvicorn` wasn't listening on `localhost:8000`. Always verify `GET /docs` or `/health` locally first, then pass the active tunnel URL via `--dart-define=API_BASE_URL=...` when building the APK.

---

## 8. Deep Dive: Flutter Build Engineering, Play Store Reality & Unit Economics

### Flutter Build Speed & APK Size Optimization
- **Why `--split-per-abi` matters:** A universal Flutter APK bundles `armeabi-v7a`, `arm64-v8a`, and `x86_64` native libraries together (~3× larger). Using `--split-per-abi` outputs a lean `app-arm64-v8a-release.apk` for modern Android phones and installs much faster via `adb install -r`.
- **Tree-shaking icons:** Flutter automatically strips unused glyphs from `MaterialIcons` (~98.7% reduction, from `1.6 MB` → `21 KB`).
- **Why `assembleRelease` takes longer on cold runs:** Gradle spins up the JVM daemon, compiles Kotlin + Dart AOT (Ahead-Of-Time machine code), and runs R8 code shrinking/obfuscation. Subsequent warm builds are much faster.
- **Automated Verification Discipline:** Every change is verified across 3 layers: `flutter analyze` (static types/lints), `flutter test` (unit + widget + 10/10 ML golden-vector parity), and `./gradlew :app:compileDebugKotlin` (native Android compilation).

### Play Store Policy, Sideloading & Hosting Business Model
- **Play Store Scrutiny on Sensitive Permissions:**
  - `SEND_SMS` / `RECEIVE_SMS` and `AccessibilityService` are **high-risk permissions** on Google Play. Apps using them must submit a formal **Permissions Declaration Form + video walkthrough** proving they are core physical-safety features (not spyware/OTP stealers), and Google reviews updates that touch sensitive permissions.
  - Sideloaded APKs on Android 13+ face **Restricted Settings** (must manually enable in App Info → ⋮ → Allow restricted settings), and Google is tightening developer identity verification for sideloaded apps on certified Android devices.
- **Why ShieldPulse's Unit Economics Are Unusually Lean (Near-\$0 Per User):**
  - **Zero Cloud ML cost:** All 3 AI models run on the user's phone CPU.
  - **Zero SMS Gateway cost:** Offline SOS & Location Ping use the user's own SIM card (instead of paying \$0.05–\$0.15/SMS to Twilio).
  - **Zero Heavy Media Processing:** Server only relays tiny encrypted JSON/ciphertext payloads.
  - **Realistic Monetization:** Free tier for core family safety (1 circle, live E2EE GPS, SOS) + Paid **ShieldPulse Pro** (\$2–\$5/month family plan for unlimited circles, 30-day encrypted audio vault, custom Safe Zones, and priority cloud relay) or **B2B** licensing (university campuses, delivery fleets, lone-worker safety).

---

## 9. Major Bugs & Flaws We Caught and Fixed (Study These!)

| # | Bug / Flaw | Root Cause | Fix & Engineering Lesson |
|---|---|---|---|
| 1 | **Blackout screen flashed and reopened app** on volume combo when app was closed | Native trigger launched `MainActivity` visibly before stealth overlay settled | Handle screen-off SOS natively in `QuietpaneHardwareTriggerService` without forcing app UI open |
| 2 | **Moon-gravity synthetic ML leakage** (`post_impact_mean_g = 0.3g`) | Overwrote `az` without preserving `sqrt(ax²+ay²+az²)=1.0g` | Unit-norm tilted gravity vectors + hard physics assertions in training pipeline |
| 3 | **JSON schema mismatch on Model 3** (`type 'Null' is not a subtype of Map`) | Models 1 & 2 nested trees under `lgbm_model.tree_info`; Model 3 used top-level `trees` | Made `LgbmTreeModel.fromJsonString` accept both layouts cleanly |
| 4 | **15-second sensor cooldown blind spot** | `COOLDOWN_NS = 15s` in `ImpactSensorMonitor.kt` muted sensor after *rejected* bumps | Removed sensor cooldown completely; rely on `_isImpactModalOpen` guard in UI instead |
| 5 | **Subtle haptic tap unfelt in pocket/bed** | Used `HapticFeedback.heavyImpact()` only | Added native Android `Vibrator`/`VibratorManager` (`450ms` + `320ms` pulses) |
| 6 | **Cloudflare Tunnel Error 1033** | Local FastAPI server wasn't running/bound or quick tunnel restarted with new URL | Verified local `uvicorn` on port `8000` before starting `cloudflared` and rebuilt APK with active tunnel URL |
| 7 | **Invisible checkmark on selected Activity filter chip** | Dark chip background + dark checkmark icon color | Fixed foreground/checkmark contrast in theme/chip styling |
| 8 | **Android 13+ Restricted Settings blocked sideloaded APK permissions** | Sideloaded APKs lock Accessibility & SMS by default | Added explicit UX guidance + deep-link to exact Android App Info / Permission settings |
| 9 | **Live telemetry flooding / battery drain risk** | 50 Hz EventChannel streaming continuously would waste CPU/battery | Throttled UI oscilloscope to ~25 Hz with peak/min preservation and auto-stopped telemetry on screen `dispose()` |
| 10 | **Indoor friend location drifting 200m away** | Concrete multipath GPS noise & coarse cell fallback | Added Model 1 (`gps_quality_v1`) glitch rejection + smoothing + manual single-person `Refresh GPS` |
| 11 | **Stranger could theoretically SMS-ping any ShieldPulse user** | Unauthenticated SMS command keyword would leak GPS to anyone knowing a phone number | Required Circle-Key **HMAC verification** in `SmsLocationPingReceiver.kt` + per-member UI binding |

---

## 10. Concept-to-Code Glossary (Where Every CS Concept Lives)

| Computer Science / Engineering Concept | Exact File in ShieldPulse |
|---|---|
| **X25519 ECDH + AES-256-GCM E2EE** | `shieldpulse_app/lib/core/crypto/circle_key_exchange.dart` |
| **HMAC Authentication over Unreliable Channel (SMS)** | `shieldpulse_app/android/.../SmsLocationPingReceiver.kt` |
| **Pure-Dart Gradient Boosted Decision Trees (LightGBM)** | `shieldpulse_app/lib/features/maps/domain/ml/lgbm_tree_model.dart` |
| **SHA-256 Artifact Integrity Pinning** | `shieldpulse_app/lib/features/maps/domain/ml/on_device_ml_bundle.dart` |
| **Platt Probability Calibration & Golden-Vector Testing** | `shieldpulse_app/test/on_device_ml_pipeline_test.dart` |
| **50 Hz Rolling-Window DSP & SO(3) Invariant Features** | `shieldpulse_app/android/.../ImpactSensorMonitor.kt` |
| **Platform Channels (MethodChannel + Broadcast EventChannel)** | `MainActivity.kt` ↔ `lib/core/hardware/device_hardware_service.dart` |
| **OS-Level Input Hook (`AccessibilityService`)** | `shieldpulse_app/android/.../QuietpaneHardwareTriggerService.kt` |
| **60fps Custom Graphics (`CustomPainter` Oscilloscope)** | `shieldpulse_app/lib/features/you/presentation/screens/ai_sensor_lab_screen.dart` |
| **Deterministic Safety Override over Probabilistic ML** | `shieldpulse_app/test/on_device_ml_pipeline_test.dart` (`GeofenceMlFilter`) |

---

## 11. GPT Deep-Learning Study Prompts (Copy-Paste These!)

Paste this entire file into ChatGPT and run these sessions one by one:

1. **System Design Interview Mode (Google / Meta Level):**
   > *"Read LEARNING.md. Act as a Senior Staff Engineer at Google interviewing me about ShieldPulse. Ask me 10 hard follow-up questions one at a time about E2EE key exchange, metadata privacy, Android background restrictions, and scaling FastAPI + WebSockets from 100 to 100,000 concurrent users. Grade my answers brutally."*
2. **Cryptography Mastery Mode:**
   > *"Walk me step-by-step through the math and security guarantees of X25519 + AES-256-GCM + HMAC as used in ShieldPulse. What happens if an attacker intercepts a ciphertext, replays an old GPS packet, or replays an old SMS Ping?"*
3. **ML Engineering Mastery Mode:**
   > *"Explain LightGBM gradient boosting, Platt calibration, feature split gain, GPS multipath filtering (Model 1), geofence hysteresis + safety overrides (Model 2), and why the Moon-Gravity Bug (Model 3) is a textbook example of synthetic data leakage. Then quiz me on how to collect real-world labeled IMU data to fine-tune Model 3."*
4. **Android Internals Mastery Mode:**
   > *"Explain how Flutter's MethodChannel/EventChannel, Android's AccessibilityService, SensorManager, BroadcastReceiver (SMS), VibratorManager, and Android 13+ Restricted Settings work under the hood in ShieldPulse, including how to survive OEM battery killers on Xiaomi/Samsung."*
5. **FYP External Examiner Defense Mode:**
   > *"Act as a strict university FYP external examiner. Challenge every design choice in ShieldPulse (why SQLite vs Postgres, why pure-Dart ML instead of TFLite, why SIM SMS instead of Twilio, why human-in-the-loop countdown, how Play Store policies affect it) and help me craft crisp 30-second answers."*
6. **Backend & Performance Deep Dive:**
   > *"Explain every bottleneck k6 stress testing exposes on a FastAPI + SQLite + WebSocket server (event loop blocking, write locks, missing indexes, connection pooling) and walk me through designing the Postgres + PgBouncer + Redis Pub/Sub production architecture."*
