# 04 — Privacy-First Local ML Architecture

**Core Principle:** *Intelligence executes where plaintext data legitimately lives — on the user's Android device — and degrades safely to deterministic rules whenever offline, uncalibrated, disabled, or uncertain.*

---

## 1. Execution Placement Reality Check (Android vs Laptop FastAPI vs Hybrid)

A critical architectural reality of ShieldPulse's current local setup:
> **When a user leaves home Wi-Fi (commuting, walking, driving, crossing Safe Zones, losing signal), their Android phone is DISCONNECTED from the laptop-hosted FastAPI backend.**

Therefore, placing real-time location, geofencing, travel-mode, ETA, or battery-scheduling inference on the laptop FastAPI server would fail in **two fatal ways**:
1. **Zero-Knowledge Violation:** FastAPI does not possess circle AES-256-GCM keys and cannot read GPS fixes, Safe Zones, trips, or alerts.
2. **Offline Blindness:** Whenever the phone leaves the local LAN (which is *when personal safety intelligence matters most*), laptop-hosted inference is completely unreachable.

### Strict Placement Matrix

| Capability | Runs on **Android** | Runs on **Laptop FastAPI** | Runs Offline (Disconnected from Laptop)? | Why |
|---|:---:|:---:|:---:|---|
| GPS Quality & Outlier Scoring (`ML-A1`, `ML-A2`) | **YES** | No | **Yes (100%)** | Raw GNSS fixes exist only on Android; needed immediately before encryption & geofencing. |
| Uncertainty-Aware Geofence Filter (`ML-D1`, `ML-D2`) | **YES** | No | **Yes (100%)** | Decrypted Safe Zones exist only on Android; prevents false alerts before encrypted alert upload. |
| Calibrated Travel Mode Classifier (`ML-B3`) | **YES** | No | **Yes (100%)** | Needs real-time GNSS kinematics on-device; must work away from LAN. |
| Personalized ETA & Delay Explainer (`ML-B1`, `ML-B2`) | **YES** | No | **Yes (100%)** | Origin/destination zones and personal trip history are E2EE / device-private. |
| Adaptive GPS & Battery Scheduling (`ML-A4`, `ML-G1`) | **YES** | No | **Yes (100%)** | Directly controls Android `Geolocator` `AndroidSettings` and battery state. |
| Notification Fatigue & Pulse Moment Ranking (`ML-F1`, `ML-C2`) | **YES** | No | **Yes (100%)** | Alerts are decrypted on Android right before `LocalNotificationService`. |
| Sharing-Anomaly Privacy Advisor (`ML-H1`) | **YES** | No | **Yes (100%)** | Observes local sharing duration without server exposure. |
| Non-SOS Sync Failure Diagnostics (`ML-E1`, `ML-E2`) | **YES (primary)** | Optional (aggregate health logs only) | **Yes (100%)** | Device observes its own Drift queue, reconnect loops, and Wi-Fi state. |
| Signed Pretrained Model Artifact Distribution | Downloads & verifies SHA-256 | **YES (Optional static file host)** | Cached locally once bundled/downloaded | Laptop can serve updated read-only public-trained model bundles over LAN with zero personal data upload. |
| Server-Side Operational Diagnostics (SOS ACK latency trends, SQLite contention) | No | **YES (Non-ML / light stats)** | N/A (server-side) | Uses only existing non-E2EE server timestamps (`sos_recipient_receipts`). |
| **Emergency SOS Pipeline** | **Deterministic only (NO ML)** | **Deterministic only (NO ML)** | **Yes (Queued in Drift)** | **Hard safety boundary: ML never touches SOS creation, trigger, or delivery truth.** |

---

## 2. End-to-End Privacy-First ML Lifecycle Architecture

```mermaid
flowchart TD
    subgraph OfflineLab["Offline Training & Research Lab (Google Colab / Local Laptop Python)"]
        PubData["Public Datasets ONLY\n(GeoLife, SHL, ExtraSensory, OSM)\n+ Documented Synthetic Stress Tests"]
        Train["Reproducible Training Pipeline\n(scikit-learn / LightGBM / Conformal Calibration)\nUser-Separated & Time-Separated CV"]
        Export["Artifact Exporter\nCompact JSON Decision Trees (<100 KB)\nor Quantized TFLite / ONNX (<1 MB)\n+ SHA-256 Checksum + Model Card"]
        PubData --> Train --> Export
    end

    subgraph AndroidApp["Android Device (shieldpulse_app) — 100% Local Execution"]
        Bundle["Bundled Verified Model Assets\n(assets/models/v1/*.json + checksum)"]
        LocalDB["Opt-In Local Personalization Store\n(Encrypted/Scoped Drift Tables,\nRolling 30–60d Retention, 1-Tap Wipe)"]
        Runtime["On-Device Inference Engine\n(Pure Dart Tree/Linear Evaluator\n+ Online Bayesian/Conformal Calibrator)"]
        Fallback["Deterministic Fallback Layer\n(Existing RuleBasedMotionClassifier,\nGeofenceTransitionTracker,\nRuleBasedSafetyDecisionEngine)"]
        SOS["Hard-Isolated Deterministic SOS Engine\n(NEVER Influenced by ML)"]

        Bundle --> Runtime
        LocalDB <-->|"On-Device Incremental\nCalibration Only"| Runtime
        Runtime -->|"Low Confidence / Error /\nUser Disabled"| Fallback
    end

    Export -.->|"Bundled at Build Time\n(Zero Personal Data Uploaded)"| Bundle
```

---

## 3. Why Pure-Dart Interpretable Model Execution Beats Heavy Native Runtimes for Phase 1

For classical tabular ML models (Logistic/Ridge Regression, Calibrated Decision Trees, Random Forest, Extra Trees, LightGBM/HistGradientBoosting, Isolation Forest, Conformal Quantiles):

1. **Pure-Dart JSON Tree/Linear Evaluator (Recommended First — Models 1–3):**
   - **Zero native C++ ABI bloat:** Adds **0 MB** of `.so` binaries (unlike TFLite ~6–15 MB or ONNX Runtime ~12–25 MB per ABI).
   - **Ultra-fast inference:** Evaluating 30–60 shallow trees (`max_depth <= 6`) in pure Dart takes **< 0.5 ms** on mid-range Android ARM64 CPUs and **< 200 KB RAM**.
   - **Zero build/Gradle friction:** Works cleanly in Flutter unit/widget tests on Linux CI (`flutter test`) without platform-channel mocking!
   - **Full explainability:** Every prediction can return exact top contributing features (e.g., *"Flagged low GPS reliability: accuracy 48m + implied jump 118 km/h"*).
2. **Optional TFLite / ONNX Runtime (Phase 3+ Only):**
   - Introduce only if future sensor-fusion models (e.g., high-frequency IMU + GNSS fusion with `sensors_plus`) genuinely require vectorized matrix execution where pure Dart becomes a bottleneck.

---

## 4. Safe Model Versioning, Storage & User Governance

### 4.1 Model Artifact Specification
Every model artifact ships with a signed/checksummed manifest (`model_manifest.json`):
- `model_id` (e.g., `shieldpulse.gps_quality.lgbm.v1`)
- `schema_version` & exact ordered `feature_names`
- `sha256` digest verified before loading
- `calibration_thresholds` & `min_confidence_for_override`
- `fallback_engine_id` (e.g., `shieldpulse.motion.rules.v1`)
- `max_age_days` (staleness indicator for local personal calibrators)

### 4.2 Local Personalization Data Boundary
- Personal calibration tables (e.g., local completed trip durations, local per-zone bounce statistics, check-in preset frequencies) live **strictly inside device-local storage**, scoped by `user_id` (isolated on account switch — matching `SP-007`), bounded by automatic rolling retention (default **30–60 days**), and **never synced to FastAPI**.
- **Privacy Dashboard Controls (`You` → `Smart Assistance`):**
  1. Master toggle: **On-device smart assistance** (default: base pretrained non-personal filters ON; personal history learning **OFF / explicit opt-in**).
  2. Per-feature toggles: GPS quality filter, Geofence drift filter, Local trip ETA learning, Smart check-in presets, Sharing-duration reminder.
  3. **One-tap "Reset & delete all learned data"** button immediately truncating local personalization tables and resetting calibrators to cold-start defaults.
  4. **Zero-upload guarantee:** Actual personal data is **never** uploaded to Google Colab, cloud APIs, or the laptop backend. Colab is strictly for training base models on **public datasets** and **explicitly labeled synthetic stress tests**.

---

## 5. Graceful Degradation Contract (Mandatory Fallback Rules)

| Failure Condition | Guaranteed System Behavior |
|---|---|
| Model confidence below threshold (e.g., $p < 0.65$ or wide conformal interval) | Fall back immediately to deterministic rule engine (`RuleBasedMotionClassifier` / `GeofenceTransitionTracker`); label UI honestly as `"Estimate unavailable"` or `"Uncertain"`. |
| Missing feature (e.g., `speedAccuracy == null`, `batteryPercent == null`) | Tree/linear models handle explicit missing indicators (`NaN` split / median imputation); never crash or default to `"Safe"`. |
| Model artifact corrupted / checksum mismatch | Refuse to load artifact; log local diagnostic; automatically run deterministic v1 engine. |
| Phone disconnected from laptop FastAPI | **100% of on-device ML continues working seamlessly**; encrypted alerts queue in Drift FIFO queue as normal. |
| User disables personalization or wipes learned data | Immediately reverts to base pretrained model or deterministic rules with zero disruption to core safety features. |
| Active Emergency SOS | **All non-SOS ML throttling, notification suppression, and adaptive battery down-sampling immediately suspend**; SOS runs on deterministic full-priority path. |
