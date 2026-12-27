# 03 — Comprehensive ML Opportunity Catalog (Domains A–J)

Every opportunity below is grounded in ShieldPulse's verified architecture, respects **"The application assists; the human decides"**, preserves zero-knowledge E2EE, and explicitly rejects surveillance, behavioral manipulation, or ML-triggered SOS.

---

## Domain A — Location Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-A1** | **GPS Fix Quality & Reliability Scorer** | `geofence_and_motion_engine.dart:156` uses a single blunt hard cutoff (`accuracyMeters > 65.0`). Urban canyons & indoor multipath often report fake `accuracy = 15–35m` while jumping 120m across streets. | Lightweight classifier/regressor scoring fix reliability $p(\text{reliable}) \in [0, 1]$ from `accuracy`, `speed`, `speedAccuracy`, `altitudeAccuracy`, implied $\Delta d/\Delta t$, heading jump, and `isMocked` flag. | Never fabricates coordinates; only tags/filters unreliable readings and surfaces honest confidence UI ("Low GPS confidence"). |
| **ML-A2** | **Impossible-Jump & Multipath Outlier Detector** | `RuleBasedMotionClassifier:307` clamps speed at `220 km/h`, which still accepts impossible 150 km/h teleportation spikes on foot and corrupts geofence state. | Online physics-consistency + Isolation Forest / robust Kalman-innovation detector identifying teleportation, indoor drift loops, and mocked/stale fixes. | Flags/suppresses spurious fix from triggering false zone exit; preserves raw audit transparency. |
| **ML-A3** | **Location Freshness & Staleness Risk Estimator** | Fixed static freshness thresholds (`live`/`stale`/`offline`) ignore whether a member is stationary indoors (where Android `distanceFilter: 5m` rightly stops emitting fixes!) vs moving on a highway. | Context-aware staleness predictor distinguishing *"Quiet because stationary inside Home"* from *"Unexpectedly silent mid-journey"*. | Strictly displays honest freshness timestamps; never marks a silent user as "Safe" or "In Danger". |
| **ML-A4** | **Adaptive GPS Update Scheduler (Battery-Smart)** | `DeviceGpsService:88–90` hardcodes `LocationAccuracy.high`, `distanceFilter: 5m`, `intervalDuration: 10s` constantly — draining battery rapidly even when stationary indoors. | Adaptive sampling policy (inspired by RAPS/EnTracked/SensLoc) adjusting accuracy/interval based on motion state, distance to nearest Safe Zone boundary, active trip state, and battery level. | Immediately switches to high-frequency GNSS if user enters active trip or triggers SOS. |

---

## Domain B — Journey Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-B1** | **Personalized Local ETA & Arrival-Window Predictor** | `MonitoredTrip` (`safe_zone_models.dart:167`) has **no ETA at all**. Static distance/speed division fails badly on urban traffic, stops, and time-of-day congestion. | On-device gradient-boosted regression + Conformal Prediction outputting an **honest arrival window** (e.g., *"Expected 18:20–18:32"*) learned from the user's own local completed trips + time-of-day/day-of-week + live progress. | 100% on-device; never uploads route histories; clearly labeled as an estimate with confidence range. |
| **ML-B2** | **Unusual Journey Delay & Progress Deviation Explainer** | Currently a monitored trip only fires binary `trip_departed` and `trip_arrived`. If a 20-minute commute takes 55 minutes, nothing happens until manual check-in. | On-device progress-ratio & quantile delay detector comparing elapsed time and remaining distance against the user's calibrated baseline for that origin→destination corridor. | **Assistive only:** Prompts the traveler with a calm *"Running late? Send a Pulse Moment"* or reminds them to check in — **never** auto-triggers SOS. |
| **ML-B3** | **Improved Multi-Mode Travel Classifier (Driving / Transit / Walking / Stationary)** | `RuleBasedMotionClassifier` uses 3 fixed speed cutoffs (`2.5`, `9`, `23` km/h). Slow city traffic (<23 km/h) misclassifies driving as cycling; a single GPS glitch triggers `_drivingAlertSentThisSession = true`. | Calibrated tree-based classifier (LightGBM / Extra Trees / Random Forest) using sliding-window speed quantiles, acceleration variance, heading stability, stop-and-go ratios, and (optionally later) low-power accelerometer variance. | Displays probabilistic estimate ("Likely Driving") with uncertainty; never builds driver insurance risk scores or punitive tracking. |
| **ML-B4** | **Connectivity-Aware Journey Reliability Estimator** | While commuting through dead zones (tunnels, basements, rural stretches), users aren't warned that Wi-Fi/cellular loss may delay arrival alerts. | On-device classifier estimating likelihood of sync interruption during a trip based on current signal/reconnect history and local trip progress. | Prompts user to confirm local check-in or pre-notify circle before entering known low-connectivity segments; never fabricates delivery. |

---

## Domain C — Personalization Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-C1** | **Personalized Check-In Preset & Reminder Timing** | `SafetyCenterScreen:338–343` shows static hardcoded check-in chips (`1m`, `15m`, `30m`, `60m`) regardless of user habits or time of day. | Lightweight on-device Bayesian / exponential-decay frequency model recommending the user's most-used check-in durations and smart pre-deadline reminder lead times (e.g., remind 3 min early if user often checks in right at deadline). | Strictly opt-in suggestions; user always taps to start or cancel any timer. |
| **ML-C2** | **Context-Aware Pulse Moment Quick-Suggestion Ordering** | `PulseMomentSheet` always displays the same static 4 presets in fixed order. | Lightweight local contextual ranker (e.g., linear / LinUCB with strict guardrails) reordering the 4 existing presets based on context (e.g., `"I've arrived"` first right after entering a Safe Zone; `"Running late"` first during an overdue trip). | Zero text generation or manipulation; only reorders user's own static quick-reply chips locally. |

---

## Domain D — Safe Zone Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-D1** | **Uncertainty-Aware Geofence Boundary Filter (False-Alert Reduction)** | `GeofenceEvaluator` has **zero hysteresis on polygons** and a fixed `12m` buffer on circles + fixed 2-fix debounce (`GeofenceTransitionTracker:111`). Indoor GPS drift near a university or home polygon edge still triggers repeated false exit/enter alerts. | Probabilistic / conformal boundary-crossing classifier combining signed distance to polygon/circle edge, `accuracyMeters`, consecutive trajectory coherence, speed, and heading vector relative to boundary normal to compute $P(\text{true crossing})$. | High-recall safety bias: filters obvious stationary indoor jitter while keeping real sustained departures prompt; user can adjust sensitivity or disable ML filtering per zone. |
| **ML-D2** | **Adaptive Per-Zone Boundary Calibration (Drift Learning)** | User-drawn polygons/circles often clip a building entrance or parking lot where GPS drifts 25–40m indoors. | Local incremental drift estimator tracking repeated rapid exit→re-enter bounce events (<3 min) per zone and suggesting a user-approved buffer adjustment (e.g., *"GPS drifted 18m outside Home twice — expand buffer?"*). | **Human-in-the-loop:** Suggests adjustments; never silently reshapes a user's drawn Safe Zone without explicit confirmation. |

---

## Domain E — Emergency Communication Intelligence

> **Hard Safety Boundary:** Emergency SOS creation, 5-second countdown, manual trigger, encryption, and delivery truth **MUST remain 100% deterministic and independent of ML**. No ML model may ever trigger, suppress, delay, or alter an Emergency SOS.

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-E1** | **Adaptive Offline-Queue Retry & Sync Health Predictor** | `OfflineSyncQueueService:28–31` uses blind static exponential backoff (`1, 2, 4, 8, 16, 32, 60s`), and `RealtimeSyncController` uses fixed reconnect timers without predicting transient LAN/Wi-Fi flaps. | Lightweight online predictor estimating short-term delivery probability and optimal retry timing for **non-SOS** queued items (location pings, alerts), while keeping SOS on highest-priority immediate retry on any connectivity restoration. | **SOS is strictly exempt** from any ML throttling or deferral; SOS always has deterministic top priority and honest 5-stage delivery reporting. |
| **ML-E2** | **Non-Emergency Delivery Latency & Sync Failure Diagnostics** | Users see `"Offline"` or `"Queued"` only after requests time out. | Local anomaly/trend detector spotting recurring sync failures (e.g., laptop backend IP changed on Wi-Fi, Doze killing WebSocket) and surfacing a plain-language recovery card (e.g., *"Laptop server unreachable for 3 tries — check Local Server Address"*). | Purely diagnostic; never falsifies delivery status. |

---

## Domain F — Notification Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-F1** | **Repetitive / Noisy Non-Emergency Alert Suppression & Grouping** | `LocalNotificationService` only deduplicates exact `dedupKey` strings in a 200-entry RAM set. Repeated driving starts, bouncing zone exits, or rapid sequential alerts from the same trip can cause alert fatigue. | On-device calibrated classifier + cooldown/grouping policy scoring alert usefulness vs fatigue for **non-emergency** notifications (bundling low-urgency updates while passing high-priority arrivals/departures cleanly). | **Emergency SOS, Overdue Check-Ins, and Pending Join Approvals bypass ML suppression 100% of the time.** |
| **ML-F2** | **User-Feedback-Driven Notification Relevance Learning** | All circles and alert types share one flat notification channel (`shieldpulse_safety_alerts`) with zero adaptation to what the user actually taps vs dismisses. | Opt-in local contextual preference model (logistic regression / Thompson sampling over coarse event categories, never message text) suggesting mute/digest rules per zone or alert type. | User explicitly approves any suggested rule; zero silent silencing of safety events. |

---

## Domain G — Battery & Resource Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-G1** | **Battery-Drain Forecaster & Low-Power Protection Advisor** | `SafetySignalSnapshot.batteryPercent` is not yet wired, and GPS polling stays at fixed high accuracy even at 12% battery. | Local linear/ridge regression forecasting remaining protection hours under current GPS + WebSocket duty cycle, recommending switching to power-saving cadence before battery dies mid-journey. | User-controlled; automatically surfaces honest low-battery attention warning in `RuleBasedSafetyDecisionEngine` once `battery_plus` is added. |
| **ML-G2** | **Device-Tier Adaptive Model Selection** | Budget Android phones (low RAM / older ARM CPUs) struggle with heavy inference or high-frequency sensor loops. | Deterministic + lightweight runtime profiler selecting micro-models (e.g., pure-Dart decision trees <50 KB) on constrained devices and richer GBDT/TFLite models on capable devices. | Ensures smooth UI and zero ANRs on low-resource Android hardware. |

---

## Domain H — Privacy Intelligence

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-H1** | **Local Privacy Exposure & Sharing-Anomaly Advisor** | Users can accidentally leave Live GPS sharing enabled for 14 hours after finishing a 20-minute trip. | Lightweight local anomaly detector noticing when live GPS sharing stays active far outside the user's typical duration or hours after a trip ended, sending a gentle local nudge (*"Location sharing has been on for 4 hours — keep sharing or turn off?"*). | 100% on-device; promotes **data minimization**; never silently turns off sharing during an active SOS. |
| **ML-H2** | **Plain-Language Privacy & Data-Access Transparency Summary** | Technical phrases like `AES-256-GCM`, `X25519`, `key_version: 2`, and `AAD` are accurate but opaque to non-technical family members. | Deterministic template + lightweight local state summarizer generating clear, honest weekly/on-demand privacy summaries (*"You shared live location 3 times (1h 12m total) with 1 circle. 0 raw coordinates stored on server."*). | Honest, deterministic counts — zero LLM hallucination risk! |

---

## Domain I — Accessibility & Human Interaction

| ID | Opportunity | Problem in Current Code | Local ML Role | Safety / Privacy Guardrail |
|---|---|---|---|---|
| **ML-I1** | **Plain-Language Technical State Explainer** | Complex compound states (e.g., GPS accuracy `85m` + WebSocket `connecting` + `key_version` rotating + 1 queued event) can confuse stressed users. | Lightweight rule + decision-tree state-diagnosis mapper translating multi-signal failure combinations into one calm, actionable sentence and single recovery CTA. | Strictly deterministic/interpretable mapping; never invents reassuring claims when offline. |
| **ML-I2** | **Context-Sensitive Accessibility Recommendations** | Users with large font scaling or frequent mistaps may benefit from Reduced Motion or simplified check-in flows. | Strictly opt-in local heuristic detecting OS `textScaleFactor >= 1.4` or repeated back-and-forth navigation to suggest helpful accessibility toggles (never auto-changing UI without consent). | Respects user autonomy; zero hidden UI dark patterns. |

---

## Domain J — Research-Level Opportunities (Explicitly Scoped)

1. **Uncertainty-Calibrated Zero-Knowledge Geofencing on Low-Resource Android:** Combining **Adaptive Conformal Prediction** with custom user-drawn **irregular polygons** under E2EE constraints (zero server visibility, zero cloud map-matching).
2. **Privacy-Preserving Local-Only Personalized ETA via Conformalized Quantile Regression:** Producing statistically valid arrival-time intervals solely from a single user's sparse, non-IID local trip history without federated cloud aggregation.
3. **Human-in-the-Loop Safety Assistance Without Silent Escalation ("Assistive Safety Bounds"):** Formalizing an architecture where ML models calibrate *uncertainty* and *attention nudges* while deterministic cryptographic/state machines govern SOS delivery truth.
4. **Energy-Bounded Adaptive GNSS Scheduling Driven by Distance-to-Safe-Zone & Uncertainty:** Extending classical EnTracked/RAPS/SensLoc specifically for **personal safety circles with arbitrary user-drawn polygons** and offline-first sync queues.
5. **Privacy-Preserving Contextual Notification Governance for E2EE Family Circles:** Preventing alert fatigue after client-side decryption without leaking interaction behavior or plaintext alert categories to any server.

---

## Explicitly NOT Recommended (Rejected ML Ideas)

| Rejected Idea | Why ShieldPulse Must NOT Build It |
|---|---|
| **ML-triggered silent SOS ("auto-detect danger")** | Unacceptable false-positive panic and false-negative liability; violates *"The application assists; the human decides."* |
| **Driver risk scoring / harsh-braking surveillance (Life360/Arity style)** | Turns a trusted safety app into punitive family surveillance; contradicts ShieldPulse's human-centered privacy identity. |
| **Server-side trajectory clustering / home-work inference** | Directly violates zero-knowledge E2EE; requires decrypting locations on the server. |
| **NLP / sentiment mining on Pulse Moments or emergency notes** | Invasive profiling of private family messages and sensitive medical notes. |
| **Deep learning (Transformers / LSTMs / LLMs) on-device for v1** | Massive APK bloat (20–100+ MB), battery/thermal drain on budget Android phones, poor interpretability, and inferior accuracy vs regularized trees on small personal tabular datasets. |
| **Cross-member behavioral profiling** | Learning hidden routines of *other* circle members from their shared pings without their consent is surveillance. |
