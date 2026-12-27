# 08 — Prioritized Opportunity Matrix & Dependency-Aware Roadmap

---

## 1. Complete Ranked Top-20 ML Opportunity Matrix

*(Scores: High / Med / Low; Inference cost assumes pure-Dart or micro-model execution on mid-range Android ARM64.)*

| Rank | ID | Feature Name | User Benefit | Tech Feasibility | Data Availability | Privacy Risk | Model Complexity | Training Difficulty | Inference Cost | Research Potential | Key Dependencies | Priority |
|---:|---|---|---|---|---|---|---|---|---|---|---|---|
| **1** | `ML-A1` | **GPS Fix Quality & Reliability Scorer** | High | High | High (SHL/GeoLife + live GNSS) | Very Low | Low (LightGBM JSON) | Low | `<0.3 ms` | Medium | Extract `speedAccuracy`, `headingAccuracy`, `isMocked` from `geolocator` | **P0** |
| **2** | `ML-D1` | **Uncertainty-Aware Geofence Boundary Filter** | Very High | High | Med (Public GPS + OSM polygons + field tests) | Low (relative dist only) | Low-Med (GBDT + Conformal) | Med | `<0.4 ms` | **Very High** | `ML-A1`, exact point-to-polygon-segment distance math | **P0** |
| **3** | `ML-B3` | **Calibrated GNSS Travel-Mode Classifier (+ HMM)** | High | High | High (SHL + GeoLife) | Low | Low (RF/LightGBM + HMM) | Low-Med | `<0.5 ms` | Medium | `ML-A1`, 5-fix rolling kinematic buffer | **P0** |
| **4** | `ML-A2` | **Impossible-Jump & Multipath Outlier Detector** | High | High | High (Unsupervised + public GPS) | Very Low | Low (Kalman + IsoForest) | Low | `<0.2 ms` | Low-Med | Live GNSS stream (exists) | **P1** |
| **5** | `ML-B1` | **Personalized Local ETA & Arrival-Window Predictor** | Very High | Med-High | Low today (needs opt-in trip history) | Med (local-only opt-in) | Med (Ridge/GBDT + Bayes + ACI) | Med | `<0.2 ms` | **Very High** | Add `expectedArrivalAt` + opt-in local Drift `trip_history` table | **P1** |
| **6** | `ML-A4` | **Boundary-Aware Adaptive GPS Scheduler** | Very High | Med-High | Med (needs `battery_plus`) | Very Low | Low-Med (Policy tree / state model) | Med | `<0.1 ms` | **High** | `ML-B3`, `battery_plus`, polygon edge distance | **P1** |
| **7** | `ML-H1` | **Sharing-Duration Privacy Anomaly Advisor** | High | High | Low today (5+ local sessions) | Very Low (improves privacy!) | Very Low (Robust quantile) | Very Low | `<0.05 ms` | Medium | Local opt-in session-duration counter | **P1** |
| **8** | `ML-B2` | **Unusual Journey Delay & Progress Explainer** | High | Med | Low today (needs `ML-B1`) | Med (local-only opt-in) | Low-Med (Conformal residual) | Med | `<0.2 ms` | High | `ML-B1`, active trip progress tracker | **P1** |
| **9** | `ML-F1` | **Post-Decryption Repetitive Alert Suppression** | High | High | Low today (needs local alert counts) | Low | Low (Calibrated LogReg) | Low-Med | `<0.1 ms` | **High** | Local notification interaction counters; hard SOS bypass | **P1** |
| **10** | `ML-G1` | **Battery-Drain Forecaster & Low-Power Advisor** | High | High | Low today (needs `battery_plus`) | Very Low | Very Low (Online RLS) | Low | `<0.05 ms` | Medium | Wire `battery_plus` into `SafetySignalSnapshot` | **P1** |
| **11** | `ML-D2` | **Adaptive Per-Zone Boundary Drift Calibration** | High | Med-High | Low today (needs bounce logs) | Low (local per-zone) | Low (Online drift stats) | Low | `<0.1 ms` | High | `ML-D1` + user `"False alert"` feedback button | **P2** |
| **12** | `ML-E2` | **Sync Failure & LAN-Disconnect Root-Cause Advisor** | Med-High | High | Low today (needs queue/WS telemetry) | Very Low | Very Low (Decision tree) | Low | `<0.1 ms` | Low | Persist WS/retry error codes locally + `connectivity_plus` | **P2** |
| **13** | `ML-C1` | **Personalized Check-In Preset & Reminder Timing** | Med | High | Low today (needs opt-in usage log) | Low | Very Low (Bayesian freq) | Very Low | `<0.05 ms` | Low | Opt-in local `check_in_usage_log` | **P2** |
| **14** | `ML-A3` | **Context-Aware Location Freshness Risk Estimator** | Med | Med | Med | Low | Low (LogReg / GBDT) | Med | `<0.1 ms` | Medium | `ML-B3` + peer zone/trip context | **P2** |
| **15** | `ML-I1` | **Plain-Language Multi-Signal State Explainer** | Med-High | High | High (deterministic rules + states) | Very Low | Very Low (Decision tree) | Very Low | `<0.05 ms` | Low-Med | Existing controllers + `ML-A1`, `ML-E2` | **P2** |
| **16** | `ML-C2` | **Context-Aware Pulse Moment Preset Ordering** | Med | High | Low today (needs tap counts) | Low | Very Low (LinUCB) | Low | `<0.05 ms` | Low | Opt-in local preset selection counts | **P2** |
| **17** | `ML-E1` | **Adaptive Non-SOS Offline Queue Retry Scheduler** | Med | Med | Low today (needs retry telemetry) | Very Low | Low (Online bandit / EWMA) | Med | `<0.1 ms` | Medium | `connectivity_plus` + Drift queue telemetry | **P2** |
| **18** | `ML-H2` | **Local Privacy Exposure & Data Summary** | Med | High | Med (local audit log + counters) | Very Low | Very Low (Deterministic stats) | Very Low | `<0.05 ms` | Low | Local sharing-duration counters | **P2** |
| **19** | `ML-F2` | **Opt-In Notification Preference Recommender** | Med | Med | Low today (needs tap/dismiss log) | Low | Low (Thompson sampling) | Med | `<0.1 ms` | Medium | `ML-F1` + notification tap/dismiss hooks | **P3** |
| **20** | `ML-G2` | **Device-Tier Adaptive Model Selector** | Med | High | High (`devices` / runtime probe) | Very Low | Very Low (Benchmark rule) | Very Low | Startup only | Low | Multiple model sizes available | **P3** |

---

## 2. Strict Five-Bucket Categorization

### Bucket 1 — Implementable Immediately (With Public Datasets + Existing Live GNSS Stream)
- `ML-A1` GPS Fix Quality & Reliability Scorer *(1-line extraction of extra `geolocator` fields makes it even stronger)*
- `ML-A2` Impossible-Jump & Multipath Outlier Detector
- `ML-B3` Calibrated GNSS Travel-Mode Classifier (+ HMM smoothing)
- `ML-D1` Uncertainty-Aware Geofence Boundary Filter *(base pretrained model using signed polygon/circle distance)*
- `ML-I1` Plain-Language Technical State Explainer

### Bucket 2 — Requires Additional Local Telemetry / Hardware Plugins First
- `ML-G1` Battery-Drain Forecaster *(requires `battery_plus` and wiring `batteryPercent` into `SafetySignalSnapshot`)*
- `ML-A4` Boundary-Aware Adaptive GPS Scheduler *(requires `battery_plus` + optional `sensors_plus` later)*
- `ML-E1` & `ML-E2` Adaptive Non-SOS Sync Retry & Failure Diagnostics *(requires `connectivity_plus` + small local sync metrics table)*
- `ML-H2` Local Privacy Exposure Summary *(requires local sharing session counter)*

### Bucket 3 — Requires Explicit User Opt-In Personalization & Local History Storage
- `ML-B1` Personalized Local ETA & Arrival-Window Predictor *(requires opt-in local Drift `trip_history` table + `expectedArrivalAt` field)*
- `ML-B2` Unusual Journey Delay Explainer *(depends on `ML-B1`)*
- `ML-D2` Adaptive Per-Zone Boundary Drift Calibration *(requires user `"False alert"` feedback + per-zone bounce log)*
- `ML-C1` Personalized Check-In Preset & Reminder Timing
- `ML-C2` Context-Aware Pulse Moment Preset Ordering
- `ML-F1` & `ML-F2` Post-Decryption Notification Fatigue & Preference Learning
- `ML-H1` Sharing-Duration Privacy Anomaly Advisor

### Bucket 4 — Requires Dedicated Research & Empirical Field Experimentation
- Conformal Spatial-Uncertainty Polygon Geofencing (`ML-D1` conformal calibration across diverse real Android chipsets/buildings)
- Zero-Federation Single-Device Hierarchical Bayesian + ACI ETA (`ML-B1` coverage under non-stationary urban traffic)
- Boundary-Aware Energy-Bounded GNSS Scheduling (`ML-A4` controlled multi-day Android battery benchmarks)
- Post-Decryption E2EE Notification Governance (`ML-F1` user study on alert fatigue vs trust)

### Bucket 5 — Explicitly Not Recommended (Do Not Build)
- ML-triggered or ML-delayed Emergency SOS
- Driver risk scoring / harsh-braking surveillance
- Server-side location/trajectory ML (breaks zero-knowledge)
- NLP / sentiment mining on Pulse Moments or ICE medical notes
- Heavy deep-learning models (LSTM/Transformer/LLM) on Android for v1

---

## 3. Dependency-Aware Phased Implementation Roadmap (Future Execution Blueprint)

```mermaid
flowchart LR
    P0["Phase 0: Instrumentation & Consent\n• Extract extra geolocator fields\n• Add battery_plus & connectivity_plus\n• Wire SafetySignalSnapshot.batteryPercent\n• Build You → Smart Assistance toggles\n• Add pure-Dart JSON tree evaluator"]
    P1["Phase 1: First 3 Pretrained Models\n(Zero Personal History Needed)\n1. ML-A1 GPS Quality Scorer\n2. ML-D1 Uncertainty Geofence Filter\n3. ML-B3 Calibrated Travel Mode + HMM"]
    P2["Phase 2: Opt-In Local Personalization\n• Add opt-in Drift trip_history + ETA UI\n• ML-B1/B2 Local Bayesian+ACI ETA\n• ML-A4/G1 Battery-Aware GPS & Drain\n• ML-H1 Sharing-Duration Privacy Nudge"]
    P3["Phase 3: Human Governance & Research\n• ML-F1 Post-Decryption Alert Grouping\n• ML-D2 Per-Zone Drift Calibration\n• ML-C1/C2 Check-In & Moment Personalization\n• Multi-phone field study & paper evaluation"]

    P0 --> P1 --> P2 --> P3
```

- **Phase 0 (Foundation — 1–2 weeks):** Non-breaking telemetry enrichment (`geolocator` extra fields, `battery_plus`, `connectivity_plus`), opt-in privacy controls + 1-tap wipe UI in `You`, and a clean ~250-line pure-Dart JSON tree/linear runtime + checksum loader with 100% deterministic fallback.
- **Phase 1 (Core Location & Safety Reliability — 2–3 weeks):** Train, calibrate, and ship the **first 3 high-impact models** (`ML-A1`, `ML-D1`, `ML-B3`) trained in Google Colab on public datasets (SHL + GeoLife + OSM polygons), verified via unit tests AND real physical Android walks/drives.
- **Phase 2 (Journey Intelligence & Battery Life — 3–4 weeks):** Add opt-in local trip history + ETA UI (`MonitoredTrip.expectedArrivalAt`), deploy `ML-B1`/`ML-B2` (Hierarchical Bayesian + Conformal arrival windows), `ML-A4`/`ML-G1` (adaptive GPS & battery forecaster), and `ML-H1` (forgot-to-stop-sharing privacy nudge).
- **Phase 3 (Notification Governance & Research Evaluation — 3–4 weeks):** Deploy `ML-F1` (post-decryption fatigue filter with hard SOS bypass), `ML-D2` (per-zone drift suggestion), `ML-C1`/`ML-C2`, and execute controlled real-world Android evaluation for publication.
