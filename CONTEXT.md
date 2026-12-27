# ShieldPulse — Project Context & Agent Handoff (`CONTEXT.md`)

> **For any new AI session / coding assistant:** Read this file first before making edits. It contains the exact architecture, directory layout, non-negotiable invariants, verified ML artifact hashes, and exact build/test commands for ShieldPulse.

---

## 1. Project Overview
- **Name:** ShieldPulse (Zero-Knowledge E2EE Personal Safety & Emergency Response Platform)
- **Workspace Root:** `/home/muhammadsalman/Documents/SheildPulse`
- **Git Status:** No `.git` repo initialized yet (strongly recommended to run `git init` and commit working milestones).
- **Stack:**
  - **Mobile (`shieldpulse_app/`):** Flutter (Dart, Riverpod, GoRouter, FlutterMap) + Native Android Kotlin (`com.shieldpulse.shieldpulse_app`)
  - **Backend (`shieldpulse_backend/`):** Python FastAPI + WebSocket realtime sync + SQLAlchemy
  - **On-Device ML (`shieldpulse_app/assets/models/`):** 3 pure-Dart LightGBM JSON models (zero TFLite/cloud ML)

---

## 2. Directory Map (Key Files)

### Mobile App (`shieldpulse_app/`)
- **Navigation & Shell:**
  - `lib/features/dashboard/presentation/widgets/main_navigation_shell.dart` — 5-tab shell (`Home`, `Zones`, `Circle`, `Activity`, `Settings`) + global `impact_candidate` listener (suppressed when `isImpactSensorLabOpenProvider` is true)
  - `lib/features/dashboard/presentation/screens/dashboard_screen.dart` — Home map, SOS / I'm Safe controls, member cards (`Refresh GPS` on both self & members, `SMS Ping` per member)
- **Settings & Diagnostics:**
  - `lib/features/you/presentation/screens/you_screen.dart` — Settings screen (Fall & Crash AI toggle, AI Sensor Lab entry, Stealth Covert SOS, 15s SOS Audio, Offline GSM SMS, Offline SMS Ping, Server URL)
  - `lib/features/you/presentation/widgets/permissions_readiness_card.dart` — `x/7 active` permissions card linking to exact Android system settings
  - `lib/features/you/presentation/screens/ai_sensor_lab_screen.dart` — Live 50 Hz IMU oscilloscope (`CustomPainter`), glowing green `CRASH / FALL DETECTED` in-graph overlay, live metrics, Safe Test Mode, accuracy history
- **On-Device ML (`lib/features/maps/domain/ml/` & `lib/features/safety/domain/`):**
  - `lgbm_tree_model.dart` — Pure-Dart LightGBM tree walker + Platt calibration + SHA-256 verifier (supports both `lgbm_model.tree_info` and top-level `trees`)
  - `on_device_ml_bundle.dart` — Loads & verifies all 3 bundled models against pinned SHA-256 hashes
  - `impact_detector_pipeline.dart` — Model 3 evaluation + deterministic fallback
  - `lib/features/safety/presentation/widgets/impact_check_modal.dart` — 15s vibrating *"Are you okay?"* cancellable countdown modal
- **Native Hardware Bridge:**
  - `lib/core/hardware/device_hardware_service.dart` — Dart wrapper for `MethodChannel('quietpane/hardware')` & broadcast `EventChannel('quietpane/hardware_events')`
  - `android/app/src/main/kotlin/com/shieldpulse/shieldpulse_app/`:
    - `MainActivity.kt` — Channel handlers, native `Vibrator`/`VibratorManager` pulses, `syncImpactSensorMonitor()`
    - `ImpactSensorMonitor.kt` — 50 Hz Accel+Gyro rolling 2.5s window, 14 orientation-invariant features, `>= 2.8g` gate, 0s cooldown, ~25 Hz live oscilloscope telemetry
    - `QuietpaneHardwareTriggerService.kt` — AccessibilityService for screen-off Vol Down ×3 → Vol Up ×1 covert SOS
    - `CovertComboDetector.kt` — 2.1s button-sequence state machine
    - `NativeBlackBoxAudioHelper.kt` — 15s E2EE ambient audio capture
    - `OfflineSmsHelper.kt` — Dual-SIM offline emergency SMS dispatch
    - `SmsLocationPingReceiver.kt` — HMAC-verified two-way offline SMS GPS retrieval

### Backend (`shieldpulse_backend/`)
- `app/main.py` — FastAPI entrypoint
- `app/routers/`, `app/models/`, `app/schemas/`, `app/core/`, `app/db/`

---

## 3. Non-Negotiable Architecture Invariants
1. **Zero-Knowledge E2EE:** Never send plaintext GPS coordinates, Safe Zone shapes, or SOS audio to the backend. Circle keys (X25519 + AES-256-GCM) stay on-device.
2. **100% On-Device ML:** Never call external/cloud ML APIs. All models run locally in pure Dart, SHA-256 pinned, with deterministic fallback if loading fails.
3. **Human-in-the-Loop Fall/Crash SOS:** Model 3 NEVER silently dispatches SOS — it always opens the 15-second vibrating cancellable *"Are you okay?"* modal (and is suppressed in Safe Test Mode inside `AiSensorLabScreen`).
4. **Zero Background Sensor Drain When Opted Out:** `ImpactSensorMonitor` is OFF by default (`impactDetectionEnabled = false`) and unregisters Android sensors whenever both background detection and Sensor Lab telemetry are off.
5. **No Sensor Cooldown on Impact Gate:** Do NOT re-add a multi-second cooldown inside `ImpactSensorMonitor.kt` (a rejected speed bump must never blind the detector to a real crash seconds later). Duplicate modals are prevented in Dart via `_isImpactModalOpen`.
6. **Zero Paid Third-Party SMS APIs:** Offline SOS & Location Ping use the device's own SIM (`SmsManager`).

---

## 4. Pinned On-Device ML Artifacts (`shieldpulse_app/assets/models/`)

| Model | File | Features | Threshold | Pinned SHA-256 |
|---|---|---|---|---|
| **Model 1 (GPS Quality)** | `gps_quality_v1.json` | 10 | `0.24` | `30b75f87469a78bb7ff63bf8008d86247002568f050e97b9875129139c57ccce` |
| **Model 2 (Geofence Filter)** | `geofence_filter_v1.json` | 10 | model-defined | `ace341a64a22865aa14ec741b3a6ecd85aafeecee807a56f054ff56537b20285` |
| **Model 3 (Fall/Crash AI)** | `impact_detector_v1.json` | 14 | `0.636` | `620d25c7e7d59ad12cecbaf8a6d312deadb824ab11d6c6c75a71595def6b0885` |

> Whenever replacing any model JSON, you MUST update its SHA-256 in `on_device_ml_bundle.dart` and verify `test/on_device_ml_pipeline_test.dart` passes all Colab golden vectors to `< 1e-6`.

---

## 5. Exact Environment & Build Commands

### Flutter SDK & ADB Paths
- Flutter: `/home/muhammadsalman/flutter/bin/flutter`
- ADB: `/home/muhammadsalman/Android/Sdk/platform-tools/adb`
- Cloudflared: `~/.local/bin/cloudflared`

### Verify Code (Analyzer + Tests + Kotlin)
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
~/flutter/bin/flutter analyze
~/flutter/bin/flutter test test/on_device_ml_pipeline_test.dart test/impact_check_modal_test.dart test/auth_and_dashboard_widget_test.dart test/shieldpulse_overhaul_test.dart
cd android && ./gradlew :app:compileDebugKotlin
```

### Fast Release APK Build & USB Install (`arm64` only)
**Local Wi-Fi backend:**
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
~/flutter/bin/flutter build apk --release --split-per-abi --dart-define=API_BASE_URL=http://$(hostname -I | awk '{print $1}'):8000
~/Android/Sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```
**Cloudflare Tunnel backend (swap active `trycloudflare.com` URL):**
```bash
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_app
~/flutter/bin/flutter build apk --release --split-per-abi --dart-define=API_BASE_URL=https://<your-tunnel>.trycloudflare.com
~/Android/Sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

### Run Backend + Quick Cloudflare Tunnel
```bash
# Terminal 1 — FastAPI backend
cd /home/muhammadsalman/Documents/SheildPulse/shieldpulse_backend
source .venv/bin/activate
uvicorn app.main:app --host 0.0.0.0 --port 8000

# Terminal 2 — Public HTTPS tunnel
~/.local/bin/cloudflared tunnel --url http://localhost:8000
```

---

## 6. Current Status & Next Priorities
- **Current State:** Production-ready beta / FYP-demo-proof. `flutter analyze` = 0 issues, all ML/modal/widget tests passing, Kotlin builds cleanly, AI Sensor Lab live inside Settings.
- **Recommended Next Steps (when ready):**
  1. Initialize Git (`git init && git add . && git commit -m "Baseline: ShieldPulse with 3 ML models + AI Sensor Lab"`).
  2. Move `ImpactSensorMonitor` into an Android Foreground Service if 24/7 app-killed background crash detection is needed.
  3. Deploy `shieldpulse_backend` to permanent cloud hosting (e.g., Railway/Render + Neon Postgres) for 24/7 soak testing across 5+ Android OEMs.
  4. Optional fun features discussed: Fake Incoming Call escape screen, Loud Deterrent Siren + SOS Strobe Flashlight, Walk Me Home live breadcrumb trail.
