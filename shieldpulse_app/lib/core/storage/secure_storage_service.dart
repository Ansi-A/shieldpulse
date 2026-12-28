import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure local storage wrapper backed by Android EncryptedSharedPreferences.
///
/// Zero-knowledge guarantee:
/// - JWT access tokens and client-side AES-256-GCM key material stay exclusively
///   on-device inside platform-encrypted storage.
class SecureStorageService {
  SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  static const String _accessTokenKey = 'sp_access_token';
  static const String _apiBaseUrlKey = 'sp_api_base_url';
  static const String _deviceMasterKey = 'sp_device_aes256_master_key';
  static const String _identityPrivKeyPrefix = 'sp_x25519_priv_';
  static const String _circleKeyPrefix = 'sp_circle_aes256_';
  static const String _activeCheckInPrefix = 'sp_active_checkin_';
  static const String _activeTripPrefix = 'sp_active_trip_';
  static const String _cachedCircleDetailPrefix = 'sp_circle_detail_v1_';
  static const String _liveSharingPrefix = 'sp_live_sharing_';
  static const String _themeModeKey = 'sp_pref_theme_mode';
  static const String _reducedMotionKey = 'sp_pref_reduced_motion';
  static const String _smartLocationMlKey = 'sp_pref_smart_location_ml';
  static const String _impactDetectionEnabledKey =
      'sp_pref_impact_detection_enabled';
  static const String _sosAudioEnabledKey = 'sp_pref_sos_audio_enabled';
  static const String _offlineSmsEnabledKey = 'sp_pref_offline_sms_enabled';
  static const String _offlineSmsPingEnabledKey =
      'sp_pref_offline_sms_ping_enabled';
  static const String _offlineSmsNumberKey = 'sp_pref_offline_sms_number';
  static const String _offlineSmsNumbersKey = 'sp_pref_offline_sms_numbers_json';
  static const String _offlineSmsSimSlotKey = 'sp_pref_offline_sms_sim_slot';
  static const String _screenPrivacyEnabledKey =
      'sp_pref_screen_privacy_enabled';
  static const String _permissionsPromptSeenPrefix = 'sp_perm_prompt_seen_v2_';
  static const String _privacyOnboardingPrefix = 'sp_privacy_onboarded_';

  final FlutterSecureStorage _storage;

  Future<String?> readAccessToken() => _storage.read(key: _accessTokenKey);

  Future<void> writeAccessToken(String token) =>
      _storage.write(key: _accessTokenKey, value: token);

  Future<void> deleteAccessToken() => _storage.delete(key: _accessTokenKey);

  Future<String?> readApiBaseUrl() => _storage.read(key: _apiBaseUrlKey);

  Future<void> writeApiBaseUrl(String url) =>
      _storage.write(key: _apiBaseUrlKey, value: url);

  Future<void> deleteApiBaseUrl() => _storage.delete(key: _apiBaseUrlKey);

  Future<String?> readDeviceMasterKey() =>
      _storage.read(key: _deviceMasterKey);

  Future<void> writeDeviceMasterKey(String base64Key) =>
      _storage.write(key: _deviceMasterKey, value: base64Key);

  /// User-scoped X25519 private key seed (NEVER leaves this device).
  Future<String?> readIdentityPrivateKey(String userId) =>
      _storage.read(key: '$_identityPrivKeyPrefix$userId');

  Future<void> writeIdentityPrivateKey(String userId, String base64Seed) =>
      _storage.write(key: '$_identityPrivKeyPrefix$userId', value: base64Seed);

  /// User-scoped symmetric AES-256-GCM circle key (NEVER sent to backend).
  Future<String?> readCircleKey(
    String userId,
    String circleId, {
    int? keyVersion,
  }) async {
    if (keyVersion != null) {
      final versioned = await _storage.read(
        key: '$_circleKeyPrefix${userId}_${circleId}_v$keyVersion',
      );
      if (versioned != null && versioned.isNotEmpty) {
        return versioned;
      }
      if (keyVersion == 1) {
        return _storage.read(key: '$_circleKeyPrefix${userId}_$circleId');
      }
      return null;
    }
    return _storage.read(key: '$_circleKeyPrefix${userId}_$circleId');
  }

  Future<void> writeCircleKey(
    String userId,
    String circleId,
    String base64Key, {
    int? keyVersion,
  }) async {
    await _storage.write(
      key: '$_circleKeyPrefix${userId}_$circleId',
      value: base64Key,
    );
    if (keyVersion != null) {
      await _storage.write(
        key: '$_circleKeyPrefix${userId}_${circleId}_v$keyVersion',
        value: base64Key,
      );
    }
  }

  Future<void> deleteCircleKey(
    String userId,
    String circleId, {
    int maxVersion = 10,
  }) async {
    final prefix = '$_circleKeyPrefix${userId}_$circleId';
    await _storage.delete(key: prefix);
    for (int v = 1; v <= maxVersion; v++) {
      await _storage.delete(key: '${prefix}_v$v');
    }
    // QP-ADV-024: Also sweep any rotated key versions beyond maxVersion (v11+).
    try {
      final all = await _storage.readAll();
      for (final key in all.keys) {
        if (key == prefix || key.startsWith('${prefix}_v')) {
          await _storage.delete(key: key);
        }
      }
    } catch (_) {
      // Best-effort sweep if platform storage doesn't support readAll.
    }
  }

  /// User-scoped persisted active timed check-in deadline (SP-009).
  Future<DateTime?> readActiveCheckInDueAt(String userId) async {
    final raw = await _storage.read(key: '$_activeCheckInPrefix$userId');
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> writeActiveCheckInDueAt(String userId, DateTime dueAt) =>
      _storage.write(
        key: '$_activeCheckInPrefix$userId',
        value: dueAt.toUtc().toIso8601String(),
      );

  Future<void> deleteActiveCheckInDueAt(String userId) =>
      _storage.delete(key: '$_activeCheckInPrefix$userId');

  /// User-scoped persisted active MonitoredTrip JSON snapshot (SP-009).
  Future<String?> readActiveMonitoredTripJson(String userId) =>
      _storage.read(key: '$_activeTripPrefix$userId');

  Future<void> writeActiveMonitoredTripJson(String userId, String json) =>
      _storage.write(key: '$_activeTripPrefix$userId', value: json);

  Future<void> deleteActiveMonitoredTripJson(String userId) =>
      _storage.delete(key: '$_activeTripPrefix$userId');

  Future<String?> readCachedCircleDetailJson(String userId, String circleId) =>
      _storage.read(key: '$_cachedCircleDetailPrefix${userId}_$circleId');

  Future<void> writeCachedCircleDetailJson(
    String userId,
    String circleId,
    String json,
  ) =>
      _storage.write(
        key: '$_cachedCircleDetailPrefix${userId}_$circleId',
        value: json,
      );

  /// Persisted user intent for continuous live GPS sharing across restarts.
  /// Returns `null` when the user has never explicitly paused or toggled it.
  Future<bool?> readLiveSharingPreference(String userId) async {
    final raw = await _storage.read(key: '$_liveSharingPrefix$userId');
    if (raw == null) return null;
    return raw == 'true';
  }

  Future<bool> readLiveSharingEnabled(String userId) async {
    final raw = await _storage.read(key: '$_liveSharingPrefix$userId');
    return raw == 'true';
  }

  Future<void> writeLiveSharingEnabled(String userId, bool enabled) =>
      _storage.write(
        key: '$_liveSharingPrefix$userId',
        value: enabled ? 'true' : 'false',
      );

  Future<String?> readThemeMode() => _storage.read(key: _themeModeKey);

  Future<void> writeThemeMode(String mode) =>
      _storage.write(key: _themeModeKey, value: mode);

  Future<bool> readReducedMotion() async {
    final raw = await _storage.read(key: _reducedMotionKey);
    return raw == 'true';
  }

  Future<void> writeReducedMotion(bool enabled) =>
      _storage.write(key: _reducedMotionKey, value: enabled ? 'true' : 'false');

  Future<bool> readSmartLocationMlEnabled() async {
    final raw = await _storage.read(key: _smartLocationMlKey);
    if (raw == null || raw.isEmpty) return true;
    return raw == 'true';
  }

  Future<void> writeSmartLocationMlEnabled(bool enabled) => _storage.write(
        key: _smartLocationMlKey,
        value: enabled ? 'true' : 'false',
      );

  Future<bool> readImpactDetectionEnabled() async {
    final raw = await _storage.read(key: _impactDetectionEnabledKey);
    return raw == 'true';
  }

  Future<void> writeImpactDetectionEnabled(bool enabled) => _storage.write(
        key: _impactDetectionEnabledKey,
        value: enabled ? 'true' : 'false',
      );

  Future<bool> readSosAudioEnabled() async {
    final raw = await _storage.read(key: _sosAudioEnabledKey);
    if (raw == null || raw.isEmpty) return true;
    return raw == 'true';
  }

  Future<void> writeSosAudioEnabled(bool enabled) => _storage.write(
        key: _sosAudioEnabledKey,
        value: enabled ? 'true' : 'false',
      );

  Future<bool> readOfflineSmsEnabled() async {
    final raw = await _storage.read(key: _offlineSmsEnabledKey);
    return raw == 'true';
  }

  Future<void> writeOfflineSmsEnabled(bool enabled) => _storage.write(
        key: _offlineSmsEnabledKey,
        value: enabled ? 'true' : 'false',
      );

  Future<bool> readOfflineSmsPingEnabled() async {
    final raw = await _storage.read(key: _offlineSmsPingEnabledKey);
    return raw == 'true';
  }

  Future<void> writeOfflineSmsPingEnabled(bool enabled) => _storage.write(
        key: _offlineSmsPingEnabledKey,
        value: enabled ? 'true' : 'false',
      );

  Future<bool> readScreenPrivacyEnabled() async {
    final raw = await _storage.read(key: _screenPrivacyEnabledKey);
    return raw == 'true';
  }

  Future<void> writeScreenPrivacyEnabled(bool enabled) => _storage.write(
        key: _screenPrivacyEnabledKey,
        value: enabled ? 'true' : 'false',
      );

  Future<String> readOfflineSmsNumber() async {
    return (await _storage.read(key: _offlineSmsNumberKey)) ?? '';
  }

  Future<void> writeOfflineSmsNumber(String number) =>
      _storage.write(key: _offlineSmsNumberKey, value: number.trim());

  Future<List<String>> readOfflineSmsNumbers() async {
    final rawJson = await _storage.read(key: _offlineSmsNumbersKey);
    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList(growable: false);
        }
      } catch (_) {}
    }
    final legacy = (await readOfflineSmsNumber()).trim();
    return legacy.isEmpty ? const [] : [legacy];
  }

  Future<void> writeOfflineSmsNumbers(List<String> numbers) {
    final cleaned = numbers
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .take(5)
        .toList(growable: false);
    return Future.wait([
      _storage.write(key: _offlineSmsNumbersKey, value: jsonEncode(cleaned)),
      writeOfflineSmsNumber(cleaned.isEmpty ? '' : cleaned.first),
    ]);
  }

  /// Preferred Dual-SIM slot for offline GSM SMS fallback:
  /// `1` = SIM 2 (default), `0` = SIM 1, `-1` = System default SIM.
  Future<int> readOfflineSmsSimSlot() async {
    final raw = await _storage.read(key: _offlineSmsSimSlotKey);
    if (raw == null || raw.isEmpty) return 1;
    final parsed = int.tryParse(raw);
    if (parsed == -1 || parsed == 0 || parsed == 1) return parsed!;
    return 1;
  }

  Future<void> writeOfflineSmsSimSlot(int slot) =>
      _storage.write(key: _offlineSmsSimSlotKey, value: slot.toString());

  Future<bool> readPermissionsPromptSeen(String userId) async {
    final raw = await _storage.read(key: '$_permissionsPromptSeenPrefix$userId');
    return raw == 'true';
  }

  Future<void> writePermissionsPromptSeen(String userId) => _storage.write(
        key: '$_permissionsPromptSeenPrefix$userId',
        value: 'true',
      );

  Future<bool> readPrivacyOnboardingSeen(String userId) async {
    final raw = await _storage.read(key: '$_privacyOnboardingPrefix$userId');
    return raw == 'true';
  }

  Future<void> writePrivacyOnboardingSeen(String userId) =>
      _storage.write(key: '$_privacyOnboardingPrefix$userId', value: 'true');

  /// Remembers a Circle member's phone number locally so per-person offline
  /// SMS location pings are one-tap after the first entry.
  Future<String?> readMemberSmsPhone(String memberUserId) async {
    try {
      final raw = await _storage.read(key: 'sp_member_sms_phone_$memberUserId');
      final trimmed = raw?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeMemberSmsPhone(String memberUserId, String phone) async {
    try {
      final trimmed = phone.trim();
      if (trimmed.isEmpty) return;
      await _storage.write(
        key: 'sp_member_sms_phone_$memberUserId',
        value: trimmed,
      );
    } catch (_) {
      // Ignore in headless tests without platform channels.
    }
  }

  /// Persists the authenticated user's connected circle member roster locally
  /// so the Home screen shows all circle members + circle names immediately on
  /// app startup and while offline.
  Future<String?> readCachedConnectedMembersJson(String userId) async {
    try {
      final raw = await _storage.read(key: 'sp_connected_members_$userId');
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedConnectedMembersJson(
    String userId,
    String rawJson,
  ) async {
    try {
      await _storage.write(
        key: 'sp_connected_members_$userId',
        value: rawJson,
      );
    } catch (_) {
      // Ignore in headless tests without platform channels.
    }
  }

  Future<void> clearAuthSession() async {
    await deleteAccessToken();
  }
}

final secureStorageProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);
