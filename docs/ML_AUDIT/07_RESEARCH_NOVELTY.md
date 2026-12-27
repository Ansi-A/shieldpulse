# 07 — Research Novelty, Prior Art & Academic Publication Blueprint

**Intellectual Honesty Standard:** Never claim *"world's first"* without exhaustive patent/literature clearance. Below we strictly distinguish **(A) Established Prior Art**, **(B) Commercial & Patent Landscape**, **(C) Genuine Research Gaps**, and **(D) Potentially Novel Contributions** testable with ShieldPulse.

---

## 1. Prior Art & Commercial/Patent Landscape

### 1.1 Commercial Products
| Product | ML / Intelligence Capabilities | Architectural / Privacy Trade-Off vs ShieldPulse |
|---|---|---|
| **Life360 (+ Arity)** | Place Alerts (geofencing), Driving Summaries (speed, harsh braking, phone use), Crash Detection + Emergency Dispatch. | **Cloud-centric plaintext telemetry:** Relies on centralized servers & third-party mobility analytics (Arity) processing billions of miles of plaintext GPS/driving data. Cannot operate zero-knowledge or offline-local. |
| **Apple Find My** | End-to-end encrypted location sharing, Bluetooth crowdsourced finding, OS-native geofencing alerts, satellite Emergency SOS. | **Proprietary Apple ecosystem lock-in:** Closed iOS hardware/OS APIs; not open/portable to Android-first local/self-hosted architectures; does not expose user-drawn arbitrary polygon safe zones or transparent local conformal ETA models. |
| **Google Personal Safety** | On-device Car Crash Detection (IMU + audio ML), Safety Check timers, Emergency Sharing. | **Single-device / Google account centric:** Crash detection requires Pixel/proprietary OEM sensor pipelines; lacks zero-knowledge E2EE trusted safety circles with custom user-drawn polygons and local-only personalization. |

### 1.2 Established Academic & Patent Foundations (What Is NOT Novel Alone)
- **Kalman filtering & tree-based GPS noise/transport-mode classification:** Widely studied for 15+ years (Microsoft GeoLife 2008–2012, SHL Recognition Challenge 2018–2024, ExtraSensory 2017). **Not novel on its own.**
- **Adaptive GPS duty-cycling for battery savings:** Pioneered by *EnTracked* (Kjærgaard et al., MobiSys), *RAPS* (Paek et al., MobiSys), and *SensLoc* (Kim et al., SenSys). **Not novel on its own.**
- **Predictive geofencing & multimodal crash detection patents:** Extensively patented by Apple, Google, Life360, and telematics providers (predictive boundary arrival using routing/trajectory vectors; IMU + audio crash detection). **Avoid claiming novelty in generic predictive geofencing or crash detection.**
- **Federated Learning & Differential Privacy for traffic ETA:** Well-established in ITS/IoV literature (hierarchical FL, personalized FL with DP). **Not novel as a general concept.**
- **Conformal Prediction & Adaptive Conformal Inference (ACI):** Established statistical framework (Vovk et al.; Gibbs & Candès 2021 for non-exchangeable time series). **The base math is established; its domain-specific integration under zero-knowledge mobile safety constraints is where real research gaps exist.**

---

## 2. Five Most Promising Potentially Novel Research Directions

> *Claim discipline:* Each direction below is positioned as a **novel architectural synthesis and empirical contribution** addressing documented gaps in the literature — not an unverified "world's first" claim.

### Research Direction 1 — Uncertainty-Calibrated Zero-Knowledge Polygon Geofencing on Low-Resource Android
- **Genuine Research Gap:** Most geofencing papers assume (a) simple circular radii, (b) cloud map-matching, or (c) high-rate IMU sensor fusion. In contrast, real families draw **irregular custom polygons** (universities, narrow campuses, apartment blocks) on **budget Android phones** under **zero-knowledge E2EE** (no server map-matching, no cloud history). Indoor multipath near irregular polygon edges causes severe alert flapping.
- **Potential Novel Contribution:** Combining **Adaptive Conformal Spatial-Uncertainty Gating** with **signed distance to arbitrary user-drawn polygons** and a lightweight (<80 KB) pure-Dart tree quality scorer — evaluated strictly on-device with zero server visibility.
- **Draft Paper Title:** *"Zero-Knowledge Uncertainty-Aware Polygon Geofencing: Reducing False Safety Alerts on Low-Resource Android Devices via Adaptive Conformal Gating"*
- **Measurable Hypothesis ($H_1$):** Compared against fixed accuracy + consecutive-sample debounce (`GeofenceTransitionTracker`), conformal spatial gating reduces indoor/edge false exit-enter alerts by **>= 60%** while keeping median true-departure detection latency overhead **<= 15 seconds** and CPU/memory overhead **< 1 ms / < 500 KB**.

---

### Research Direction 2 — Strictly Local-Only Personalized ETA Intervals via Hierarchical Bayesian Shrinkage + Adaptive Conformal Inference
- **Genuine Research Gap:** Nearly all privacy-preserving ETA literature relies on **Federated Learning** (which still requires a central aggregator, cellular uploads, and struggles with non-IID individual routes). For personal safety circles, users repeat a small set of corridors (*Home ↔ University ↔ Work*) and care more about an **honest arrival window** than a brittle point estimate.
- **Potential Novel Contribution:** A **zero-federation, strictly single-device ETA framework** that blends a small public-trained prior with local Hierarchical Bayesian corridor shrinkage and Adaptive Conformal Inference (ACI) — achieving calibrated arrival windows (e.g., 90% empirical coverage) after just 5–10 local trips with **zero gradient or trajectory transmission**.
- **Draft Paper Title:** *"Zero-Federation Personalized Arrival Windows: Single-Device Hierarchical Bayesian & Conformal ETA Calibration for Personal Safety Applications"*
- **Measurable Hypothesis ($H_2$):** After 10 personal corridor trips, local Hierarchical Bayesian + ACI reduces ETA MAE by **>= 30%** vs global distance/speed priors while maintaining **85–95% empirical arrival-window coverage** across weekday/weekend traffic shifts without ever transmitting data off-device.

---

### Research Direction 3 — Assistive Safety Architecture: Formal Separation of Calibrated ML Uncertainty from Deterministic Emergency Delivery Truth
- **Genuine Research Gap:** Personal safety apps either avoid ML completely (rigid, noisy rules) or embed opaque ML into emergency workflows (risking silent false escalations or false reassurance). There is limited systems/HCI research formalizing **human-in-the-loop safety boundaries** for offline-first E2EE safety systems.
- **Potential Novel Contribution:** A verifiable design pattern and empirical user-trust study comparing deterministic-only alerts vs **uncertainty-transparent assistive nudges** (explicitly separating GPS freshness, ML confidence, offline queue state, and deterministic 5-stage SOS receipts).
- **Draft Paper Title:** *"The Application Assists, The Human Decides: Separating Probabilistic Context Intelligence from Deterministic Emergency Truth in Zero-Knowledge Safety Apps"*
- **Measurable Hypothesis ($H_3$):** Displaying explicit confidence bounds & honest offline delivery states (never conflating GPS presence or ML estimates with "Safe") increases user comprehension of emergency status and reduces user-reported false-alarm anxiety without slowing time-to-SOS initiation.

---

### Research Direction 4 — Polygon-Boundary-Aware Energy-Bounded GNSS Scheduling for Offline-First Safety Circles
- **Genuine Research Gap:** Classical EnTracked/RAPS/SensLoc optimize trajectory reconstruction error or semantic place detection, **not** the asymmetric safety utility of **user-drawn Safe Zone boundaries + active Monitored Trips + battery survival to destination**.
- **Potential Novel Contribution:** A battery-bounded adaptive GNSS sampling policy whose sampling interval dynamically scales with **time-to-boundary-crossing** ($\text{signed\_dist} / v_{\max}$) and **predicted remaining battery horizon**, verified on mid-range/low-end Android devices.
- **Draft Paper Title:** *"Boundary-Aware Energy-Bounded GNSS Scheduling for Privacy-Preserving Personal Safety Circles"*
- **Measurable Hypothesis ($H_4$):** Boundary-aware adaptive scheduling reduces foreground location battery consumption by **>= 35–50%** during mixed stationary/commute days compared to fixed 10s high-accuracy polling, with **< 10s** degradation in Safe Zone crossing detection latency.

---

### Research Direction 5 — Privacy-Preserving Post-Decryption Notification Governance for E2EE Family Safety Circles
- **Genuine Research Gap:** Existing mobile notification-management ML models assume OS-level cross-app logs or cloud-side ranking. In an E2EE safety circle, **alerts arrive as opaque ciphertexts** and can only be inspected *after client-side decryption*, where emergency alerts must never be suppressed while repetitive zone/driving noise must be tamed.
- **Potential Novel Contribution:** A **post-decryption, local-only notification governance layer** combining hard safety bypass rules (SOS/overdue check-ins always pass) with a lightweight calibrated fatigue/grouping filter learned solely from coarse local interaction counts (never plaintext prose).
- **Draft Paper Title:** *"Post-Decryption Notification Governance: Mitigating Alert Fatigue in End-to-End Encrypted Personal Safety Circles"*
- **Measurable Hypothesis ($H_5$):** Post-decryption fatigue filtering reduces repetitive non-emergency notifications by **>= 40%** while preserving **100% pass-through recall** on SOS, overdue check-ins, and verified trip arrivals.
