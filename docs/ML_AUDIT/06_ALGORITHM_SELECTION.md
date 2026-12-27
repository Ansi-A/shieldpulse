# 06 — Algorithm Selection, Complexity & Trade-Off Analysis

**Guiding Rule:** Prefer **small, interpretable, well-calibrated classical ML and statistical models** that run in `< 1 ms` in pure Dart or tiny native footprints on mid-range/budget Android devices. Reject deep learning wherever tabular/statistical methods achieve equal or better reliability with higher interpretability and lower battery cost.

---

## 1. Per-Capability Algorithm Evaluation

### 1.1 GPS Fix Quality & Unreliable-Fix Scorer (`ML-A1`)
- **Recommended Algorithm:** **Calibrated LightGBM / HistGradientBoosting** (30–50 trees, `max_depth = 4–5`, post-hoc Platt/Isotonic calibration) exported to compact JSON and evaluated in pure Dart.
- **Strong Baseline / Alternative:** **L2-Regularized Logistic Regression** with spline/log transforms on `accuracy_m` and `implied_speed_mps` (use as ultra-tiny fallback `< 5 KB`).
- **Why It Fits:** Captures nonlinear interactions naturally (e.g., `accuracy_m = 25m` is fine at `40 km/h` on a highway, but `implied_speed = 90 km/h` + `heading_delta = 170°` + `accuracy_m = 45m` is multipath teleportation) and natively handles missing `speedAccuracy` / `altitudeAccuracy`.
- **Labels Required:** Yes (binary reliable vs unreliable fix).
- **Resource Profile:** Model size `~30–80 KB` JSON; RAM `< 300 KB`; Inference `< 0.3 ms` per GPS fix (once every 10s = negligible CPU).
- **Cold-Start:** **Zero user cold-start** (pretrained offline on public Android GNSS datasets).
- **Failure Modes:** Over-filtering legitimate sudden tunnel exits where $\Delta d/\Delta t$ briefly spikes; **Mitigation:** Never discard two consecutive consistent fixes at the new location (if fix $t+1$ confirms fix $t$, accept immediately).

---

### 1.2 Impossible-Jump & Multipath Outlier Detector (`ML-A2`)
- **Recommended Algorithm:** **1D/2D Kinematic Kalman Filter (or Alpha-Beta-Gamma filter) + Isolation Forest** (or Mahalanobis innovation gating) on rolling fix innovations.
- **Why It Fits:** Unsupervised anomaly scoring catches rare GPS spoofing/multipath artifacts not seen in supervised labels; Kalman innovation gating is mathematically transparent and runs in $O(1)$ per fix.
- **Labels Required:** Unsupervised (no labels needed for Isolation Forest / Kalman innovation); evaluated with labeled synthetic + real multipath spikes.
- **Resource Profile:** `< 25 KB`, `< 0.2 ms` per fix.
- **Failure Modes:** Can lag during sharp vehicle turns if process noise $Q$ is too low; **Mitigation:** Adaptive $Q$ scaled by `accuracy_m` and reported GNSS speed.

---

### 1.3 Uncertainty-Aware Geofence Boundary Filter (`ML-D1`)
- **Recommended Algorithm:** **Calibrated Gradient Boosted Trees (LightGBM / Extra Trees) wrapped with Split / Adaptive Conformal Prediction** (or Bayesian sequential log-odds filter over consecutive fixes).
- **Why It Fits:** Replaces fragile hard polygon ray-casting + fixed 2-sample debounce with a calibrated probability $P(\text{true crossing} \mid \text{signed distance}, \text{accuracy}, \text{velocity}, \text{trajectory coherence})$. Sequential Bayesian accumulation ensures indoor stationary drift never accumulates high exit odds, while real sustained exits cross the decision threshold cleanly within 15–25 seconds.
- **Labels Required:** Yes (true crossing vs transient drift bounce; pretrained offline on real GPS + OSM polygons, optionally refined by user `"False alert"` feedback).
- **Resource Profile:** `< 80 KB`, `< 0.4 ms` per active zone per fix.
- **Cold-Start:** Works out-of-the-box via pretrained model; optional per-zone drift calibration improves after >=3 observed bounce events.
- **Failure Modes:** Over-conservative threshold could delay real departure alert by 30–60s; **Mitigation:** Safety-asymmetric loss weighting (penalize missed true departures more heavily than minor delay; enforce hard deterministic override if user moves $> \max(150\text{m}, 3 \times \text{accuracy})$ outside the zone!).

---

### 1.4 Calibrated Multi-Mode Travel Classifier (`ML-B3`)
- **Recommended Algorithm:** **Random Forest / Extra Trees or LightGBM** (40 trees, `max_depth = 6`) with **Temperature/Isotonic Calibration + 2-State Hidden Markov Model (HMM) smoothing** across consecutive 10s steps.
- **Why It Fits:** Tree ensembles excel on rolling GNSS speed/acceleration/heading quantiles (top performers on GeoLife/SHL tabular benchmarks without needing deep CNNs), and a tiny 4×4 transition-matrix HMM prevents flickering (`Driving → Cycling → Driving`) at red lights!
- **Labels Required:** Yes (pretrained offline on SHL + GeoLife).
- **Resource Profile:** `~80–150 KB` JSON; `< 0.5 ms` per fix.
- **Cold-Start:** Zero user cold-start.
- **Failure Modes:** Slow-moving car in heavy city congestion (`10–18 km/h`) overlaps with cycling speeds when GNSS-only; **Mitigation:** Output honest low-confidence label (`"Moving (~14 km/h)"`) when top class probability $< 0.65$, and optionally fuse low-power accelerometer variance in a future phase.

---

### 1.5 Personalized Local ETA & Arrival-Window Predictor (`ML-B1`) & Delay Explainer (`ML-B2`)
- **Recommended Algorithm:**
  - **Cold-Start Base Model (Trips 0–4):** **Regularized Ridge / Quantile Gradient Boosting Regressor** trained on public trip data (distance + time-of-day + travel mode) producing median + wide 90% interval.
  - **Personalized On-Device Layer (Trips >= 5 on same corridor):** **Online Hierarchical Bayesian Residual Estimator + Adaptive Conformal Inference (ACI)** updating a per-corridor multiplicative pace factor $\theta_{o \to d}$ and residual quantile width locally on-device!
- **Why It Fits:** A single user only completes 10–100 trips per corridor over months — deep neural networks overfit catastrophically on $N = 15$ samples, whereas Hierarchical Bayesian shrinkage smoothly blends the global prior with the user's personal commute speed, and Adaptive Conformal Inference guarantees honest, calibrated arrival windows (e.g., *"18:18–18:29"*) even as traffic shifts seasonally.
- **Labels Required:** Automatically observed locally (`arrivedAt - departedAt`) whenever a user completes an opt-in Monitored Trip!
- **Resource Profile:** Base model `< 60 KB`; per-corridor state `< 1 KB` per `(origin, dest)` pair; inference `< 0.2 ms`.
- **Cold-Start:** Honest wide interval until >=5 completed trips; explicitly tells user *"Learning your typical trip time (2/5 trips)"*.
- **Failure Modes:** One anomalous trip (e.g., stopped for dinner mid-commute) skewing future ETAs; **Mitigation:** Huber/median robust residual updates (ignores >3× IQR outlier trips unless user confirms).

---

### 1.6 Adaptive GPS Sampling & Battery Forecaster (`ML-A4`, `ML-G1`)
- **Recommended Algorithm:**
  - `ML-A4` (Sampling Scheduler): **Contextual Policy Tree / Rule-Guarded Multi-Armed State Machine** using distance-to-nearest-zone-edge, travel mode, active trip flag, and battery percent (extending EnTracked/RAPS principles).
  - `ML-G1` (Remaining Protection Time): **Online Recursive Least Squares (RLS) / Ridge Regression** estimating battery drain rate (`%/hour`) as a linear function of GPS duty cycle + screen/sync state.
- **Why It Fits:** Battery drain is physically near-linear per hardware subsystem per phone model, so online RLS adapts to each specific Android phone's aging battery within 2–3 sessions with `< 1 KB` memory!
- **Resource Profile:** `< 5 KB`, `< 0.05 ms`.
- **Failure Modes:** Sudden background drain from another Android app; **Mitigation:** Always display as *"Estimated at current drain rate"* and never override Android's real `batteryPercent <= 15%` rule.

---

### 1.7 Personalized Check-In Presets (`ML-C1`) & Notification Fatigue Filter (`ML-F1`, `ML-C2`)
- **Recommended Algorithm:**
  - `ML-C1` (Check-in durations): **Time-Decayed Dirichlet-Multinomial / Exponentially Weighted Frequency Estimator** conditioned on `(time_bucket, is_weekend)`.
  - `ML-C2` (Pulse Moment chip ordering): **Contextual LinUCB / Thompson Sampling** over the 4 static presets (`< 2 KB` state, tiny exploration bounded so top user favorite stays accessible).
  - `ML-F1` (Non-emergency alert fatigue): **Calibrated Logistic Regression + Cooldown Grouping** using alert category, repetition count in last 15 min, and opt-in user tap/dismiss rates.
- **Why It Fits:** Tiny state (`< 5 KB`), instantaneous on-device updates, zero cloud dependency, 100% interpretable.
- **Hard Guardrail:** **SOS, Overdue Check-Ins, and Pending Join Approvals NEVER enter `ML-F1`.**

---

### 1.8 Sharing-Duration Privacy Anomaly Advisor (`ML-H1`)
- **Recommended Algorithm:** **Local Robust Z-Score / Quantile Thresholding (or 1D Isolation Forest)** on the user's own historical live-sharing session durations (`session_minutes`) + `"trip_already_arrived"` flag.
- **Why It Fits:** Simple, zero-surveillance, works after just 5 sharing sessions (and uses a sensible 3-hour default prior before that).

---

## 2. Why Deep Learning Is Explicitly Deferred

| Factor | Classical Tabular + Statistical Models (Recommended) | On-Device Deep Learning (LSTM / Transformer / CNN) |
|---|---|---|
| **Data regime** | Excels at $N = 10$–$50,000$ tabular/kinematic samples | Overfits severely on small per-user datasets ($N < 1,000$) |
| **APK size impact** | **+50–250 KB** total (pure Dart JSON) | **+10–40 MB** runtime + weights |
| **Inference latency & battery** | **< 0.5 ms** CPU, zero GPU/NNAPI warm-up | 10–150 ms, thermal/battery overhead on budget Android |
| **Explainability in safety UX** | Exact feature reasons + calibrated probabilities | Black-box predictions harder to justify in safety UI |
| **Verdict** | **Ideal for ShieldPulse v1–v3** | Revisit **only** if high-rate raw IMU waveform crash/activity sensing is ever explored in a future research track |
