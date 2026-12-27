# ShieldPulse — Product UX, Information Architecture & Implementation Plan

**Specification Version:** 1.0  
**Design Direction:** Monochrome, light-first (`#FFFFFF` / `#F5F5F5` / `#111111` / `#171717`), Google-inspired, semantic colors reserved strictly for safety states  
**Home Layout:** Hybrid Dashboard  
**Architecture Constraint:** Preserve 100% of existing Flutter + local FastAPI + SQLite + X25519/AES-256-GCM + WebSocket + Offline Queue engineering foundation (zero cloud hosting, zero Redis/Firebase, zero rewrite).

---

## 1. Current Flutter Routing Audit (`lib/core/router/app_router.dart`)

### Existing Routes (Before UX Phase)
- Public: `/splash`, `/login`, `/register`, `/profile-setup`
- 4-tab `StatefulShellRoute.indexedStack` (`MainNavigationShell`):
  - Branch 0: `/dashboard` (Home) + `/safety` (Safety Center)
  - Branch 1: `/circles` + `/circles/:circleId`
  - Branch 2: `/maps`
  - Branch 3: `/profile` (`ProfileSetupScreen(isOnboarding: false)`)

### Target Information Architecture (5 Primary Destinations)
- Public & Onboarding:
  - `/splash` → `SplashScreen` (session restore)
  - `/welcome` → `WelcomeScreen` (new calm monochrome intro; unauthenticated default landing)
  - `/login` → `LoginScreen` (restyled light-first monochrome, retains Server Switcher)
  - `/register` → `RegisterScreen` (restyled light-first monochrome)
  - `/profile-setup` → `ProfileSetupScreen(isOnboarding: true)` (with visibility explanation)
  - `/privacy-onboarding` → `PrivacyOnboardingScreen` (new concise 5-point privacy & consent introduction)
- 5-tab `StatefulShellRoute.indexedStack` (`MainNavigationShell`):
  - **Tab 0 — Home (`/dashboard`):** Hybrid Dashboard + sub-routes `/safety` (Safety Center / SOS / Check-Ins)
  - **Tab 1 — Map (`/maps`):** Live Map, Safe Zones, Monitored Journeys, Member Detail Sheet
  - **Tab 2 — Circles (`/circles`):** Circle List + `/circles/:circleId` (Details, QR, Approvals, Key Security)
  - **Tab 3 — Activity (`/activity`):** Unified Activity Timeline with filters (**All, Check-ins, Journeys, Places, Emergencies, Pulse Moments**), event detail sheet & Pulse Moment composer
  - **Tab 4 — You (`/you`):** Privacy Dashboard, Profile & Emergency Info editor (`/profile`), Location-Sharing Controls, Notification Settings, Device Security Identity, Appearance (Light/Dark/System), Accessibility (Reduced Motion), Local Server Config, Safe Logout

*(Backwards-compatible route aliases: `/dashboard` remains Home and `/profile` remains directly routable inside the You branch so existing deep links and notification payloads `/safety` and `/maps` continue working with zero breakage.)*

---

## 2. Screen-by-Screen Mapping

| Spec Section | Target Destination | Existing File(s) | Action |
|---|---|---|---|
| §6 Welcome | `/welcome` | *(new)* `features/auth/presentation/screens/welcome_screen.dart` | Create monochrome Welcome screen with Sign In, Create Account, Privacy reassurance & Server config |
| §7 Auth | `/login`, `/register`, `/splash` | `login_screen.dart`, `register_screen.dart`, `splash_screen.dart` | Restyle to monochrome light-first; keep all validation, error handling & Server Switcher |
| §8 Profile Setup | `/profile-setup`, `/profile` | `profile_setup_screen.dart` | Restyle to monochrome; add explicit visibility & ICE access explanation card |
| §9 Privacy Onboarding | `/privacy-onboarding` | *(new)* `features/auth/presentation/screens/privacy_onboarding_screen.dart` | Create clear explanation of GPS opt-in, E2EE, offline behavior, stop-sharing & optional next step |
| §10 Home | Tab 0 `/dashboard` | `dashboard_screen.dart` | Refactor into Hybrid Dashboard in exact §10 order: Greeting → Notifications → Safety Status → Compact Map Preview → Circle Member Summary → 4 Quick Actions → Recent Activity → Emergency SOS |
| §11–13 Map, Zones, Journeys | Tab 1 `/maps` | `encrypted_map_screen.dart` | Restyle chrome to crisp monochrome light-first; add map layer/overlay toggles, clearer freshness/accuracy pills, honest GPS uncertainty & unavailable vs offline distinction |
| §14–15 Circles & Invitations | Tab 2 `/circles`, `/circles/:id` | `circles_screen.dart`, `circle_detail_screen.dart`, `qr_invite_scanner_screen.dart` | Restyle to monochrome; clearly separate Owner vs Member permissions & explain removal + key rotation consequences |
| §16–17 Check-ins & SOS | `/safety` (from Home/Activity) | `safety_center_screen.dart` | Restyle to monochrome with restrained semantic red/amber/green; preserve 5s countdown, honest 5-state delivery, recipient Acknowledge & explicit resolve |
| §18 Pulse Moments | Sheet from Home / Activity | *(new)* `features/activity/presentation/widgets/pulse_moment_sheet.dart` | Send encrypted Pulse Moments (`alert_type: 'pulse_moment'`) to selected circle with presets & custom note; backed by existing E2EE encrypted alerts endpoint |
| §19 Activity Timeline | Tab 3 `/activity` | *(new)* `features/activity/presentation/screens/activity_screen.dart` | Unified timeline merging Safety Events + Decrypted Zone/Trip/Pulse alerts with 6 filters, tap-to-view Event Detail sheet, zero raw GPS pings |
| §20–21 You & Privacy Dashboard | Tab 4 `/you` | *(new)* `features/you/presentation/screens/you_screen.dart` | Grouped Privacy Dashboard (My Sharing, My Security, My Information, Preferences, Local Server & Safe Logout) |

---

## 3. Reusable Monochrome Component Library (`lib/core/widgets/sp_components.dart`)

To keep every screen consistent, calm, and accessible (minimum 48dp touch targets, semantic labels, reduced-motion aware):

1. `SpAvatar` — Monochrome circular initials avatar with optional semantic status ring.
2. `SpSurfaceCard` — Crisp `#FFFFFF` (light) / `#171717` (dark) bordered card (`#E5E5E5` / `#2A2A2A`, `16px` radius, `0` elevation).
3. `SpSectionHeader` — Consistent section title with optional trailing action button.
4. `SpStatusPill` — Non-color-only status indicator (icon + text + subtle semantic tint; supports Safety, Sharing, Connectivity, Freshness, and Delivery concepts independently per §31).
5. `SpBanner` — Unified actionable banner for Offline, Permission Denied, Error, and Info states with clear retry/recovery CTA.
6. `SpEmptyState` — Structured empty state answering: what belongs here, why it's empty, and what to do next (§33).
7. `SpTimelineRow` — Clean event list row with icon, title, subtitle, circle/status badge, and relative timestamp.
8. `SpSheetHandle` — Standard drag handle + header for modal bottom sheets.
9. `SpPrimaryButton` / `SpSecondaryButton` — Full-width accessible buttons with built-in loading spinner preventing double submits.
10. `SafetyStatusBadge` (existing `status_badge.dart`) — Updated to align with restrained monochrome-first semantic palette.

---

## 4. Missing Interaction States Addressed

- **Welcome & Privacy Onboarding:** New unauthenticated Welcome entry point + clear privacy consent walkthrough before reaching Home.
- **Separate Status Vocabulary (§31):** Home, Map, and You explicitly distinguish *Safety Status*, *Location Sharing*, *Network Connectivity*, *Location Freshness*, and *SOS Delivery* as separate badges/rows.
- **Pulse Moments (§18):** Quick human check-in updates (*I've arrived*, *Running late*, *I'm okay*, *Can someone check on me?*, or custom short update) clearly separated from Emergency SOS.
- **Activity Filters & Detail Inspection (§19):** Filter chips + bottom-sheet Event Detail view showing author, delivery state, circle scope, and timestamp.
- **Appearance & Accessibility Controls (§20–21):** Working Light / Dark / System theme switcher (`appPreferencesProvider`) and Reduced Motion toggle persisted locally in `SecureStorageService`.
- **Map Overlay Controls (§11):** Toggle visibility of Safe Zones and Accuracy Rings cleanly on the map without clutter.

---

## 5. Backend Capability Analysis (§37.5)

- **Zero breaking backend changes required!**
- **Pulse Moments** use the existing zero-knowledge `POST /api/v1/circles/{circle_id}/alerts` endpoint with `alert_type: "pulse_moment"`. Let's verify `app/schemas/zone.py` accepts `"pulse_moment"` in `alert_type` (or any clean string `<= 40` chars) — if restricted by a literal/regex, we will allow `"pulse_moment"` cleanly without altering any DB table.
- All other UX flows (Welcome, Privacy Onboarding, Hybrid Home, Activity Timeline, Privacy Dashboard, Appearance/Accessibility preferences) bind directly to existing verified backend endpoints and local Drift/SecureStorage providers.

---

## 6. Verification Checklist & Actual Results

1. `cd shieldpulse_app && ~/flutter/bin/flutter analyze` → **No issues found!**
2. `cd shieldpulse_app && ~/flutter/bin/flutter test` → **48 / 48 tests passed** (includes new widget tests for `WelcomeScreen`, `PrivacyOnboardingScreen`, Hybrid `DashboardScreen`, `ActivityScreen` filters + Pulse Moments, and `YouScreen` Privacy Dashboard + Light/Dark/System Appearance switcher)
3. `cd shieldpulse_backend && .venv/bin/pytest -v` → **21 / 21 tests passed** (zero backend regressions; zero schema changes needed)
4. **Physical Android device verification:** Pending real-device walkthrough alongside `SP-014` on two physical phones over local Wi-Fi (rebuild local debug APK to test the new monochrome 5-tab UI on hardware).
