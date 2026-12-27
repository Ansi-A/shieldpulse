# 09 — Model Evaluation, Safety Guardrails & Failure Modes

---

## 1. Rigorous Evaluation Metrics & Acceptance Gates

Every model must pass **user-separated** and **time-separated** offline validation AND physical Android device testing before enabling by default.

| Model | Primary Offline Metrics | Calibration / Safety Metrics | Minimum Release Gate (vs Existing Deterministic Baseline) |
|---|---|---|---|
| **ML-A1 (GPS Quality)** | PR-AUC, F1 (unreliable class), Precision @ 90% Recall | **ECE (Expected Calibration Error) < 0.05**, Brier score | Rejects >= 70% of real multipath jumps while discarding < 2% of valid outdoor fixes. |
| **ML-D1 (Geofence Filter)** | False-Alert Rate (FAR per stationary hour near boundary), Recall on true exits/entries | Detection latency median & p95 (seconds), Conformal coverage | Cuts indoor/edge false alerts by >= 50% vs `GeofenceTransitionTracker`, keeps true-exit recall >= 99%, p95 latency increase <= 25s. |
| **ML-B3 (Travel Mode)** | Macro-F1 across `{Stationary, Walking, Cycling, Driving}`, Driving Precision/Recall | **ECE < 0.06**, Mode-flicker rate (transitions/hour during steady travel) | Improves Driving F1 in urban traffic (<25 km/h) by >= +10 pts and reduces mode flickering by >= 50%. |
| **ML-B1 (Local ETA)** | **MAE (minutes)**, **RMSE (minutes)**, MAPE | **Empirical 90% Interval Coverage** (target 85–95%), Mean Interval Width (sharpness) | Beats straight-line speed prior MAE by >= 25% after 10 personal corridor trips without under-covering (<80%). |
| **ML-B2 (Delay Detector)** | Precision & Recall on true significant delays (>1.5× baseline) | False-nudge rate per 10 normal trips | <= 1 unnecessary "Running late?" nudge per 10 normal trips. |
| **ML-F1 (Notification Filter)** | Unnecessary-alert reduction rate, user usefulness score | **100% Pass-Through Recall on Emergency SOS, Overdue Check-Ins, Join Approvals** | Zero missed emergency/critical notifications (enforced structurally by hard bypass, verified by unit tests). |
| **ML-A4 / ML-G1 (Battery)** | Battery drain MAE (`%/hr`), Energy saved (`mAh/hr`) | Zone-crossing latency regression | >= 30% battery savings during mixed days with <= 10s boundary latency impact. |

---

## 2. Comprehensive Failure Modes & Mandatory Mitigations

| Risk / Failure Mode | Concrete Real-World Scenario | Mitigation & Safe Fallback |
|---|---|---|
| **1. Over-Filtering Suppresses Real Departure (`ML-A1` / `ML-D1`)** | User leaves NUTECH University quickly in a car under cloudy skies (`accuracy = 45m`), and the ML filter thinks it's noise. | **Hard deterministic safety override:** If 2 consecutive fixes are $> \max(150\text{m}, 3 \times \text{accuracy})$ outside the polygon/circle, bypass ML suppression and emit the exit event immediately. |
| **2. Domain Shift from Public Datasets (`GeoLife` Beijing 2010 → Modern Android Pakistan 2026)** | Older GPS loggers had different error distributions; local road congestion & motorbike speeds (`20–50 km/h`) differ from Beijing/UK cycling/driving splits. | Treat public datasets strictly as **base priors**; perform mandatory **local physical Android field calibration** (walking, motorbike, car, indoor campus edges) and expose calibrated uncertainty (`"Moving (~28 km/h)"`) when uncertain. |
| **3. Cold-Start Overconfidence (`ML-B1` ETA)** | User starts a brand-new trip corridor with 0 past trips and model predicts an overly tight 2-minute ETA window. | Require $N \ge 5$ completed trips before switching from wide prior interval to personal conformal intervals; explicitly display `"Learning this route (2/5 trips)"`. |
| **4. Poisoned Personal Baseline (`ML-B1` / `ML-D2`)** | User forgets to end a trip after stopping at a café for 2 hours, creating a 140-minute outlier trip that ruins future ETAs. | Auto-detect anomalous stops / apply **Huber/median robust estimators** ignoring trips $> 3 \times \text{IQR}$ from median; let user exclude or delete any trip from local history. |
| **5. Account Switching Data Leakage (Multi-User Phone)** | User A logs out and User B logs in on the same Android phone; User A's learned corridor ETAs or zone bounce stats leak into User B's session. | Scope every local personalization table by `user_id` and clear in-memory ML state on `logout()` (extending `SP-007` isolation guarantees). |
| **6. Misleading "Safe" Reassurance** | ML predicts "Low risk / On schedule", causing family members to ignore a genuine problem or assume the phone is online. | **Never output a "Safe" safety status from ML.** ML outputs are strictly informational estimates (`"Expected 18:20–18:32"`, `"Likely driving"`, `"Low GPS confidence"`) visually separated from deterministic Safety Status. |
| **7. Battery / Thermal Regression from ML** | Poorly tuned sensor loops or heavy model runtimes drain more battery than the adaptive scheduler saves. | Pure-Dart tree/linear models (`< 0.5 ms` once per 10s fix) have negligible CPU impact (<0.01% duty cycle); benchmark real Android battery drain before shipping any sensor-fusion upgrade. |
| **8. Silent Personalization Drift / Stale Models** | User moves to a new city or changes commute vehicle (walking → car); old local priors give wrong ETAs. | Use **exponential recency decay** ($\lambda \approx 0.85$–$0.92$) + rolling 60–90 day retention + 1-tap *"Reset learned patterns"* button in `You → Smart Assistance`. |
| **9. Corrupt / Tampered Model File** | Corrupted asset or interrupted local download crashes inference on startup. | Verify SHA-256 checksum on load; catch all inference exceptions and fall back transparently to existing deterministic v1 engines (`RuleBasedMotionClassifier`, `GeofenceTransitionTracker`). |
| **10. Scope Creep into Surveillance** | Pressure to add "unsafe driving scores", "frequent visited places profiling", or "peer anomaly tracking". | Codify an explicit **Anti-Surveillance Charter**: ML runs only on the **device owner's own signals** with **opt-in consent**, **zero server upload**, and **zero punitive scoring** of family members. |
