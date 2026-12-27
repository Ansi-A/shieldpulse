# 05 — Adversarial Security & Privacy Audit

---

## 1. Critical & High Security Findings

### QP-ADV-002 — Non-Durable Key Rotation (`requires_key_rotation` Lost on Disconnect/Restart)
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/models/circle.py:28-71`, `shieldpulse_backend/app/routers/circles.py:733-784`, `locations.py:92`, `zones.py:98, 272`, `safety.py:1314-1378`
- **Evidence:** `requires_key_rotation` is only sent via ephemeral WS. If the owner is offline or the server restarts, the departed member retains the active key indefinitely; backend never rejects old-key writes; `upload_sos_audio_clue` does not even check `key_version == circle.key_version`.
- **Recommended Correction:** Persist `key_rotation_required: bool` on `Circle` in Postgres, expose it in `CircleSummaryResponse`, auto-rotate on owner's next sync, and validate `key_version` on `/audio-clues`.
- **Suggested Regression Test:** Depart member while owner WS is disconnected → restart app/reconnect owner → assert `GET /circles` returns `key_rotation_required: true` and triggers automatic key rotation.

### QP-ADV-003 — `SmsLocationPingProtocol` 21-Minute Replay, No Sender Binding/Allowlist & Raw AES Key Reuse
- **Severity:** Critical | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/android/app/src/main/kotlin/com/shieldpulse/shieldpulse_app/SmsLocationPingReceiver.kt:48-123, 200-273`
- **Evidence:** Uses raw 256-bit AES-GCM circle key directly as HMAC-SHA256 key (no HKDF domain separation), truncates digest to **72 bits (9 bytes)**, accepts `±10 min` clock skew (21-minute window) with **zero replay cache**, does not bind sender/recipient phone numbers in the MAC, and replies directly to arbitrary `sender` without checking a trusted circle phone allowlist.
- **Attacker Scenario:** Observing one `SP-LOC-REQ:<ts>:<tag>` SMS (lock screen, SS7, or malicious circle member) lets an attacker resend it from any SIM every 45s for 20 minutes and receive the victim's plaintext GPS coordinates directly.
- **Recommended Correction:** Derive a dedicated SMS key via HKDF-SHA256 (`"shieldpulse-sms-ping-v1"`), use ≥128-bit MAC binding `(senderPhone, targetPhone, nonce, timestamp)`, enforce a persistent replay cache with `<= 2 min` skew, and require `sender` to match an on-device allowlist of trusted circle phone numbers.
- **Suggested Regression Test:** Kotlin unit test asserting (a) replaying an identical valid `SP-LOC-REQ` is rejected, and (b) a valid `SP-LOC-REQ` from an unknown sender is dropped.

### QP-ADV-016 — Ownership Transfer Permanently Breaks v2 Envelope Unsealing + v2-to-v1 Downgrade Allowed
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_app/lib/core/crypto/circle_key_exchange.dart:206-231, 268-277, 323-330`, `circles_repository.dart:183-189, 338-344`, `shieldpulse_backend/app/routers/circles.py:89-94, 551-607`, `schemas/circle.py:52-54`
- **Evidence:**
  1. **v1 Downgrade:** `unsealCircleKey` defaults `requireAuthenticatedSender = false` and neither caller passes `true`; backend allows `envelope_version in (1, 2)`. A compromised server/MITM can replace any member's v2 envelope with a forged v1 envelope encrypting an attacker-chosen AES key.
  2. **Ownership Transfer Break:** `POST /transfer-ownership` changes `circle.owner_id` (and thus `owner_public_key_b64`) without re-sealing member envelopes, causing `unsealCircleKey` to fail with `senderPubB64 != expectedSenderPublicKeyBase64` for every member.
- **Recommended Correction:** Default `requireAuthenticatedSender = true`, reject `envelope_version < 2` in backend schemas, and make ownership transfer a 2-step handover requiring the new owner to submit rotated v2 envelopes.
- **Suggested Regression Test:** Unit test asserting `unsealCircleKey` rejects v1 envelopes; integration test transferring ownership and asserting unseal succeeds for all members.

### QP-ADV-017 — Removed/Departed Members Retain Valid `invite_code`
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `shieldpulse_backend/app/routers/circles.py:106, 615-669, 733-784`
- **Evidence:** Every active member receives `circle.invite_code`, and neither `remove_member` nor `leave_circle` rotates it. A removed member can immediately reuse the old code to spam join requests or be accidentally re-approved.
- **Recommended Correction:** Rotate `circle.invite_code = _generate_invite_code(db)` automatically inside `remove_member` and `leave_circle`.
- **Suggested Regression Test:** Pytest: remove member → attempt `POST /circles/join` with pre-removal code → assert HTTP `404`.

### QP-ADV-018 — Plaintext 7-Day JWT, Emergency Contacts & GPS Replies in Unencrypted `SharedPreferences` + Cross-Account Remnants
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `MainActivity.kt:45, 188-203, 315-336`, `SmsLocationPingReceiver.kt:300-301`, `secure_storage_service.dart:32-37, 205-274, 296-317`, `auth_repository.dart:127-136`, `stealth_mode_controller.dart:115-135`
- **Evidence:**
  1. `quietpane_covert_prefs.xml` stores 7-day Bearer JWT (`access_token`), emergency phone numbers, and `last_sms_loc_reply_json` (raw GPS) in plaintext XML.
  2. `SecureStorageService` stores `offline_sms_enabled`, `offline_sms_ping_enabled`, `offline_sms_numbers_json`, and `sp_member_sms_phone_*` globally (not user-scoped) and never clears them on logout.
  3. `AuthRepository.clearSession()` does not directly wipe `COVERT_PREFS` (relies on `StealthModeController` being mounted), and `offline_sms_ping_enabled` + `last_sms_loc_reply_json` are never cleared on logout.
  4. `pendingJoinRequestBannerProvider` (`circles_controller.dart:29-30`) is never cleared on logout.
- **Recommended Correction:** Encrypt `COVERT_PREFS` with `EncryptedSharedPreferences` / AndroidKeyStore; scope SMS preferences by `userId`; invoke an atomic `clearNativeCovertState` channel call directly inside `AuthRepository.clearSession()`; reset `pendingJoinRequestBannerProvider` on logout.
- **Suggested Regression Test:** Account A sets SMS numbers & logs out → Account B logs in → assert SMS numbers empty, `pendingJoinRequestBannerProvider == null`, and `quietpane_covert_prefs.xml` contains no plaintext JWT.

### QP-ADV-019 — Unauthenticated `SP-LOC-RES:` SMS Reply Spoofing (Fake GPS Injection)
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `SmsLocationPingReceiver.kt:125-154, 275-325`
- **Evidence:** Any external attacker sending `SP-LOC-RES:<lat>,<lng>|Bat:5%` to a Guardian's phone number injects fake GPS coordinates onto the Guardian's map and fires a high-priority notification with zero MAC or sender verification.
- **Recommended Correction:** Authenticate `SP-LOC-RES:` with a keyed HMAC-SHA256 tag (bound to request nonce + coords + battery) and verify sender against trusted circle phone numbers.
- **Suggested Regression Test:** Unit test feeding unsigned `SP-LOC-RES:37.77,-122.41|Bat:50%` from unknown sender and asserting it is dropped.

### QP-ADV-020 — Missing `FLAG_SECURE`, `android:showWhenLocked="true"`, and Unredacted Lock-Screen Notifications
- **Severity:** High | **Confidence:** Confirmed
- **Files:** `AndroidManifest.xml:28`, `MainActivity.kt:110-117`, `local_notification_service.dart:171-186`, `SmsLocationPingReceiver.kt:312-324, 416-424`
- **Evidence:** `MainActivity` never sets `FLAG_SECURE` (app-switcher thumbnails leak maps, invite codes, ICE notes); `android:showWhenLocked="true"` lets `MainActivity` render over lock screen; notifications omit `NotificationVisibility.private` / `VISIBILITY_PRIVATE`, displaying exact GPS coordinates, safe zone names, and SOS text on the lock screen.
- **Recommended Correction:** Add `FLAG_SECURE` (privacy default ON), remove `android:showWhenLocked="true"` from `MainActivity`, and set `VISIBILITY_PRIVATE` with generic public text on all safety/SMS notifications.
- **Suggested Regression Test:** Assert `AndroidNotificationDetails.visibility == NotificationVisibility.private` and `FLAG_SECURE` is set on `MainActivity`.

---

## 2. Medium & Low Security / Privacy Findings

| ID | Severity | Confidence | Summary & File Reference |
| :--- | :--- | :--- | :--- |
| **QP-ADV-021** | Medium | Confirmed | **Cross-circle envelope replay when `circle_id` is omitted on `createCircle`** (`circles_repository.dart:115-120`, `circle_key_exchange.dart:280-282`). Fix: supply client UUIDv4 `circle_id` on create and reject `envelopeCircleId == null` in v2. |
| **QP-ADV-022** | Medium | Confirmed | **Cross-circle PII/social-graph leakage in SOS `receipts` & pre-join historical `GET /safety/events`** (`safety.py:146-177, 921-981`). Fix: filter receipts to shared-circle peers and constrain non-self events to `created_at >= membership.joined_at`. |
| **QP-ADV-023** | Medium | Confirmed | **Rate-limit bypass via untrusted `X-Forwarded-For`, 7-day non-revocable JWTs, no WS `is_active` recheck** (`rate_limit.py:67-69`, `config.py:40`, `ws.py:116-143`). Fix: `TRUSTED_PROXY_IPS` allowlist + `token_version` + `/auth/logout` revocation. |
| **QP-ADV-024** | Medium | Confirmed | **`deleteCircleKey` hardcodes `maxVersion = 10`, leaving `v11+` keys orphaned** (`secure_storage_service.dart:109-120`). Fix: enumerate `_storage.readAll()` by prefix and delete all versions. |
| **QP-ADV-025** | Medium | Confirmed | **Plaintext Drift SQLite DB (`shieldpulse_core.sqlite`)** stores PII, medical/ICE notes, active invite codes, and offline SOS payloads (`app_database.dart:15-73, 204-210`). Fix: encrypt with `sqlcipher_flutter_libs` using `sp_device_aes256_master_key`. |
| **QP-ADV-026** | Medium | Confirmed | **No account deletion (`DELETE /users/me`) or retention TTL purge** (`auth.py`, `models/safety.py`). Fix: implement password-verified `DELETE /users/me` + retention TTL for alerts/audio clues. |
| **QP-ADV-027** | Medium | Confirmed | **Global `cleartextTrafficPermitted="true"` in release `network_security_config.xml` & temp plaintext `.m4a` files in `cacheDir`** (`network_security_config.xml:19`, `NativeBlackBoxAudioHelper.kt:122`, `MainActivity.kt:557`). Fix: restrict cleartext to `src/debug/`, scrub `qp_*.m4a` on startup, use in-memory `MediaDataSource`. |
| **QP-ADV-042** | Low | Confirmed | **`NO_GPS` SMS reply leaks reachability, battery %, and `"ShieldPulse:"` presence** (`SmsLocationPingReceiver.kt:235-252`). |
| **QP-ADV-043** | Low | Confirmed | **Missing rate limits & active-SOS cap on `POST /safety/shutdown-gasp` and other safety mutations** (`safety.py:1135-1208`). |

## 3. Verified Non-Issues (Not a Bug)
- `android:allowBackup="false"` is properly set (`AndroidManifest.xml:21`).
- Active shared-circle RBAC is enforced on `/locations`, `/zones`, `/alerts`, `/sos/{id}/audio-clues`, `/deliver`, and `/acknowledge`.
- WebSocket rejects `?token=` query parameters with close code `4401` (`ws.py:68-70`).
