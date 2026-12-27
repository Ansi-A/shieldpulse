# 01 — Executive Findings: Quietpane / ShieldPulse Adversarial Audit

**Audit Date:** 2026-12-28  
**Repository:** `/home/muhammadsalman/Documents/SheildPulse` (Note: **no `.git` directory exists**; all evidence comes from direct inspection of current source files and live test execution.)  
**Mode:** Investigation-only. Zero source, schema, or configuration files were modified.

---

## 1. Release Readiness Verdict: **DO NOT SHIP YET (P0 Blockers Present)**

While Quietpane/ShieldPulse demonstrates strong core cryptographic primitives (X25519 + HKDF + AES-256-GCM), clean separation of location telemetry from emergency status (`SP-001`), and good idempotency (`SP-002`), this adversarial audit uncovered **9 Critical** and **21 High** code-verified defects in cross-feature interactions, emergency delivery reliability, cryptographic key lifecycle, SMS authentication, and UI honesty.

Executing the **full** test suite (all 8 Flutter test files + all 9 backend test files) rather than the 4-file subset used in prior verification also exposed **2 failing Flutter tests** (`130 passed, 2 failed` out of 132 executed test cases), including a live `RenderFlex` overflow on `DashboardScreen` (`dashboard_screen.dart:2232:44`).

---

## 2. Top 10 Highest-Risk Findings (Must Fix Before Field Release)

| ID | Domain | Severity | Confidence | Summary |
| :--- | :--- | :--- | :--- | :--- |
| **QP-ADV-001** | SOS / Watchdog | **Critical** | Confirmed | Single removed/departed user with a circle-scoped timed check-in throws unhandled `HTTPException(403)` inside `process_overdue_check_ins()`, permanently bricking **both** overdue check-ins AND Dead-Man's Switch for **every user on the server** (`safety.py:95-99, 1050-1055`, `main.py:27-34`). |
| **QP-ADV-002** | Security / E2EE | **Critical** | Confirmed | `requires_key_rotation` is **not** durably persisted in Postgres, is lost on owner disconnect/backend restart, and the backend continues accepting old-key ciphertexts indefinitely (`circles.py:772`, `models/circle.py:28-71`). |
| **QP-ADV-003** | Security / SMS | **Critical** | Confirmed | `SmsLocationPingProtocol` has a 21-minute replay window with zero nonce/replay cache, zero sender binding/allowlist, raw AES key reuse, and 72-bit truncated HMAC — anyone observing one SMS can redirect victim GPS to an attacker SIM every 45s (`SmsLocationPingReceiver.kt:48-123, 200-273`). |
| **QP-ADV-004** | SOS / Sync | **Critical** | Confirmed | Reconnecting recipients (`WS connected`) skip `safetyController.refreshAll()` when `delivered == 0`, so offline guardians **never** fetch missed SOS alerts, never receive notifications, and never send `/deliver` receipts (`realtime_sync_service.dart:238-253`). |
| **QP-ADV-005** | SOS / Hardware | **Critical** | Confirmed | Background/screen-off Covert Hardware SOS is silently dropped forever when offline (no outbox persistence), burns `bg_sos_count` on failed attempts, and skips SMS fallback on the 5th trigger (`QuietpaneHardwareTriggerService.kt:384-481`). |
| **QP-ADV-006** | SOS / Dead-Man | **Critical** | Confirmed | Signing out during an active SOS/Trip never disarms Dead-Man's Switch before clearing JWT → fires a false `"FORCED POWER-OFF"` emergency 75s after logout; low-battery `shutdown-gasp` fires a RED emergency alarm; `deadman_battery_loss` can never be resolved (`deadman_heartbeat_controller.dart:51-55`, `safety.py:1164-1208`). |
| **QP-ADV-007** | SOS / Offline UI | **Critical** | Confirmed | Offline SOS resolution falsely marks the user **Green ("Checked In Safe")** in UI without server confirmation, clobbers sibling SOS alerts, and can deadlock `OfflineSyncQueueService` (`safety_controller.dart:297-305, 822-896`, `offline_sync_queue.dart:118-138`). |
| **QP-ADV-008** | GPS / Zones | **Critical** | Confirmed | Guardian-side peer zone notifications use a timeless `dedupKey: 'peer-zone:<uid>:<zid>:<dir>'` against `LocalNotificationService._recentDedupKeys` (which has no TTL), permanently silencing **all repeat** Guardian zone alerts for the rest of the session (`encrypted_map_controller.dart:1622`, `local_notification_service.dart:60-68`). |
| **QP-ADV-009** | UX / Emergency | **Critical** | Confirmed | Cold-start notification tap `routePayload` (`/safety`, `/maps`) is discarded because `app_router.dart` redirects `/splash` unconditionally to `/dashboard` after auth completes (`local_notification_service.dart:96-99`, `app_router.dart:86-110`). |
| **QP-ADV-010** | Business Logic / Privacy | **High** | Confirmed | Deleting a circle triggers SQL `ON DELETE SET NULL` on `SafetyEvent.circle_id`, turning private circle-scoped SOS alerts into **GLOBAL** alerts visible to unrelated circles (`models/safety.py:44-49`, `safety.py:945-951`). |

---

## 3. Severity Distribution (Genuine Defects vs Optional Improvements)

- **Genuine Defects:** **44** total (**9 Critical · 21 High · 11 Medium · 3 Low**) — catalogued in [`11_NEW_BUG_REGISTER.md`](./11_NEW_BUG_REGISTER.md).
- **Optional Product Improvements:** **6** distinct UX/product refinements separated cleanly in [`08_PRODUCT_RULES_AND_TRUST_AUDIT.md`](./08_PRODUCT_RULES_AND_TRUST_AUDIT.md) and [`12_PRIORITIZED_ROADMAP.md`](./12_PRIORITIZED_ROADMAP.md).
- **Verified Non-Issues:** `android:allowBackup="false"`, active-member RBAC on `/location`, `/zones`, `/alerts`, `/audio-clues`, WS `?token=` rejection, `SP-001` location-vs-safety decoupling, and distinct-guardian simultaneous SOS acknowledgement.

---

## 4. Document Index

1. [`01_EXECUTIVE_FINDINGS.md`](./01_EXECUTIVE_FINDINGS.md) — Executive summary & release verdict.
2. [`02_PREVIOUS_FIX_VERIFICATION.md`](./02_PREVIOUS_FIX_VERIFICATION.md) — Independent audit of Batches 1–4 + full test reconciliation.
3. [`03_BUSINESS_LOGIC_AUDIT.md`](./03_BUSINESS_LOGIC_AUDIT.md) — Multi-circle, concurrency, and state-transition flaws.
4. [`04_SOS_AND_EMERGENCY_AUDIT.md`](./04_SOS_AND_EMERGENCY_AUDIT.md) — End-to-end emergency lifecycle & authoritative-truth audit.
5. [`05_SECURITY_AND_PRIVACY_AUDIT.md`](./05_SECURITY_AND_PRIVACY_AUDIT.md) — Crypto, SMS protocol, native storage, RBAC, and privacy boundary.
6. [`06_GPS_AND_LOCATION_AUDIT.md`](./06_GPS_AND_LOCATION_AUDIT.md) — Freshness, clock skew, geofencing, SMS pins, and multi-device agreement.
7. [`07_UX_AND_INTERACTION_AUDIT.md`](./07_UX_AND_INTERACTION_AUDIT.md) — Screen-by-screen audit, false reassurance, contrast, overflow, and deep links.
8. [`08_PRODUCT_RULES_AND_TRUST_AUDIT.md`](./08_PRODUCT_RULES_AND_TRUST_AUDIT.md) — "Safety without surveillance" alignment & consent gaps.
9. [`09_ML_AND_INTELLIGENCE_AUDIT.md`](./09_ML_AND_INTELLIGENCE_AUDIT.md) — All 4 on-device LightGBM models, NaN safety, fallbacks, and determinism.
10. [`10_ADVERSARIAL_SCENARIO_MATRIX.md`](./10_ADVERSARIAL_SCENARIO_MATRIX.md) — 32 cross-feature adversarial scenarios with expected vs actual behavior.
11. [`11_NEW_BUG_REGISTER.md`](./11_NEW_BUG_REGISTER.md) — Complete indexed register of all 44 verified findings (`QP-ADV-001`..`QP-ADV-044`).
12. [`12_PRIORITIZED_ROADMAP.md`](./12_PRIORITIZED_ROADMAP.md) — Minimal, testable P0→P3 remediation plan.
