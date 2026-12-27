# 02 — Independent Verification of Previous Fix Batches & Test Reconciliation

---

## 1. Repository & Git Status
- **Git History:** `.git` **does not exist** anywhere in `/home/muhammadsalman/Documents/SheildPulse`. Therefore, no `git diff` is available; all verification below was performed directly against the current source files and live test execution.

---

## 2. Test Count Reconciliation (Discrepancy Confirmed)

Prior reports claimed **"35/35 Flutter tests passed"** and **"29/29 backend tests passed"**. Independent inventory and full execution revealed:

### Backend (`shieldpulse_backend/tests/`) — **Matches Baseline**
- **29 `def test_` functions across 9 files** (`0` skipped). All **29/29 pass**.

| File | Tests | Status |
| :--- | ---: | :--- |
| `test_auth.py` | 2 | Pass |
| `test_business_logic_fixes.py` | 5 | Pass |
| `test_circles.py` | 3 | Pass |
| `test_db_integrity.py` | 1 | Pass |
| `test_locations.py` | 3 | Pass |
| `test_realtime_ws.py` | 2 | Pass |
| `test_safety.py` | 9 | Pass |
| `test_security_and_rbac.py` | 3 | Pass |
| `test_zones_and_alerts.py` | 1 | Pass |
| **Total** | **29** | **29 passed, 0 failed** |

### Flutter (`shieldpulse_app/test/`) — **4 Test Files (56 Definitions / 97 Executions) Were Omitted**
Running `flutter test` across the entire directory executes **132 test cases** (from **91 `test`/`testWidgets` definitions** across **8 files**, due to viewport loops in `responsive_layout_reliability_test.dart`): **130 passed, 2 FAILED**.

| File | Definitions | Included in Prior Run? | Full-Run Result |
| :--- | ---: | :---: | :--- |
| `auth_and_dashboard_widget_test.dart` | 12 | Yes | Pass |
| `impact_check_modal_test.dart` | 2 | Yes | Pass |
| `on_device_ml_pipeline_test.dart` | 14 | Yes | Pass |
| `shieldpulse_overhaul_test.dart` | 7 | Yes | Pass |
| `crypto_and_safety_test.dart` | 37 | **Excluded** | Pass |
| `step1_step2_safety_protocols_test.dart` | 2 | **Excluded** | Pass |
| `responsive_layout_reliability_test.dart` | 13 | **Excluded** | **1 FAIL** (`dashboard_screen.dart:2232:44` RenderFlex overflow) |
| `theme_and_permissions_regression_test.dart` | 4 | **Excluded** | **1 FAIL** (line 294: expected 6 info icons, found 7 after Fall AI row added) |
| **Total** | **91 (132 cases)** | **4 of 8 run** | **130 passed, 2 failed** |

---

## 3. Independent Verification of Batches 1–4

| # | Area | Verdict | Code Evidence & Remaining Gaps |
| :--- | :--- | :--- | :--- |
| 1 | `_smsPingSub` lifecycle & native delivery | **Correctly Implemented** | `encrypted_map_controller.dart:160, 223-248, 298, 855`: `_stopTimersAndStreams()` no longer cancels `_smsPingSub`; `_disposeAllStreams()` handles disposal. `MainActivity.kt:60-82` posts on main looper. |
| 2 | GPS start/stop races & background behavior | **Partially Implemented** | `_isStartingLiveSharing` (`L148, 823`) and post-`await` `if (!state.isSharingLive)` guards (`L1002, 1062, 1131, 1191`) work, and `dashboard_screen.dart:958-970` disables tap when `isBusy`. **Gap:** `startLiveSharing()` (`L854-990`) has no cancellation token across its own `await`s, so a programmatic `stopLiveSharing()` mid-startup is overwritten; `_gpsSub` has no `onDone` or permission-revocation recovery (`L1212-1216`). |
| 3 | Multi-circle location & safe-zone consistency | **Partially Implemented** | `deleteSafeZone` (`L752-775`), `handleLiveLocationPacket` (`L1222-1261`), and `handleLiveLocationStopped` (`L1265-1280`) are multi-circle aware. **Gaps:** `driving_started` still publishes only to `state.selectedCircleId` (`L1770-1785`); `handleLiveLocationStopped` removes `userId` globally even if sharing in another circle; `_evaluatePeerZones` only checks zones for the single newest packet's `circleId` (`L1527-1529`). |
| 4 | Offline SMS location pins & `NO_GPS` handling | **Partially Implemented** | `initialize()` (`L316-324`) and `refreshMemberLocations()` (`L596-603`) preserve `sms-ping-*` pins; `SmsLocationPingReceiver.kt:280-290` notifies on `NO_GPS`. **Gaps:** `selectCircle()` (`L545`) and `syncAfterCircleChange()` (`L411-418`) still wipe `sms-ping-*` pins; SMS pins are still displayed as `"Live GPS"` / `"End-to-end encrypted"` (`encrypted_map_screen.dart:80-81, 155-159`). |
| 5 | SOS creation, cancellation, resolution & ack | **Correctly Implemented** *(for targeted fixes)* | `safety.py:510-540, 733-736` honors bounded `client_created_at`; `safety_repository.dart:366-389` deletes `offline-` SOS from Drift; `dashboard_screen.dart:1055-1074, 1156-1178` rolls back failed ack. **New defects discovered:** See `QP-ADV-004`, `QP-ADV-007`, `QP-ADV-011`, `QP-ADV-038`. |
| 6 | Timed check-in cancellation | **Partially Implemented (Side Effect)** | `safety_controller.dart:407-436` stops the server watchdog by calling `recordCheckIn(...)`. **Side Effect (`QP-ADV-012`):** Calling `recordCheckIn` emits a green `check_in_ok` (`safety_status="safe"`) event even if the user currently has an active RED SOS! |
| 7 | Dead-Man emergency classification & receipts | **Partially Implemented** | `safety.py:56-60, 974` and `activity_screen.dart:78-101, 138` classify emergencies and load receipts. **Gaps (`QP-ADV-006`):** `post_shutdown_gasp` at `battery <= 5%` still emits `device_shutdown_gasp` (RED alarm); `deadman_battery_loss` stays `is_resolved=False` forever; WS `safety.deadman_triggered` skips `markSosDelivered`. |
| 8 | WebSocket `4401` expiry & reconnection | **Partially Implemented** | `ws.py:81-82` now accepts before closing with `4401`, fixing mobile closeCode detection, and `realtime_sync_service.dart:179-192` calls `refreshProfile()`. **Gap:** `api_client.dart:78-91` still has **no global HTTP `401` interceptor** for REST calls if WS is disconnected. |
| 9 | Circle membership & E2EE key lifecycle | **Partially Implemented** | Duplicate `transfer-ownership` removed (`circles.py:551-607`), `IntegrityError` caught on `/join` (`L401-409`), pending leave sets `requires_key_rotation: False` (`L772`), removed-member local key deleted on WS (`realtime_sync_service.dart:341-343`), `_handleQuickApprove` calls `repo.approveMember` directly (`main_navigation_shell.dart:205`). **Gaps:** `transfer-ownership` still breaks v2 unsealing (`QP-ADV-016`), `deleteCircleKey` caps at `v10` (`QP-ADV-024`), old `invite_code` not rotated on remove/leave (`QP-ADV-017`). |
| 10 | **CRITICAL: Key Rotation Durability** | **Not Implemented / Unfixed** | **See Section 4 below.** |
| 11 | Android SMS permissions | **Correctly Implemented** | `MainActivity.kt:208-211, 223-246, 523-525` requires `SEND_SMS && RECEIVE_SMS` and requests optional `READ_PHONE_STATE`. |
| 12 | Account switching & cached state cleanup | **Partially Implemented** | `encrypted_map_controller.dart:163-186` and `circles_controller.dart:410-416` clean up properly. **Unfixed Leaks (`QP-ADV-018`, `QP-ADV-035`):** `pendingJoinRequestBannerProvider` is never cleared on logout; global `SecureStorageService` SMS numbers/toggles (`L32-37, 205-274`) leak across accounts; `COVERT_PREFS` `offline_sms_ping_enabled` & `last_sms_loc_reply_json` are not cleared on logout; `SafetyController` `_lastSosDispatchedAt` / `_pendingSosNote` persist across account switch. |

---

## 4. Deep-Dive Verification: Critical E2EE Key-Rotation Issue (`QP-ADV-002`)

1. **Is `requires_key_rotation` durably persisted in Postgres?** **NO.** `shieldpulse_backend/app/models/circle.py:28-71` has no `requires_key_rotation` or `key_rotation_required` column.
2. **Does it survive owner disconnection or backend restart?** **NO.** `"requires_key_rotation"` exists in exactly **one place** in the backend (`circles.py:772`) inside an ephemeral `realtime_hub.broadcast_from_sync(...)` WebSocket message. If the owner is offline/dozed or the backend restarts, rotation is permanently lost. Even if online, `circles_controller.dart:227-247` (`autoRotateKeyAfterDeparture`) swallows all exceptions silently (`catch (_) {}`).
3. **Does the backend reject old-key usage when a member leaves?** **NO.** `leave_circle` (`circles.py:733-784`) and `remove_member` (`circles.py:615-669`) do not increment `circle.key_version` or gate writes. `locations.py:92` and `zones.py:98, 272` continue accepting ciphertexts encrypted under the compromised key indefinitely, and `safety.py:1314-1378` (`upload_sos_audio_clue`) does not even validate `payload.key_version == circle.key_version`.
