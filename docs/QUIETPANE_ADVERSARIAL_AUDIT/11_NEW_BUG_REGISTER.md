# 11 — Master Verified Bug Register (44 Genuine Defects)

> Optional product improvements (`IMP-01`–`IMP-06`) are tracked separately in [`08_PRODUCT_RULES_AND_TRUST_AUDIT.md`](./08_PRODUCT_RULES_AND_TRUST_AUDIT.md).

| ID | Severity | Confidence | Domain | Concise Title | Primary File(s) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **QP-ADV-001** | Critical | Confirmed | SOS / Watchdog | Removed member's circle-scoped check-in bricks both server watchdogs permanently | `safety.py:95-99,1050-1055`, `main.py:27-34` |
| **QP-ADV-002** | Critical | Confirmed | Security / E2EE | `requires_key_rotation` not persisted in DB; lost on disconnect/restart; old keys accepted | `circles.py:772`, `models/circle.py:28-71` |
| **QP-ADV-003** | Critical | Confirmed | Security / SMS | `SmsLocationPingProtocol` 21m replay, no sender binding/allowlist, 72-bit HMAC, key reuse | `SmsLocationPingReceiver.kt:48-123,200-273` |
| **QP-ADV-004** | Critical | Confirmed | SOS / Sync | Reconnecting recipients skip `refreshAll()` when `delivered==0`, missing active SOS | `realtime_sync_service.dart:238-253` |
| **QP-ADV-005** | Critical | Confirmed | SOS / Hardware | Background Covert SOS silently lost when offline; burns cap; 5th trigger skips SMS | `QuietpaneHardwareTriggerService.kt:384-481` |
| **QP-ADV-006** | Critical | Confirmed | SOS / Dead-Man | Logout fires false Dead-Man emergency 75s later; low-batt gasp fires RED; `battery_loss` unresolvable | `deadman_heartbeat_controller.dart:51-55`, `safety.py:1164-1208` |
| **QP-ADV-007** | Critical | Confirmed | SOS / Offline UI | Offline SOS resolve shows Green Safe without server ack; queue deadlock & silent drop | `safety_controller.dart:297-305,822-896`, `offline_sync_queue.dart:118-138` |
| **QP-ADV-008** | Critical | Confirmed | GPS / Zones | Timeless `peer-zone:` `dedupKey` permanently silences repeat Guardian zone alerts | `encrypted_map_controller.dart:1622`, `local_notification_service.dart:60-68` |
| **QP-ADV-009** | Critical | Confirmed | UX / Emergency | Cold-start notification tap `routePayload` discarded by `/splash -> /dashboard` | `local_notification_service.dart:96-99`, `app_router.dart:86-110` |
| **QP-ADV-010** | High | Confirmed | Business Logic | Deleting circle turns circle-scoped SOS into GLOBAL event (`ON DELETE SET NULL`) | `models/safety.py:44-49`, `safety.py:945-951` |
| **QP-ADV-011** | High | Confirmed | SOS / Concurrency | Same-guardian `/deliver` vs `/acknowledge` race silently swallows ack (returns 200) | `safety.py:647-692` |
| **QP-ADV-012** | High | Confirmed | SOS / Check-In | `cancelTimedCheckIn()` broadcasts fake green `check_in_ok` during active SOS | `safety_controller.dart:407-436`, `safety.py:334-372` |
| **QP-ADV-013** | High | Confirmed | Business Logic | Cross-circle `MonitoredTrip` leaks, orphaned trips on remote delete, global `location.stopped` | `encrypted_map_controller.dart:417,629-689,778-810,1265-1280` |
| **QP-ADV-014** | High | Confirmed | Backend / Scale | Multi-worker / restart split-brain in `RealtimeHub` & duplicate Dead-Man watchdogs | `realtime.py:16-101`, `safety.py:1211-1305` |
| **QP-ADV-015** | High | Confirmed | SOS / ML | Fall detection dies in background, auto-fires unseen on lock screen, ML vetoes physics | `MainActivity.kt:618-684`, `impact_detector_pipeline.dart:86-116` |
| **QP-ADV-016** | High | Confirmed | Security / Crypto | v2-to-v1 envelope downgrade allowed; `transfer-ownership` breaks v2 unsealing | `circle_key_exchange.dart:206-277`, `circles.py:551-607` |
| **QP-ADV-017** | High | Confirmed | Security / RBAC | Removed/departed members retain valid `invite_code` and can rejoin-spam | `circles.py:106,615-669,733-784` |
| **QP-ADV-018** | High | Confirmed | Security / Storage | Plaintext 7-day JWT & GPS in `COVERT_PREFS` + cross-account SMS & banner leaks | `MainActivity.kt:188-203`, `secure_storage_service.dart:32-37`, `circles_controller.dart:29` |
| **QP-ADV-019** | High | Confirmed | Security / SMS | Unauthenticated `SP-LOC-RES:` SMS reply spoofing injects fake GPS coordinates | `SmsLocationPingReceiver.kt:125-154,275-325` |
| **QP-ADV-020** | High | Confirmed | Security / UI | Missing `FLAG_SECURE`, `showWhenLocked="true"`, unredacted lock-screen notifications | `AndroidManifest.xml:28`, `local_notification_service.dart:171-186` |
| **QP-ADV-021** | Medium | Confirmed | Security / Crypto | Cross-circle replay of owner v2 envelope when `circle_id` omitted on `createCircle` | `circles_repository.dart:115-120`, `circle_key_exchange.dart:280-282` |
| **QP-ADV-022** | Medium | Confirmed | Security / Privacy | Cross-circle PII leakage in SOS `receipts` & pre-join historical `GET /safety/events` | `safety.py:146-177,921-981` |
| **QP-ADV-023** | Medium | Confirmed | Security / Auth | Rate-limit bypass via `X-Forwarded-For`; 7-day non-revocable JWT; no HTTP 401 interceptor | `rate_limit.py:67-69`, `api_client.dart:78-91`, `ws.py:116-143` |
| **QP-ADV-024** | Medium | Confirmed | Security / Crypto | `deleteCircleKey` hardcodes `maxVersion = 10`, leaving `v11+` keys orphaned | `secure_storage_service.dart:109-120` |
| **QP-ADV-025** | Medium | Confirmed | Security / Storage | Plaintext Drift SQLite DB stores PII, ICE notes, active invite codes & offline SOS | `app_database.dart:15-73,204-210` |
| **QP-ADV-026** | Medium | Confirmed | Privacy / Lifecycle | No account deletion (`DELETE /users/me`) or retention TTL purge | `auth.py`, `models/safety.py` |
| **QP-ADV-027** | Medium | Confirmed | Security / Transport | Global `cleartextTrafficPermitted="true"` in release config & temp `.m4a` files in `cacheDir` | `network_security_config.xml:19`, `NativeBlackBoxAudioHelper.kt:122` |
| **QP-ADV-028** | High | Confirmed | UX / Tests | Confirmed `RenderFlex` overflow on `DashboardScreen:2232` + broken permissions test | `dashboard_screen.dart:2232`, `theme_and_permissions_regression_test.dart:294` |
| **QP-ADV-028B** | High | Confirmed | ML / Impact | Model 3 `gps_speed_drop_kmh` always `0.0` at runtime; crash fallback is dead code | `ImpactSensorMonitor.kt:340`, `main_navigation_shell.dart:98-101` |
| **QP-ADV-028C** | High | Confirmed | ML / Safety | Unvalidated `NaN`/`Infinity` & `splitFeature` bounds can poison ML rolling state | `gps_quality_pipeline.dart:87`, `lgbm_tree_model.dart:239` |
| **QP-ADV-029** | High | Confirmed | GPS / Clocks | Clock skew breaks freshness labels & drops all packets in `_evaluatePeerZones` | `encrypted_location_models.dart:130-151`, `encrypted_map_controller.dart:1515-1518` |
| **QP-ADV-030** | High | Confirmed | GPS / Battery | Zero-Change Suppressor (5m) & SignificantMotion sleep make live stationary users look Offline | `encrypted_map_controller.dart:1124-1189`, `encrypted_location_models.dart:132` |
| **QP-ADV-031** | High | Confirmed | GPS / State | Live sharing stays green `"Live GPS On"` when GPS stream fails or permission is revoked | `encrypted_map_controller.dart:1212-1216` |
| **QP-ADV-032** | High | Confirmed | GPS / SMS | Offline SMS pin labeled `"Live GPS"` / `"End-to-end encrypted"` with fake `±25m` accuracy | `encrypted_map_controller.dart:275-289`, `encrypted_map_screen.dart:80-159` |
| **QP-ADV-033** | High | Confirmed | UX / Activity | `ActivityScreen` checks `'trip_start'`/`'zone_exit'` vs emitted `'trip_started'`/`'zone_exited'` | `activity_screen.dart:153-163` |
| **QP-ADV-034** | Medium | Confirmed | SOS / Stealth | `StealthModeController.build()` resets active stealth disguise when watched providers emit | `stealth_mode_controller.dart:72-159` |
| **QP-ADV-034B** | High | Confirmed | UX / Trust | Dashboard shows `"All clear"` during active acknowledged SOS or while offline | `dashboard_screen.dart:935-949,1973-1985` |
| **QP-ADV-034C** | High | Confirmed | Product / Consent | `"Open Live Circle Map"` auto-starts GPS and broadcasts to ALL synced circles | `circle_detail_screen.dart:404-409`, `encrypted_map_controller.dart:1697-1715` |
| **QP-ADV-034D** | Medium | Confirmed | ML / Battery | Model 4 receives raw `0.0` Android speed sentinel & missing initial battery sample | `encrypted_map_controller.dart:1104,1686` |
| **QP-ADV-034E** | Medium | Confirmed | ML / Loading | All-or-nothing ML bundle load failure & main-isolate parsing of 290 trees | `on_device_ml_bundle.dart:108-186` |
| **QP-ADV-035** | Medium | Confirmed | Business Logic | Account switch leaks `SafetyController` 16s cooldown & pending SOS note | `safety_controller.dart:163-178,546-561` |
| **QP-ADV-036** | Medium | Confirmed | Business Logic | Reinstall / 2nd device loses active Timed Check-In UI while server watchdog runs | `safety_controller.dart:194-221` |
| **QP-ADV-037** | Medium | Confirmed | SOS / API | SOS cooldown bypass via `client_created_at`, race past 5-cap, Dead-Man audio clue 404 | `safety.py:479-515,1320-1325`, `safety_center_screen.dart:224-232` |
| **QP-ADV-038** | Medium | Confirmed | SOS / UX | Resolved SOS leaves active alarm notification pinned in Guardian's shade | `local_notification_service.dart:146-201` |
| **QP-ADV-039** | Medium | Confirmed | SOS / UX | Dashboard `SosCountdownModal` silently swallows cooldown/cap/API errors | `sos_countdown_modal.dart:77-90` |
| **QP-ADV-040** | Medium | Confirmed | GPS / Integrity | Mock locations still published (initial fix / ML off) and trigger Safe Zones/Trips | `encrypted_map_controller.dart:909,1153-1158` |
| **QP-ADV-041** | Medium | Confirmed | GPS / Geofencing | Polygon geofences lack hysteresis/validation; self vs Guardian trackers disagree | `geofence_and_motion_engine.dart:74-76`, `encrypted_map_controller.dart:1533-1569` |
| **QP-ADV-042** | Low | Confirmed | Security / SMS | `NO_GPS` SMS reply leaks reachability, battery %, and `"ShieldPulse:"` presence | `SmsLocationPingReceiver.kt:235-252` |
| **QP-ADV-043** | Low | Confirmed | Security / API | Missing rate limits & active-SOS cap on `/safety/shutdown-gasp` and safety mutations | `safety.py:1135-1208` |
| **QP-ADV-044** | Low | Confirmed | GPS / UX | Global `° N, ° E` hardcoding, frozen freshness badges, `65m -> 150m` ML acc cap, dark-mode contrast | `dashboard_screen.dart:1755`, `circle_detail_screen.dart:625-647` |
