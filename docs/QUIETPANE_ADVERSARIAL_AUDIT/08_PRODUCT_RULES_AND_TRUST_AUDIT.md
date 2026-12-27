# 08 — Product Rules & Trust Audit ("Safety Without Surveillance")

This audit separates **genuine consent/trust defects** from **optional product improvements**.

---

## 1. Genuine Product & Consent Defects

### QP-ADV-034C — Privacy Promise Contradiction: Auto-Starting GPS & Broadcasting to ALL Circles Simultaneously
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `privacy_onboarding_screen.dart:58-60`, `welcome_screen.dart:83`, `circle_detail_screen.dart:404-409, 486`, `encrypted_map_controller.dart:1697-1715`
- **Evidence:**
  - `privacy_onboarding_screen.dart:58-60` promises: *"Location sharing is opt-in — GPS starts off. You choose when to share live location with a specific circle..."*
  - In reality, tapping **"Open Live Circle Map"** in `CircleDetailScreen` (`L404-409`) passes `autoStartSharingIfPermitted: true`, silently turning live GPS ON and persisting it!
  - `_publishFixToAllSyncedCircles` (`L1697-1715`) broadcasts your live GPS to **EVERY** active synced circle simultaneously — there is no per-circle sharing control.
  - Meanwhile, `welcome_screen.dart:83` says *"One QR scan starts instant two-way sharing"*, contradicting the opt-in guide.
- **User Impact:** Users who think they are sharing only with "Family" are unknowingly broadcasting live GPS to "Work" or "College" circles, and simply viewing the map enables live tracking.
- **Recommended Correction:** Remove `autoStartSharingIfPermitted: true` from `"Open Live Circle Map"` and add either per-circle sharing toggles or an unmistakable disclosure listing every circle receiving your GPS (`"Sharing with: Family, Work"`).
- **Suggested Regression Test:** Widget test tapping `"Open Live Circle Map"` asserting `isSharingLive` remains `false` until explicitly toggled ON.

---

## 2. Optional Product Improvements (Clearly Separated From Bugs)

| # | Improvement | Problem It Solves | Minimal Recommended Change |
| :--- | :--- | :--- | :--- |
| **IMP-01** | **Time-Limited Sharing Presets** (`1h / 4h / Until Trip Ends / Indefinite`) | Currently live sharing auto-resumes forever across restarts (`encrypted_map_controller.dart:383-384`), causing users to forget tracking is on days later. | Add an optional `sharingExpiresAt` timer when turning Live GPS On with a visible countdown chip. |
| **IMP-02** | **Offline Capability Explainer** | Users do not clearly understand which features work offline (GSM SMS Fallback, Offline SMS Ping, queued SOS) vs require internet (Live GPS, Safe Zones, Audio Clues, Delivery Receipts). | Add a compact 3-row "What Works Offline" card in Safety Center / Settings. |
| **IMP-03** | **Explicit "Protected Members Only" Safe Zone Toggle** | Safe Zones currently alert symmetrically (Guardian leaving notifies Protected member too). Families often want zones to monitor only Protected members. | Add a per-zone `monitorRoles` toggle (`All members` vs `Protected members only`). |
| **IMP-04** | **Pre-Permission Rationale Consistency** | `PermissionsReadinessCard` explains permissions well, but `startLiveSharing()` invokes OS location dialog directly without an inline rationale on first tap. | Show a 1-sentence rationale dialog before first-ever `requestPermission()`. |
| **IMP-05** | **Brand & Server Terminology Cleanup** | Settings says `"Connected to local server"` even over Cloudflare/production HTTPS, and some internal strings still say `"Quietpane"`. | Display actual server hostname and standardize user-visible branding. |
| **IMP-06** | **Explicit Account Deletion Flow in Settings** | Required for Play Store compliance and domestic-safety exit scenarios (`QP-ADV-026`). | Add `"Delete Account & Wipe Data"` in `YouScreen` backed by password-verified `DELETE /api/v1/users/me`. |
