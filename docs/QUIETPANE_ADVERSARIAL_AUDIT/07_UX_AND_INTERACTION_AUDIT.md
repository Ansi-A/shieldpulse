# 07 — UX, Screens & Interaction Audit

---

## 1. Critical & High UX Findings

### QP-ADV-009 — Cold-Start Notification Tap `routePayload` Is Discarded
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/core/notifications/local_notification_service.dart:96-99, 214-220`, `shieldpulse_app/lib/core/router/app_router.dart:82-114`
- **Evidence:** Tapping an Emergency SOS notification on a cold-started app invokes `appRouterProvider.go('/safety')` while `authState.status == AuthStatus.checking`. `app_router.dart` redirects to `/splash`, and once authenticated, unconditionally redirects to `'/dashboard'`, discarding `/safety` or `/maps`.
- **User Impact:** Critical seconds lost reaching Emergency SOS details when tapping an SOS notification.
- **Recommended Correction:** Store `pendingNotificationRouteProvider` while unauthenticated/checking and consume it in `appRouterProvider.redirect` once `authenticated`.
- **Suggested Regression Test:** Router test: set `pendingRoute = '/safety'`, transition `checking -> authenticated`, assert final location is `/safety`.

### QP-ADV-028 — Confirmed `RenderFlex` Overflow on `DashboardScreen` Member Card + Regressed Permissions Test
- **Severity:** High | **Confidence:** Confirmed *(reproduced via `flutter test`)*
- **Files:** `shieldpulse_app/lib/features/dashboard/presentation/screens/dashboard_screen.dart:2232:44`, `test/responsive_layout_reliability_test.dart:790`, `test/theme_and_permissions_regression_test.dart:294`
- **Evidence:** Running the full Flutter test suite (`flutter test`) produced 2 real failures:
  1. `RenderFlex` horizontal overflow (`constraints: 0.0<=w<=4.6`) at `dashboard_screen.dart:2232:44` (circle badge pill inside member card row on narrow screens / large text scale).
  2. `theme_and_permissions_regression_test.dart:294` expects 6 info icons in `PermissionsReadinessCard`, found 7 (after Fall AI row was added).
- **User Impact:** Clipped/overflowing member card badges on compact phones and users with accessibility font scaling.
- **Recommended Correction:** Wrap the circle badge / name metadata row in `Flexible` / `Wrap` on `dashboard_screen.dart:2232`; update `theme_and_permissions_regression_test.dart:294` to assert all 7 permission rows and their dialogs.

### QP-ADV-033 — `ActivityScreen` Miscategorizes Zone Exits/Entries & Trip Starts (`eventType` Mismatch)
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/activity/presentation/screens/activity_screen.dart:153-163`, `encrypted_map_controller.dart:801, 1582, 1837, 1877`
- **Evidence:** `ActivityScreen` checks `'trip_start'` and `'zone_exit'`/`'zone_enter'`, whereas `EncryptedMapController` emits `'trip_started'`, `'zone_exited'`, and `'zone_entered'`. Every trip start lands in `Places` instead of `Journeys`, and every zone exit loses Attention styling.
- **Recommended Correction:** Match `'trip_started' || 'trip_start'`, `'zone_exited' || 'zone_exit'`, and `'zone_entered' || 'zone_enter'` (or use shared constants).
- **Suggested Regression Test:** Unit test `_buildTimeline` with `trip_started` and `zone_exited` asserting `ActivityFilter.journeys` and `SpTone.attention`.

### QP-ADV-034B — False Reassurance: Dashboard Displays `"All clear"` During Active Acknowledged SOS or While Offline
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/dashboard/presentation/screens/dashboard_screen.dart:935-949, 1973-1985`
- **Evidence:** Header checks `actionableSosAlerts.isNotEmpty` (excluding acknowledged-but-unresolved peer SOS) and ignores `RealtimeSyncStatus.disconnected`. Acknowledging a peer's active emergency immediately switches the header to `"All clear • N circles"`. Going completely offline also displays `"All clear"`. `_describeMovement` appends `'• Safe'` to every live GPS packet (`'Moving • Safe'`).
- **User Impact:** Dangerous false reassurance during an ongoing emergency or total network loss.
- **Recommended Correction:** Check `activeSosAlerts.isNotEmpty` (`'${activeSosAlerts.length} active SOS (acknowledged)'`) and `syncStatus == disconnected` (`'Offline • Status may be outdated'`); replace `'• Safe'` with `'• Live GPS'`.
- **Suggested Regression Test:** Widget test with 1 acknowledged active SOS and with `RealtimeSyncStatus.disconnected` asserting `'All clear'` is not rendered.

---

## 2. State-Communication Clarity Matrix

| Distinction Required | Current UI Behavior | Gap? |
| :--- | :--- | :--- |
| **Sharing enabled vs successfully active** | Pill shows green `"Live GPS On"` even when offline, GPS service disabled, or fix is null (`dashboard_screen.dart:972-981`). | **Yes** (`QP-ADV-031`, `PROD-03`) |
| **Connected vs location available** | Offline members can show `"Connected • Waiting for GPS"` after `location.stopped` because `connectedCircleMembersProvider` isn't refreshed. | **Yes** |
| **Queued vs sent** | Dashboard check-in SnackBar shows `"Check-in queued locally"` on *any* `false` return, conflating queued with API failure; offline SOS resolve shows Green Safe (`QP-ADV-007`). | **Yes** |
| **Sent vs delivered vs acknowledged** | Delivery stepper in Safety Center clearly distinguishes these 3 states for online `sos_triggered`, **except** reconnecting recipients miss `/deliver` (`QP-ADV-004`) and Dead-Man low-battery lacks receipts (`QP-ADV-006`). | **Partial** |
| **Acknowledged vs resolved** | Dashboard header conflates acknowledged with `"All clear"` (`QP-ADV-034B`). | **Yes** |
| **Current vs last known location** | Freshness label never ticks without new packets; SMS snapshot shows `"Live GPS"` (`QP-ADV-032`, `QP-ADV-044`). | **Yes** |
| **Safety status vs connectivity status** | Offline state still renders `"All clear"` on Home (`QP-ADV-034B`). | **Yes** |

---

## 3. Medium & Low UX Defects

- **Optimistic False Success Stopping GPS in Settings (`you_screen.dart:177-192`):** Does not `await stopLiveSharing()`; always toasts `"Live location sharing stopped."` even if server `DELETE /location` fails offline.
- **Dark Mode Contrast Failures (`circle_detail_screen.dart:625-647`, `circles_screen.dart:771-786`, `encrypted_map_screen.dart:758-768, 2005-2021`):** Hardcoded `AppColors.navyDeep` / `Color(0xFF78350F)` / `AppColors.offWhite` render nearly illegible text on dark containers.
- **Non-Scrollable `_showMemberInfoSheet` + Broken Auth Back Stack + Wrong Onboarding Copy + Test Chip in Prod:**
  - `dashboard_screen.dart:1765-1771`: Non-scrollable `Column` in bottom sheet overflows in landscape / 2.0x text scale.
  - `login_screen.dart:150`, `register_screen.dart:207`: Uses `context.go` instead of `pushReplacement`, breaking back navigation to `/welcome`.
  - `profile_setup_screen.dart:312`: Says `"Save & Continue to Dashboard"` but navigates to `'/privacy-onboarding'`.
  - `safety_center_screen.dart:395`: Exposes `(1, '1m (Test)')` debug chip in production builds.
- **Terminology Inconsistency (`sp_components.dart:196-227`, `you_screen.dart:259-261, 554`):** Leftover `"Quietpane"` brand strings alongside `"ShieldPulse"`, and `"Connected to local server"` even when connected to a cloud/remote URL.
