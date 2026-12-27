# 12 — Prioritized Remediation Roadmap

Minimal, testable fixes ordered strictly by **life-safety risk → security/privacy risk → reliability → UX polish**. No speculative rewrites.

---

## P0 — Emergency & Cryptographic Release Blockers (Fix Immediately)

1. **Isolate Server Watchdogs (`QP-ADV-001`, `QP-ADV-014`):**
   - Wrap per-user iterations in `process_overdue_check_ins` & `process_deadman_switch_timeouts` in `try/except` with `db.rollback()`; skip/close orphaned circle-scoped check-ins; add atomic `UPDATE ... WHERE alert_fired = FALSE` + deterministic `client_event_id`.
2. **Guarantee SOS Delivery & Honest Offline State (`QP-ADV-004`, `QP-ADV-005`, `QP-ADV-006`, `QP-ADV-007`):**
   - Unconditionally call `safetyController.refreshAll()` + `circlesListController.silentRefresh()` on every WS `connected` event and fire local alarm notifications for unseen active peer SOS.
   - Persist offline background Covert SOS in encrypted Kotlin outbox + `WorkManager` retry.
   - Disarm Dead-Man's Switch before deleting JWT on logout; emit `deadman_battery_loss` on low-battery `shutdown-gasp`; allow resolving `deadman_battery_loss`.
   - Never render Green `"Checked In Safe"` on queued offline SOS resolve; protect `safety_sos_resolve` in `OfflineSyncQueueService`; `continue` on per-item 4xx; add backoff retry timer.
3. **Durable E2EE Key Rotation & SMS Protocol Auth (`QP-ADV-002`, `QP-ADV-003`, `QP-ADV-019`):**
   - Persist `key_rotation_required: bool` on `Circle` in Postgres, surface in `CircleSummaryResponse`, auto-rotate on owner sync, rotate `invite_code` on remove/leave (`QP-ADV-017`), and validate `key_version` on `/audio-clues`.
   - Upgrade `SmsLocationPingProtocol` to HKDF-derived subkey, ≥128-bit MAC binding `(sender, recipient, nonce, ts)`, persistent replay cache (`<= 2m` skew), trusted-circle sender allowlist, and authenticated `SP-LOC-RES:` replies.
4. **Fix Permanent Zone-Alert Silencing & Cold-Start SOS Deep Link (`QP-ADV-008`, `QP-ADV-009`):**
   - Add 3-minute time-bucket to `peer-zone:` `dedupKey` (or TTL in `LocalNotificationService._recentDedupKeys`).
   - Preserve `pendingNotificationRouteProvider` across `/splash` auth redirect in `app_router.dart`.

---

## P1 — High-Impact Security, Business Logic & UI Truth

5. **Privacy & Crypto Hardening (`QP-ADV-010`, `QP-ADV-016`, `QP-ADV-018`, `QP-ADV-020`):**
   - Delete/hide circle-scoped `SafetyEvent` rows on circle delete (stop `ON DELETE SET NULL` global leak).
   - Default `requireAuthenticatedSender = true` (block v1 downgrade) and make `transfer-ownership` a 2-step key-rotation handover.
   - Encrypt `COVERT_PREFS` with `EncryptedSharedPreferences`/AndroidKeyStore; scope SMS prefs by `userId`; clear `COVERT_PREFS` + `pendingJoinRequestBannerProvider` + `SafetyController` fields on logout.
   - Enable `FLAG_SECURE`, remove `showWhenLocked="true"`, set `VISIBILITY_PRIVATE` on safety/SMS notifications.
6. **Emergency Concurrency & Deterministic Fall Detection (`QP-ADV-011`, `QP-ADV-012`, `QP-ADV-015`):**
   - Fix `acknowledge_sos` `IntegrityError` retry + reject/no-op on resolved SOS.
   - Add dedicated `POST /safety/check-in/cancel` so cancelling a timer during SOS never emits green `check_in_ok`.
   - Make deterministic physics fall/crash detection independent of ML (ML must never veto physics); wire `gpsSpeedDropKmhOverride`; wake lock screen with full-screen alarm notification if backgrounded.
7. **GPS, Multi-Circle & UI Honesty (`QP-ADV-013`, `QP-ADV-028`, `QP-ADV-029`–`QP-ADV-034C`):**
   - Fix `dashboard_screen.dart:2232` RenderFlex overflow & update `theme_and_permissions_regression_test.dart:294` so **all 132/132 Flutter tests pass**.
   - Never display `"All clear"` during active acknowledged SOS or while offline; remove silent `autoStartSharingIfPermitted: true` from `"Open Live Circle Map"`; fix `ActivityScreen` `zone_exited`/`trip_started` strings; label SMS pins honestly (`LocationSource.offlineSmsReply`); reconcile clock skew via `serverUpdatedAt`; sanitize `NaN` in all 4 ML pipelines.

---

## P2 — Reliability, Hardening & Compliance

8. **Backend & Storage Hardening (`QP-ADV-021`–`QP-ADV-027`, `QP-ADV-034`–`QP-ADV-041`):**
   - Client UUIDv4 `circle_id` on create; filter SOS `receipts` by shared circles & constrain history to `joined_at`; trusted-proxy allowlist for `X-Forwarded-For`; global Dio `401` interceptor + `token_version` logout revocation.
   - Encrypt Drift SQLite with `sqlcipher_flutter_libs`; fix `deleteCircleKey` prefix scan (`v11+`); restrict `cleartextTrafficPermitted="true"` to `src/debug/`; add `DELETE /users/me`.
   - Fix `StealthModeController.build()` (`ref.listen` instead of `ref.watch`), cancel resolved SOS notifications, block/tag mock GPS, add polygon exit hysteresis & self-intersection validation.

---

## P3 — Optional Product Polish & Low-Severity Items

9. **UX & Product Refinements (`QP-ADV-042`–`QP-ADV-044`, `IMP-01`–`IMP-06`):**
   - Time-limited sharing presets (`1h/4h/Trip`), per-zone `"Protected members only"` toggle, hemisphere `N/S/E/W` formatting, 30s UI freshness tick, dark-mode contrast cleanup, remove `(1, '1m (Test)')` from release builds, unify `"ShieldPulse"` terminology.
