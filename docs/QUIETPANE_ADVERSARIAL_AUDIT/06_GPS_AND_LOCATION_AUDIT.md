# 06 — GPS, Maps & Geofencing Audit

---

## QP-ADV-008 — Guardian-Side Peer Zone Notifications Permanently Silenced After First Trigger Per Session
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/features/maps/presentation/encrypted_map_controller.dart:1619-1624`, `shieldpulse_app/lib/core/notifications/local_notification_service.dart:52, 60-69, 154-158`
- **Evidence:** `_evaluatePeerZones` passes `dedupKey: 'peer-zone:${loc.userId}:${zone.id}:$direction'` (no timestamp/bucket). `LocalNotificationService._recentDedupKeys` is a session-long `LinkedHashSet` (last 200 keys, zero TTL). After Mian leaves Hostel once, `'peer-zone:mian:hostel:exit'` stays in `_recentDedupKeys`, silently dropping **every subsequent** Guardian-side exit notification for Mian/Hostel for the rest of the app session.
- **Expected vs Actual:** Expected: 3-minute dedup window prevents duplicate alerts for the same crossing while later crossings still notify. Actual: All repeat crossings are permanently silenced.
- **Recommended Correction:** Include a 3-minute bucket (`nowUtc.millisecondsSinceEpoch ~/ 180000`) or `localAlert.id` in `dedupKey`, or give `_recentDedupKeys` a 3-minute TTL map.
- **Suggested Regression Test:** Fire two `peer-zone` exits for `(u1, z1, exit)` 5 minutes apart; assert `showDecryptedSafetyAlert` returns `true` for both.

---

## QP-ADV-029 — Clock Skew Breaks Freshness Classification, Relative Age & Peer Zone Evaluation
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `encrypted_location_models.dart:70-71, 130-135, 145-151`, `encrypted_map_controller.dart:1515-1518`
- **Evidence:** Freshness and `_evaluatePeerZones` compare Guardian's `nowUtc` directly against sender's `capturedAt`. A sender clock `+10m` ahead stays green `"Live"` / `"Just now"` for 12 minutes after stopping; a sender clock `-4m` behind causes `nowUtc.difference(fixUtc).inMinutes > 3` to drop **every** live packet in `_evaluatePeerZones`. Unparseable `ts` defaults to `DateTime.now().toUtc()`.
- **Recommended Correction:** Compute freshness against `serverUpdatedAt` (authoritative receipt time), clamp negative deltas, and treat missing/corrupt `ts` as stale.
- **Suggested Regression Test:** Unit tests with `capturedAt` `+10m` and `-4m` verifying freshness and `_evaluatePeerZones`.

---

## QP-ADV-030 — Zero-Change Radio Suppressor & SignificantMotion Sleep Make Live Stationary Users Appear Stale/Offline
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `encrypted_map_controller.dart:1124-1138, 1170-1189`, `device_gps_service.dart:45-50`, `encrypted_location_models.dart:130-135`
- **Evidence:** Zero-Change Suppressor suppresses uploads for up to **5 min** (`sinceUploadMin < 5`), and SignificantMotion sleep stops uploads indefinitely while stationary. Yet `LocationFreshness` marks `< 2 min` Live, `2–10 min` Stale, and `>= 10 min` Offline.
- **User Impact:** Guardians see a stationary family member with live sharing ON flip to Stale after 2 min and Offline after 10 min.
- **Recommended Correction:** Align freshness thresholds with battery-saver heartbeat intervals or explicitly distinguish `"Stationary • Battery Saver (last verified Xm ago)"` from `"Offline"`.
- **Suggested Regression Test:** Simulate a stationary user for 12 minutes under Zero-Change Suppressor; assert peer freshness does not falsely report `"Offline"`.

---

## QP-ADV-031 — Live Sharing Shows Green "Active" After GPS Stream Fails, Ends, or Permission/Service Is Revoked
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `encrypted_map_controller.dart:1212-1216`, `encrypted_map_screen.dart:63-67`
- **Evidence:** `_gpsSub` has `onError` that only sets `errorMessage` (keeping `isSharingLive: true`), no `onDone`, and no auto-recovery when Android Location is toggled off/on in system settings.
- **User Impact:** User believes they are broadcasting live GPS when sharing has silently died.
- **Recommended Correction:** Handle `onError` & `onDone`, re-check `checkGpsAvailability()`, expose a distinct paused state (`"GPS Paused"`), and auto-resubscribe on resume when ready.
- **Suggested Regression Test:** Emit error/close on mock `positionStream`; assert UI no longer shows green `"Live GPS On"`.

---

## QP-ADV-032 — Offline SMS Pin Masquerades as Live E2EE GPS With Fabricated `±25m` Accuracy
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `encrypted_map_controller.dart:267-295, 598-619`, `encrypted_map_screen.dart:80-81, 155-159`, `dashboard_screen.dart:1895-1917, 1978-1984`
- **Evidence:** `applyOfflineSmsLocationReply` fabricates `accuracyMeters: 25`, `keyVersion: 1`, `userId: 'sms-ping-$sender'`. UI renders green `"Live GPS"`, `"End-to-end encrypted"`, `"AES-256 • Key v1"`, and `"Moving • Safe"`, passes it into `_evaluatePeerZones`, and lets users tap `"Refresh GPS"` (sending `targetUserId: 'sms-ping-...'` to the backend). Also, `selectCircle()` (`L545`) and `syncAfterCircleChange()` (`L411-418`) wipe SMS pins.
- **Recommended Correction:** Add `LocationSource { liveEncryptedGps, offlineSmsReply }`, nullable `accuracyMeters`, honest badge (`"Offline SMS Snapshot • Plaintext GSM"`), skip `_evaluatePeerZones` & backend ping, and preserve SMS pins across `selectCircle()`.
- **Suggested Regression Test:** Widget test rendering detail sheet for an SMS pin asserting `"End-to-end encrypted"` and `"Live GPS"` are NOT shown.

---

## Medium & Low GPS/Geofencing Findings

| ID | Severity | Confidence | Summary & File Reference |
| :--- | :--- | :--- | :--- |
| **QP-ADV-040** | Medium | Confirmed | **Mock locations still published & trigger Safe Zones/Trips** (`encrypted_map_controller.dart:909, 1153-1158`, `geofence_ml_filter.dart:71-72`). Initial fix always publishes; when ML is off, mocked fixes broadcast continuously; `hardSafetyOverride` ignores `gpsQualityProb == 0.0`. Fix: block or explicitly tag `reading.isMocked` before publishing and geofencing. |
| **QP-ADV-041** | Medium | Confirmed | **Polygon geofences lack exit hysteresis, allow zero-area/self-intersecting polygons & misplace concave labels; self vs Guardian trackers disagree** (`geofence_and_motion_engine.dart:74-76`, `encrypted_map_screen.dart:210-215`, `encrypted_map_controller.dart:128-131, 1533-1569`). Fix: apply edge-distance hysteresis to polygons, validate area ≥ 100 m² & non-self-intersection on save, and include `gpsQualityProb` in encrypted payloads so self and Guardian trackers agree. |
| **QP-ADV-044** | Low | Confirmed | **Global `° N, ° E` hemisphere hardcoding & frozen `"Just now"`/`"Live (N)"` UI without periodic tick** (`dashboard_screen.dart:1755`, `encrypted_map_screen.dart:323, 1126`). Fix: format `N/S` & `E/W` by sign, add 30s UI freshness tick, rename tab to `'Members (N)'`. |
