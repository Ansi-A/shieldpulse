# ShieldPulse — Responsive Layout Reliability, Zero Overflow & GlobalKey Engineering Plan

**Status:** `[x] Completed and verified` (`UI-001` through `UI-008` implemented & verified in debug tests; physical rotation/keyboard verification on real phones noted separately below)  
**Scope:** Application-wide Flutter layout reliability, zero `RenderFlex` overflows, zero duplicate `GlobalKey` assertions, safe areas, keyboard responsiveness, portrait/landscape adaptation, and automated regression testing.  
**Preservation Constraints:** Keep existing monochrome light-first design, local FastAPI backend, SQLite persistence, X25519/AES-256-GCM cryptography, and all working features intact. Never suppress Flutter debug assertions or lock orientation to portrait.

---

## 1. Read-Only Codebase Audit Summary

### 1.1 Confirmed Observed Defects (Traced to Exact Source Lines)

| Defect | Exact Location | Exact Root Cause |
|---|---|---|
| **1. Emergency SOS Detail Bottom Sheet (`BOTTOM OVERFLOWED BY 157 PIXELS`)** | `lib/features/activity/presentation/screens/activity_screen.dart:174-252` (`_showEntryDetail`) | `showModalBottomSheet` omits `isScrollControlled: true` (capping height to 9/16 of viewport), and its child is a non-scrollable `Padding > Column(mainAxisSize: MainAxisSize.min)` without `SingleChildScrollView` or max-height constraints. Long emergency messages, multiple pills, or landscape/small-height viewports overflow past the sheet bounds. |
| **2. Map Empty-State & Landscape Overflow (`BOTTOM OVERFLOWED BY 59 PIXELS`)** | `lib/features/maps/presentation/screens/encrypted_map_screen.dart` (`_NoSyncedCircleState` / `_NoRealFixEmptyView` prior to Solo Map fix; plus Circle Mode vertical `Column` + `Expanded(flex: 6)` + `Expanded(flex: 4)` + Map Overlays sheet + `_StartTripDialog`) | The former non-scrollable empty-state `Center > Card > Column` overflowed by 59px above the 68px bottom `NavigationBar`. Additionally, in landscape (`height <= 420px`), stacking `AppBar` + top Control Bar + 60/40 map/drawer split leaves insufficient vertical height and overflows the bottom tabbed panel. Map Overlays bottom sheet lacks `isScrollControlled: true` + `SingleChildScrollView`, and `_StartTripDialog` lacks scrollability. |
| **3. Duplicate `GlobalKey` Runtime Exception** | `lib/features/you/presentation/screens/you_screen.dart:177` (interfacing with `material_ui-1.14.0/lib/src/material.dart:447,485`) | Offending key: `GlobalKey(debugLabel: 'ink renderer')` (`_MaterialState._inkFeatureRenderer`) inside `NotificationListener<LayoutChangedNotification> > _InkFeatures`. Placing a `TextButton` (nested `ButtonStyleButton` `Material`) inside `ListTile.trailing` inside `SpSurfaceCard`'s `Material` triggered a duplicate `_inkFeatureRenderer` ownership conflict. All 7 `GlobalKey<FormState>` declarations in `lib/` were audited and confirmed State-owned (never static/shared), and `you_screen.dart` was the sole `ListTile` with a button widget in `trailing:`. |
| **4. Landscape & Compact-Viewport Layout Failures** | Multiple screens & dialogs (see §1.2) | Non-scrollable `AlertDialog`s (`_ServerUrlDialog`, `_JoinCircleDialog`, `_StartTripDialog`, confirmation dialogs), non-scrollable `SplashScreen`, fixed `250×250` QR scanner overlay in `QrInviteScannerScreen`, `Row` button clipping at large font scales in `SafetyCenterScreen`, and `SegmentedButton` crowding at large font scales / narrow widths in `YouScreen`. |

### 1.2 Screen, Dialog, Bottom-Sheet, SafeArea & Inset Audit

| Surface | File | Current Layout / Inset Issue |
|---|---|---|
| Activity Event / SOS Detail Sheet | `activity_screen.dart:174` | Missing `isScrollControlled: true`, missing `SingleChildScrollView`, missing SOS recipient receipts & contact details, missing `SafeArea(top: false)`. |
| Map Screen (Solo + Circle + Landscape) | `encrypted_map_screen.dart:215-880` | Vertical `Column` (`AppBar` + Control Bar + 60/40 split) overflows in landscape (`height < 480px`); Map Overlays sheet lacks scroll container; `_StartTripDialog` lacks `SingleChildScrollView` / `scrollable: true`. |
| You Screen & Sign-out Dialog | `you_screen.dart:36,165,326` | Fixed `ListTile.trailing` `TextButton` → `SpStatusPill`; `AlertDialog` lacks `scrollable: true`; `SegmentedButton<ThemeMode>` icons + labels crowd at `320px` width or `>=1.4×` font scale. |
| Server URL Dialog | `core/widgets/server_url_dialog.dart:41` | `AlertDialog` content `Form > Column` is non-scrollable; overflows with keyboard in landscape or large text. |
| Join / Create Circle Dialogs | `circles_screen.dart:373,531` | `_JoinCircleDialog` lacks `SingleChildScrollView` and `scrollable: true`; `_CreateCircleDialog` should set `scrollable: true`. |
| Circle Detail Confirmation Dialog | `circle_detail_screen.dart:187` | `AlertDialog` lacks `scrollable: true`; action `Row`s in pending/member cards need narrow/large-font wrapping check. |
| Safety Center SOS Countdown Card | `safety_center_screen.dart:473` | `Row` with `Expanded(FilledButton)` + `OutlinedButton(minWidth: 110)` clips under `>=1.6×` font scaling or narrow widths. |
| Splash Screen | `splash_screen.dart:29` | `Center > Padding > Column` is non-scrollable; overflows in short landscape windows (`360px` height) or `2.0×` font scale. |
| QR Invite Scanner | `qr_invite_scanner_screen.dart:70` | Hardcoded `250×250` viewfinder collides with `Positioned(bottom: 36)` instruction box in landscape (`360px` height); lacks `SafeArea` around bottom banner. |
| Home Hybrid Dashboard | `dashboard_screen.dart:460` | Quick Action tile labels use `maxLines: 1`, risking text clipping under `1.6×–2.0×` accessibility text scaling. |
| Auth & Profile Forms | `login_screen.dart`, `register_screen.dart`, `profile_setup_screen.dart` | Scrollable with `SafeArea`, add `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag`, ensure `AlertDialog` in `profile_setup_screen.dart:97` has `scrollable: true`. |
| Navigation Shell & System Insets | `main_navigation_shell.dart` | `NavigationBar` handles bottom system insets (`gesture` and `3-button`) cleanly; screens inside shell must avoid double bottom `SafeArea` padding while respecting `SafeArea` on modal sheets and full-screen routes. |

---

## 2. Task Plan & Live Tracker (`UI-001` – `UI-008`)

---

### UI-001: Emergency SOS detail bottom-sheet overflow
- **Status:** `[x] Completed and verified`
- **Root cause:** `_showEntryDetail` in `activity_screen.dart:174-252` used `showModalBottomSheet` without `isScrollControlled: true` and rendered a non-scrollable `Column(mainAxisSize: MainAxisSize.min)`, overflowing by 157px+ on long SOS text or short/landscape viewports; additionally `SpStatusPill` / `SafetyStatusBadge` lacked `Flexible` on labels at `2.0×` font scale.
- **Correction implemented:** Enabled `isScrollControlled: true` & `useSafeArea: true`, wrapped content in `SafeArea(top: false) > ConstrainedBox(maxHeight: 0.88 * height) > SingleChildScrollView`, added full SOS phone, ICE note, and per-recipient acknowledgement receipts, and added `Flexible` text wrapping to `SpStatusPill` & `SafetyStatusBadge`.
- **Files modified:** `lib/features/activity/presentation/screens/activity_screen.dart`, `lib/core/widgets/sp_components.dart`, `lib/core/widgets/status_badge.dart`.
- **Verification evidence:** 4 debug widget tests (`360×640`, `640×360`, `400×320`, `2.0×` text scale with long SOS message & 3 recipient receipts) passed with `0` framework/overflow errors.

---

### UI-002: Map empty-state & responsive viewport overflow
- **Status:** `[x] Completed and verified`
- **Root cause:** Former `_NoSyncedCircleState` overflowed by 59px above bottom nav; Circle Mode vertical stack overflowed in short landscape (`640×360`); `Draw Zone` / `Start Trip` row overflowed by 19px in narrow right-pane split; Map Overlays bottom sheet and `_StartTripDialog` lacked scroll containers.
- **Correction implemented:** Removed blocking empty states so live OpenStreetMap renders in Solo Mode & Circle Mode; added `LayoutBuilder` landscape split layout (`Row`: Map 60% left, scrollable controls + tabbed drawer 40% right when `height < 480 && width >= 560`); made `Draw Zone` / `Start Trip` adapt vertically below `310px` or `1.3×` text scale; made Map Overlays sheet scrollable (`isScrollControlled: true`, `SafeArea(top: false)`, `SingleChildScrollView`) and made `_StartTripDialog` & `_ZoneMetadataDialog` `scrollable: true`.
- **Files modified:** `lib/features/maps/presentation/screens/encrypted_map_screen.dart`, `lib/features/maps/presentation/encrypted_map_controller.dart`.
- **Verification evidence:** 6 debug widget tests (Solo & Circle Mode across `360×640`, `390×844`, `844×390`, `640×360`, `1.8×` text scale + Map Overlays sheet) passed with `0` overflow errors.

---

### UI-003: Duplicate GlobalKey investigation and correction
- **Status:** `[x] Completed and verified`
- **Root cause:** `material_ui-1.14.0`'s `_MaterialState._inkFeatureRenderer` (`GlobalKey(debugLabel: 'ink renderer')`) conflicted when `TextButton` (nested `Material`) sat inside `ListTile.trailing` inside `SpSurfaceCard`'s `Material` in `you_screen.dart:177`. All 7 custom `GlobalKey<FormState>` declarations were audited and confirmed instance-scoped to `State` objects.
- **Correction implemented:** Replaced `ListTile.trailing` `TextButton` in `you_screen.dart` with `SpStatusPill` + `ListTile.onTap`, audited all other `ListTile.trailing` usages app-wide (zero remaining buttons in trailing slots), and added explicit `ValueKey`s to dynamic timeline items in `activity_screen.dart`.
- **Files modified:** `lib/features/you/presentation/screens/you_screen.dart`, `lib/features/activity/presentation/screens/activity_screen.dart`, `test/responsive_layout_reliability_test.dart`.
- **Verification evidence:** Debug regression tests cycling all 5 tabs in `MainNavigationShell` + `GoRouter` twice and repeatedly opening/closing dialogs (`ServerUrlDialog`) and bottom sheets (`PulseMomentSheet`) 3× each passed with `0` duplicate `GlobalKey` or framework errors.

---

### UI-004: Application-wide responsive layout audit & corrections
- **Status:** `[x] Completed and verified`
- **Root cause:** Unconstrained `Row`s and non-scrollable dialogs/views across `WelcomeScreen`, `SplashScreen`, `DashboardScreen`, `CirclesScreen`, `SafetyCenterScreen`, `QrInviteScannerScreen`, `YouScreen`, and dialogs overflowed on narrow (`320px`), short landscape (`640×360`), or large font (`1.6×`) configurations.
- **Correction implemented:**
  - `welcome_screen.dart`: wrapped brand header `Row` in `Expanded` + `Flexible(Text)`.
  - `splash_screen.dart`: wrapped in `LayoutBuilder > SingleChildScrollView > ConstrainedBox`.
  - `dashboard_screen.dart`: wrapped `Evaluating safety status...` `Text` in `Expanded` and allowed Quick Action labels `maxLines: 2`.
  - `circles_screen.dart`: adaptive `LayoutBuilder` stacking for `Create Circle` / `Scan QR` on narrow/large-text layouts; `scrollable: true` + `SingleChildScrollView` on dialogs.
  - `safety_center_screen.dart`: wrapped `Timed Safety Check-In` title in `Expanded`; adaptive `LayoutBuilder` stacking for SOS countdown & active SOS action bars (`CANCEL SOS`/`Send Now` and `Open Map`/`Acknowledge`/`Resolve`).
  - `qr_invite_scanner_screen.dart`: responsive viewfinder box via `LayoutBuilder` + `SafeArea(top: false)` on bottom instruction overlay.
  - `you_screen.dart`: compact `SegmentedButton<ThemeMode>` omitting icons below `310px` or `>1.25×` font scale; `scrollable: true` on sign-out dialog.
  - `circle_detail_screen.dart`, `profile_setup_screen.dart`, `server_url_dialog.dart`: `scrollable: true` on all `AlertDialog`s.
- **Verification evidence:** 32 screen × configuration matrix tests (`8` primary screens × `4` configurations including `320×640`, `640×360`, `1280×800`, and `1.6×` text scale) passed with `0` overflows.

---

### UI-005: SafeArea and system-inset corrections
- **Status:** `[x] Completed and verified`
- **Root cause:** Modal bottom sheets and `QrInviteScannerScreen` bottom instructions lacked consistent `SafeArea(top: false)` protection for gesture/3-button system bars.
- **Correction implemented:** Applied `SafeArea(top: false)` inside Activity SOS detail sheet, Map Overlays sheet, Pulse Moment sheet, and `QrInviteScannerScreen` bottom banner; verified `MainNavigationShell` `NavigationBar` handles gesture (`24px`) and 3-button (`48px`) insets cleanly without double padding. Confirmed zero `screenOrientation` portrait lock in Android manifest (`windowSoftInputMode="adjustResize"` preserved).
- **Verification evidence:** All matrix & 5-tab `MainNavigationShell` tests passed under simulated `viewPadding(top: 32–36, bottom: 24)` and `viewPadding(top: 32–36, bottom: 48)`.

---

### UI-006: Keyboard and form responsiveness
- **Status:** `[x] Completed and verified`
- **Root cause:** `ServerUrlDialog` and `_JoinCircleDialog` were non-scrollable under soft keyboard height constraints; auth/profile scroll views lacked drag-to-dismiss polish.
- **Correction implemented:** Added `scrollable: true` + `SingleChildScrollView` to `ServerUrlDialog` and `_JoinCircleDialog`; added `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag` to `LoginScreen`, `RegisterScreen`, `ProfileSetupScreen`, and `PulseMomentSheet`; ensured modal sheets pad cleanly with `MediaQuery.viewInsetsOf(context).bottom`.
- **Verification evidence:** All keyboard-visible tests (`viewInsets.bottom = 300` in portrait `360×640` & landscape `640×360`, plus `220px` in landscape dialogs/sheets) passed with `0` overflows.

---

### UI-007: Orientation and window-size testing matrix
- **Status:** `[x] Completed and verified` *(Simulated Flutter debug test matrix complete; physical device rotation & soft-keyboard confirmation tracked under remaining hardware checks)*
- **Verified Automated Matrix (`test/responsive_layout_reliability_test.dart`):**
  - Narrow portrait phone (`320×640`, 3-button nav `48px`)
  - Small portrait phone (`360×640`, `1.0×`, `1.6×`, `1.8×`, `2.0×` text scales)
  - Standard portrait phone (`390×844`, 3-button nav `48px`, full 5-tab `GoRouter` shell)
  - Reduced height window (`400×320`)
  - Short landscape phone (`640×360`, gesture nav `24px`)
  - Standard landscape phone (`844×390`)
  - Tablet landscape (`1280×800`)
  - Soft keyboard open (`viewInsets.bottom: 220–300` in portrait & landscape)

---

### UI-008: Regression tests and final verification
- **Status:** `[x] Completed and verified`
- **Commands executed & actual results:**
  - `cd shieldpulse_app && ~/flutter/bin/flutter analyze` → **No issues found!** (`6.0s`)
  - `cd shieldpulse_app && ~/flutter/bin/flutter test` → **97 / 97 All tests passed!** (`18s`, including `48` new layout/overflow/GlobalKey/orientation/keyboard regression tests in `test/responsive_layout_reliability_test.dart` trapping every `FlutterError.onError` in debug mode)
  - `cd shieldpulse_backend && .venv/bin/pytest -v` → **21 / 21 passed** (`28.32s`, zero backend regressions)
- **Remaining physical-device limitations (not simulated):** Actual Android OEM soft-keyboard animations (Samsung Keyboard / Gboard), real display cutouts/notches, physical camera preview rotation inside `QrInviteScannerScreen`, and live tile rendering on physical rotation should be spot-checked on your Android phone after hot restart / APK rebuild.
