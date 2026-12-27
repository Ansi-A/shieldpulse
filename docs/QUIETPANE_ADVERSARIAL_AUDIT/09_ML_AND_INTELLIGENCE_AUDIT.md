# 09 — On-Device ML & Intelligence Audit

---

## 1. Inventory of All 4 Bundled Models (All SHA-256 Hashes Verified)

| Model | File (`shieldpulse_app/assets/models/`) | Trees / Features | Threshold | SHA-256 Match | Deterministic Safety Charter Status |
| :--- | :--- | :--- | ---: | :---: | :--- |
| **Model 1** | `gps_quality_v1.json` | 10 features | Bundled | Pass | Suppresses `< 0.10` teleport glitches only; never blocks SOS. |
| **Model 2** | `geofence_filter_v1.json` | 10 features | `0.30` | Pass | Has deep override (`150m`) + short-range override (`12m`, `acc<=22m`); **issue:** widens accuracy cap from 65m to 150m (`QP-ADV-044B`). |
| **Model 3** | `impact_detector_v1.json` | 90 trees / 14 features | `0.636` | Pass | **VIOLATION (`QP-ADV-015`):** When loaded, ML **vetoes** deterministic physics fallback! Plus `gps_speed_drop_kmh` is always `0.0` (`QP-ADV-028B`). |
| **Model 4** | `battery_optimizer_v1.json` | 60 trees / 10 features | `0.55` | Pass | Hard SOS & charging overrides intact; **issue:** receives raw `0.0` Android speed sentinel & stale battery (`QP-ADV-034D`). |

---

## 2. Verified ML Defects

### QP-ADV-015 (ML Veto Aspect) — Model 3 Can Suppress Deterministic Physics Fall/Crash Detection
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/safety/domain/impact_detector_pipeline.dart:86-116`
- **Evidence:** When `model != null`, `evaluateFeatures` returns `prediction.isPositive` directly and skips the deterministic physics rule (`peakAccG >= 4.2 && orientationChangeDeg >= 55 && postImpactStdG <= 0.35`).
- **Recommended Correction:** Evaluate deterministic physics independently and trigger the human-in-the-loop modal if deterministic physics fires regardless of ML score.

### QP-ADV-028B — Model 3 `gps_speed_drop_kmh` Feature Is Always `0.0` at Runtime
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `ImpactSensorMonitor.kt:340`, `main_navigation_shell.dart:98-101`, `ai_sensor_lab_screen.dart:145`, `impact_detector_pipeline.dart:105`
- **Evidence:** Feature #13 (`gps_speed_drop_kmh`) is hardcoded to `0.0` in Kotlin, and neither `MainNavigationShell` nor `AiSensorLabScreen` passes `gpsSpeedDropKmhOverride`, rendering the vehicular crash fallback (`peakAccG >= 5.5 && gpsSpeedDropKmh >= 20.0`) dead code.
- **Recommended Correction:** Maintain a 10-second rolling GNSS speed buffer in `EncryptedMapController` and pass `gpsSpeedDropKmhOverride` into `evaluateFeatures`.

### QP-ADV-028C — Unvalidated `NaN` / `Infinity` / Out-of-Bounds `splitFeature` Can Poison ML State
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `gps_quality_pipeline.dart:87-155`, `impact_detector_pipeline.dart:68-99`, `geofence_ml_filter.dart:51-67`, `lgbm_tree_model.dart:239-248`
- **Evidence:** In Dart, `double.nan.clamp(0.0, 5000.0)` returns `NaN`, poisoning `_recentAccuracies` and UI labels (`"NaNg"`). `LgbmTreeModel` does not validate `0 <= node.splitFeature < featureNames.length` at load time, risking runtime `RangeError`.
- **Recommended Correction:** Add a `_sanitizeFinite(v, fallback, min, max)` helper to all 4 pipelines and validate `splitFeature` bounds in `_LgbmNode.fromJson`.
- **Suggested Regression Test:** Pass `double.nan` and `double.infinity` into all 4 pipelines; assert finite outputs and clean recovery on the next valid call.

### QP-ADV-034D — Model 4 Receives Raw `0.0` Android Speed Sentinel & Missing Initial Battery Sample
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `encrypted_map_controller.dart:1104, 1686-1694`, `adaptive_battery_optimizer.dart:90`
- **Evidence:** Passes `reading.speedMetersPerSecond ?? 0.0` instead of `liveMotion.speedKmh / 3.6`, and only samples battery during `_publishFixToAllSyncedCircles` (defaulting to `65%` before first upload even at `5%` battery).
- **Recommended Correction:** Pass `liveMotion.speedKmh / 3.6` and seed `_lastKnownBatteryPercent` during `startLiveSharing()`.

### QP-ADV-034E — All-or-Nothing Bundle Integrity Failure, Unverified Golden Vectors & Main-Isolate Loading
- **Severity:** Medium | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/maps/domain/ml/on_device_ml_bundle.dart:108-186`
- **Evidence:** If 1 of 4 model files fails hash/parse, all 4 models return `null`; `goldenVectors` are parsed but never verified at runtime; SHA-256 + JSON parsing of 290 trees runs on the main UI isolate.
- **Recommended Correction:** Load/verify each model independently inside `Isolate.run`.

### QP-ADV-044B — Model 2 Widens Geofence Accuracy Cap from 65m to 150m With Low `0.30` Threshold
- **Severity:** Low | **Confidence:** Strong evidence
- **Files:** `geofence_and_motion_engine.dart:279`, `assets/models/geofence_filter_v1.json`
- **Evidence:** `final maxAllowedAcc = mlActive ? 150.0 : 65.0;` lets 80–150m indoor fixes into Model 2 (`threshold: 0.30`), whereas deterministic mode rejects `> 65m`.
- **Recommended Correction:** Cap ML geofence evaluation at `100m` or require `gpsQualityProb >= 0.40` for fixes `> 65m`.
