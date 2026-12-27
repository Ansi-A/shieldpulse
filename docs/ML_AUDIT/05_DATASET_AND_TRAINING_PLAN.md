# 05 — Dataset, Feature Engineering & Training Plan

**Honest Baseline Statement:** Today, ShieldPulse stores **zero historical GPS trajectories, zero completed trip durations, zero geofence false-alert labels, zero battery logs, and zero notification interaction telemetry**. Any ML roadmap must therefore pair **(1) verified public datasets for base non-personal models**, **(2) clearly labeled synthetic stress suites for edge-case testing only (never presented as real-world accuracy)**, and **(3) strictly opt-in, privacy-bounded local data collection** for personalized capabilities.

---

## 1. Verified Public Datasets Suitable for Offline Training (Google Colab / Local Python)

| Public Dataset | Source & License/Access | Scale & Modalities | Best ShieldPulse Models | Real-World Caveats & Domain Gap |
|---|---|---|---|---|
| **Microsoft Research GeoLife v1.3** | Microsoft Research Asia (public academic research) | 182 users, 5+ years (2007–2012), ~17,621 GPS trajectories (~1.29M km); subset labeled with walk, bike, bus, car, subway, train | `ML-A1` (GPS quality/jumps), `ML-A2` (outlier detection), `ML-B3` (GPS-only travel mode), `ML-D1` (synthetic polygon crossing stress tests on real noisy GPS) | Mostly Beijing; older GPS receivers (higher noise than modern Android dual-frequency GNSS); lacks `accuracyMeters` & `speedAccuracy` on many tracks (requires explicit domain validation on modern Android). |
| **Sussex-Huawei Locomotion (SHL)** | University of Sussex & Huawei (academic/research download) | 3 users, 7 months, 4 Huawei Mate 9 Android phones simultaneously; GPS + `accuracy` + high-rate IMU (acc, gyro, mag, barometer) + 8 locomotion classes (`Still`, `Walk`, `Run`, `Bike`, `Car`, `Bus`, `Train`, `Subway`) | `ML-B3` (Android GNSS + future IMU travel-mode classifier), `ML-A1` (Android GNSS noise patterns), `ML-A4` (stationary vs moving duty cycling) | Only 3 primary subjects (risk of subject overfitting — MUST use strict leave-one-user-out / temporal splits); UK urban/suburban environment. |
| **UCSD ExtraSensory** | UC San Diego (public academic dataset) | 60 users "in the wild", Android & iOS phones, ~300k labeled 1-min windows (location summaries, speed, phone state, battery, accelerometer, contextual labels) | `ML-A4`/`ML-G1` (battery + phone state + movement context), `ML-B3` (in-the-wild walking/driving/stationary classification with missing sensors) | 1-minute aggregated windows (too coarse for 10-second geofence boundary crossings, great for macro activity/context). |
| **Porto Taxi / T-Drive Trajectory Datasets** | ECML/PKDD 2015 (Porto, ~1.7M trips) & Microsoft Research (T-Drive, 10k taxis) | Real urban road trips with departure timestamp, GPS sequences, and actual trip durations | `ML-B1` (base non-personalized ETA & conformal interval pre-training), `ML-B2` (delay-ratio distribution baselines) | Commercial taxis only (different driving patterns from students/families; must be treated strictly as a cold-start prior, not personal commute ground truth). |
| **OpenStreetMap (OSM) Road & Building Footprints** | OpenStreetMap (ODbL) | Global vector polygons (universities, campuses, homes, road networks) | Generating realistic irregular polygon geometries for offline simulation of `ML-D1` geofence crossing tests | Used only for geometry simulation; never replaces real physical Android GPS testing near buildings. |

### Role & Strict Limits of Synthetic Data
- **Permitted uses:** Generating unit-test edge cases (e.g., 150m multipath jump while stationary inside a polygon, slow 15 km/h urban traffic jam, intermittent 60s Wi-Fi drop during SOS queue flush), verifying numerical stability, and validating conformal coverage math.
- **Strictly prohibited:** Never claim synthetic benchmark metrics represent real-world Android accuracy. Every model must be evaluated on held-out real public traces AND verified via real-world field walks/drives on physical Android phones before release.

---

## 2. Exact Feature Schemas & Future Opt-In Data Collection Plan

### Model 1 — GPS Quality & Unreliable-Fix Scorer (`ML-A1` + `ML-A2`)
*Status: Base model trainable now on public Android GNSS data (SHL/GeoLife); enhanced once `DeviceGpsService` extracts already-available `geolocator` fields.*

| Feature Name | Type | Unit | Source | Missing Handling |
|---|---|---|---|---|
| `accuracy_m` | `float32` | meters | `Position.accuracy` (exists) | Impute `999.0` + `missing_acc` flag |
| `speed_mps` | `float32` | m/s | `Position.speed` (exists) | `-1.0` sentinel if unavailable |
| `speed_accuracy_mps` | `float32` | m/s | `Position.speedAccuracy` *(future 1-line extraction)* | Median / missing branch |
| `heading_accuracy_deg` | `float32` | degrees | `Position.headingAccuracy` *(future)* | Missing branch |
| `altitude_accuracy_m` | `float32` | meters | `Position.altitudeAccuracy` *(future)* | Missing branch |
| `is_mocked` | `bool` | 0/1 | `Position.isMocked` *(future)* | Default `0` |
| `dt_prev_s` | `float32` | seconds | $\Delta t$ from previous fix | `0.0` on first fix |
| `implied_speed_mps` | `float32` | m/s | Haversine $\Delta d / \Delta t$ | `0.0` if `dt_prev_s < 1` |
| `speed_discrepancy_mps` | `float32` | m/s | $\| \text{implied\_speed} - \text{speed\_mps} \|$ | `0.0` if either missing |
| `implied_accel_mps2` | `float32` | $\text{m/s}^2$ | $\Delta v / \Delta t$ | `0.0` on initial fixes |
| `heading_delta_deg` | `float32` | degrees $[0,180]$ | Circular delta from previous heading | `0.0` if stationary/missing |
| `acc_rolling_mean_3` / `acc_rolling_std_3` | `float32` | meters | Last 3 fixes in RAM | Current `accuracy_m` / `0.0` |
| `dist_over_acc_ratio` | `float32` | unitless | $\Delta d / \max(\text{accuracy\_m}, 1)$ | `0.0` |

- **Target / Label:** Binary `is_reliable_fix` (1 = physically consistent & within true position error bound; 0 = multipath jump, teleport spike, or unacceptably noisy fix).
- **Minimum Dataset Size:** ~10,000–30,000 labeled fix transitions from multi-user public Android traces (SHL + local volunteer test walks with known ground truth) before deployment; **caveat:** must span indoors, urban canyons, open sky, walking, and driving across >=3 phone models.
- **Privacy Classification:** Derived non-identifying scalar kinematics (no raw lat/lng stored in features!).
- **Consent & Retention:** Runs ephemerally in RAM; zero persistent location log required.

---

### Model 2 — Uncertainty-Aware Geofence Crossing Filter (`ML-D1`)
*Status: Base model trainable on public GPS + OSM polygons; personal zone-bounce calibration requires opt-in local logging.*

| Feature Name | Type | Unit | Source | Missing Handling |
|---|---|---|---|---|
| `signed_dist_to_edge_m` | `float32` | meters (+ inside, - outside) | Exact point-to-polygon-segment / circle distance | Required |
| `signed_dist_over_acc` | `float32` | z-score | `signed_dist_to_edge_m / max(accuracy_m, 1)` | Required |
| `gps_quality_prob` | `float32` | $[0, 1]$ | Output of Model 1 (`ML-A1`) | Default `0.5` |
| `consecutive_outside_count` | `int16` | count | Local RAM tracker | `0` |
| `time_since_first_candidate_s` | `float32` | seconds | Local RAM tracker | `0.0` |
| `radial_velocity_outward_mps` | `float32` | m/s | Rate of change of `signed_dist_to_edge_m` | `0.0` |
| `travel_mode_id` | `int8` | enum 0..4 | `MotionClassifier` output | `0` (`unknown`) |
| `zone_area_log_m2` | `float32` | $\log(\text{m}^2)$ | Decrypted zone geometry | Required |
| `zone_is_polygon` | `bool` | 0/1 | `SafeZoneDefinition.shapeType` | Required |
| `time_since_last_transition_s` | `float32` | seconds | Local RAM tracker | `3600.0` |

- **Target / Label:** Binary `is_true_boundary_crossing` (1 = genuine sustained entry/exit; 0 = transient GPS drift bounce that reverts within 2–3 minutes without real movement).
- **Implicit Local Label (Opt-In):** If a user taps a tiny *"False alert — I'm still here"* button on a local zone alert OR automatically if the device stays stationary and bounces back inside within 90s with `speed < 1 m/s`.
- **Minimum Dataset Size:** ~2,000–5,000 boundary crossing windows (public real GPS traces overlaid on realistic OSM building/campus polygons + real Android field testing). **Caveat:** Simulation-only labels underestimate real indoor building-edge multipath; field validation on real Android devices is mandatory.
- **Privacy & Retention:** Base features contain **relative signed distance only (never absolute coordinates)**; optional local bounce counters capped at 60 days per zone and deleted when zone is deleted.

---

### Model 3 — Calibrated GNSS Travel-Mode Classifier (`ML-B3`)
*Status: Trainable immediately on SHL + GeoLife (30s–60s sliding windows).*

| Feature Name | Type | Unit | Source | Missing Handling |
|---|---|---|---|---|
| `speed_mean_5`, `speed_max_5`, `speed_p90_5`, `speed_std_5` | `float32` | m/s | Rolling 5-fix window (50s) | Window padded / partial |
| `accel_abs_mean_5`, `accel_max_5` | `float32` | $\text{m/s}^2$ | Finite differences of speed | `0.0` |
| `heading_change_rate_dps` | `float32` | deg/s | Rolling angular turn rate | `0.0` |
| `stop_ratio_5` | `float32` | $[0, 1]$ | Fraction of fixes with speed $< 0.7$ m/s | `0.0` |
| `straightness_ratio` | `float32` | $[0, 1]$ | Net displacement / path length over window | `1.0` |
| `accuracy_median_5` | `float32` | meters | Rolling median `accuracyMeters` | Current accuracy |
| *(Phase 2 Optional)* `imu_acc_var`, `imu_step_freq_hz` | `float32` | $\text{m}^2/\text{s}^4$, Hz | Future `sensors_plus` (opt-in) | Missing branch / GNSS-only model |

- **Target / Label:** Multiclass `travel_mode` $\in \{\text{stationary}, \text{walking}, \text{cycling}, \text{driving}\}$ (with calibrated probabilities via Platt/temperature/isotonic scaling).
- **Minimum Dataset Size:** ~20,000+ sliding windows across >=20 users (GeoLife + SHL combined, user-disjoint splits).

---

### Model 4 — Personalized Local ETA & Arrival-Window Predictor (`ML-B1` + `ML-B2`)
*Status: Requires **new opt-in local Drift table** (`local_trip_history`) + adding `expectedArrivalAt` UI/model support.*

| Feature Name | Type | Unit | Source | Missing Handling |
|---|---|---|---|---|
| `origin_zone_id_hash`, `dest_zone_id_hash` | `categorical` | local ID | Local `MonitoredTrip` | Unknown corridor fallback |
| `straight_line_dist_m` | `float32` | meters | Haversine(origin focal, dest focal) | Required |
| `remaining_dist_m` | `float32` | meters | Haversine(current fix, dest focal) | `straight_line_dist_m` at start |
| `elapsed_min` | `float32` | minutes | `now - departedAt` | `0.0` |
| `hour_sin`, `hour_cos` | `float32` | $[-1, 1]$ | Cyclical local hour of day | Required |
| `is_weekend` | `bool` | 0/1 | Local day of week | Required |
| `current_travel_mode` | `int8` | enum | Model 3 output | `unknown` |
| `rolling_progress_speed_mps` | `float32` | m/s | Rate of decrease of `remaining_dist_m` | Corridor prior speed |
| `corridor_hist_median_min`, `corridor_hist_iqr_min` | `float32` | minutes | Local user history for this `(origin, dest)` | Global prior (`dist / mode_speed`) |

- **Target / Label:** `remaining_duration_minutes` (regression + Split/Adaptive Conformal interval $[L_{90\%}, U_{90\%}]$).
- **Minimum Dataset Size:**
  - Cold-start global prior: Porto/GeoLife trips (~50,000 trips) for base distance/speed curve.
  - Personal corridor calibration: **>= 5–10 completed trips** on the same `origin → destination` pair before personalized conformal intervals narrow usefully; before 5 trips, display wide honest range + fallback prior.
- **Privacy, Consent & Retention:** **Explicit opt-in** ("Learn my local trip durations for ETA estimates"); stored **only** in device-local Drift SQLite (never sent to FastAPI); automatic 90-day rolling prune; instant 1-tap wipe.

---

### Model 5 — Battery-Aware Adaptive GPS & Check-In Personalization (`ML-A4`, `ML-G1`, `ML-C1`)
- **Required New Local Signals (Not Yet in Code):**
  - `battery_percent` (`int`, 0–100) + `is_charging` (`bool`) via future `battery_plus`.
  - `network_type` (`wifi`/`cellular`/`none`) via future `connectivity_plus`.
  - Local opt-in `check_in_usage_log` (`preset_minutes`, `hour_of_day`, `is_weekend`, `was_overdue`, `minutes_before_deadline_confirmed`) — zero coordinates, zero text, 60-day retention.
- **Minimum Dataset Size:** ~15–20 user check-in sessions for Bayesian check-in preset ranking (`ML-C1`); ~10–15 active GPS sessions for linear battery-drain calibration (`ML-G1`).

---

## 3. Data-Splitting & Anti-Leakage Protocol (Mandatory for All Training)

1. **Strict User-Separated Splits (GroupKFold by `user_id`):** Never put fixes from the same GeoLife/SHL user in both train and test — otherwise models memorize one person's walking pace or neighborhood.
2. **Strict Time-Separated Splits (Rolling Origin / Temporal Split):** For trajectory windows, ETA, and drift calibration, always train on strictly earlier timestamps ($t < T$) and evaluate on strictly future timestamps ($t \ge T$) with a purge gap (e.g., 5 minutes between windows) to eliminate autocorrelation leakage.
3. **Never Oversample Before Splitting:** All class balancing, scaling, and conformal calibration quantiles must be fitted strictly on training/calibration folds, never on the test fold.
