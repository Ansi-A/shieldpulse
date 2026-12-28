import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Inserted cellular SIM card metadata returned by Android SubscriptionManager.
class DetectedSimInfo {
  const DetectedSimInfo({
    required this.slotIndex,
    required this.displayName,
    required this.carrierName,
  });

  final int slotIndex; // 0 = SIM 1, 1 = SIM 2
  final String displayName;
  final String carrierName;

  String get shortLabel {
    final simTitle = 'SIM ${slotIndex + 1}';
    final carrier = carrierName.trim().isNotEmpty
        ? carrierName.trim()
        : displayName.trim();
    if (carrier.isEmpty || carrier.toLowerCase() == simTitle.toLowerCase()) {
      return simTitle;
    }
    final clipped = carrier.length > 10 ? carrier.substring(0, 10) : carrier;
    return '$simTitle · $clipped';
  }
}

/// Snapshot of native Android runtime & system permissions used by Quietpane.
class NativeHardwarePermissions {
  const NativeHardwarePermissions({
    this.microphone = false,
    this.sms = false,
    this.accessibility = false,
    this.camera = false,
  });

  final bool microphone;
  final bool sms;
  final bool accessibility;
  final bool camera;
}

/// Real hardware battery snapshot read from Android BatteryManager.
class DeviceBatteryInfo {
  const DeviceBatteryInfo({
    this.percent,
    this.isCharging = false,
  });

  final int? percent;
  final bool isCharging;
}

/// Hardware event emitted from native Android (`ACTION_SHUTDOWN` or covert
/// pocket hardware button combos).
class DeviceHardwareEvent {
  const DeviceHardwareEvent({
    required this.type,
    this.batteryPercent,
    this.isCharging = false,
    this.alreadySentInNative = false,
    this.senderPhone,
    this.latitude,
    this.longitude,
    this.receivedAtMs,
    this.impactFeatures,
    this.aMagG,
    this.gyroRadS,
    this.tiltDeg,
  });

  final String type;
  final int? batteryPercent;
  final bool isCharging;
  final bool alreadySentInNative;
  final String? senderPhone;
  final double? latitude;
  final double? longitude;
  final int? receivedAtMs;
  final List<double>? impactFeatures;
  final double? aMagG;
  final double? gyroRadS;
  final double? tiltDeg;
}

class OfflineLocationPingResult {
  const OfflineLocationPingResult({
    required this.ok,
    this.error,
  });

  final bool ok;
  final String? error;
}

/// Native Android bridge over `quietpane/hardware` channels.
///
/// Gracefully degrades to no-op defaults in headless unit/widget tests.
class DeviceHardwareService {
  static const MethodChannel _methodChannel =
      MethodChannel('quietpane/hardware');
  static const EventChannel _eventChannel =
      EventChannel('quietpane/hardware_events');

  Future<DeviceBatteryInfo> getBatteryInfo() async {
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>('getBatteryInfo');
      if (raw is Map) {
        final pct = raw['percent'];
        return DeviceBatteryInfo(
          percent: pct is num ? pct.toInt().clamp(0, 100) : null,
          isCharging: raw['isCharging'] == true,
        );
      }
    } catch (_) {
      // Headless tests or non-Android platforms.
    }
    return const DeviceBatteryInfo();
  }

  Future<void> setExcludeFromRecents(bool exclude) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'setExcludeFromRecents',
        {'exclude': exclude},
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Toggles Android `FLAG_SECURE` (screenshot & recent-apps thumbnail block).
  Future<void> setScreenPrivacyEnabled(bool enabled) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'setScreenPrivacyEnabled',
        {'enabled': enabled},
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  Future<bool> isAccessibilityTriggerEnabled() async {
    try {
      final res = await _methodChannel
          .invokeMethod<dynamic>('isAccessibilityTriggerEnabled');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAccessibilitySettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openAccessibilitySettings');
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  Future<void> openAppInfoSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openAppInfoSettings');
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  Future<void> openNotificationSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openNotificationSettings');
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  Future<void> openLocationSettings() async {
    try {
      await _methodChannel.invokeMethod<void>('openLocationSettings');
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Triggers a strong native Android vibration pulse for urgent alerts
  /// (such as the Fall / Crash Detection "Are you okay?" countdown).
  Future<void> vibrateImpactPulse({int durationMs = 350}) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'vibrateImpactPulse',
        {'durationMs': durationMs},
      );
    } catch (_) {
      // Headless tests or non-Android platforms.
    }
  }

  /// Enables or disables ~25 Hz live IMU telemetry for the Settings AI Sensor Lab.
  Future<bool> setImpactTelemetryEnabled(bool enabled) async {
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'setImpactTelemetryEnabled',
        {'enabled': enabled},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Atomically wipes all native `COVERT_PREFS` entries on logout (QP-ADV-018).
  Future<void> clearNativeCovertState() async {
    try {
      await _methodChannel.invokeMethod<bool>('clearNativeCovertState');
    } catch (_) {
      // Headless tests or non-Android platforms.
    }
  }

  /// Consumes any offline background Covert SOS payloads persisted by
  /// `QuietpaneHardwareTriggerService` so Flutter's `OfflineSyncQueueService`
  /// can deliver them cleanly once connectivity returns (QP-ADV-005).
  Future<List<Map<String, dynamic>>> consumePendingBackgroundSosOutbox() async {
    try {
      final raw = await _methodChannel.invokeMethod<String>(
        'consumePendingBackgroundSosOutbox',
      );
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// Arms Android's ~0.01 mA hardware `TYPE_SIGNIFICANT_MOTION` one-shot trigger
  /// so GPS can sleep at 0 mA while stationary inside a Safe Zone and wake
  /// immediately when the user starts walking away.
  Future<bool> armSignificantMotionWake() async {
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'armSignificantMotionWake',
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> cancelSignificantMotionWake() async {
    try {
      await _methodChannel.invokeMethod<void>('cancelSignificantMotionWake');
    } catch (_) {}
  }

  Future<NativeHardwarePermissions> checkRuntimePermissions() async {
    try {
      final raw = await _methodChannel
          .invokeMethod<dynamic>('checkRuntimePermissions');
      if (raw is Map) {
        return NativeHardwarePermissions(
          microphone: raw['microphone'] == true,
          sms: raw['sms'] == true,
          accessibility: raw['accessibility'] == true,
          camera: raw['camera'] == true,
        );
      }
    } catch (_) {
      // Headless test fallback.
    }
    return const NativeHardwarePermissions();
  }

  Future<bool> requestMicrophonePermission() async {
    try {
      final res = await _methodChannel
          .invokeMethod<dynamic>('requestMicrophonePermission');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestCameraPermission() async {
    try {
      final res =
          await _methodChannel.invokeMethod<dynamic>('requestCameraPermission');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestSmsPermission() async {
    try {
      final res =
          await _methodChannel.invokeMethod<dynamic>('requestSmsPermission');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// Queries Android SubscriptionManager for active inserted SIM cards.
  Future<List<DetectedSimInfo>> getAvailableSims() async {
    try {
      final raw =
          await _methodChannel.invokeMethod<dynamic>('getAvailableSims');
      if (raw is List) {
        return raw
            .whereType<Map>()
            .map(
              (m) => DetectedSimInfo(
                slotIndex: (m['slotIndex'] as num?)?.toInt() ?? 0,
                displayName: (m['displayName'] as String?) ?? '',
                carrierName: (m['carrierName'] as String?) ?? '',
              ),
            )
            .toList(growable: false);
      }
    } catch (_) {
      // Ignore outside Android runtime.
    }
    return const [];
  }

  /// Syncs active circle AES-256-GCM keys to AndroidKeyStore-wrapped storage
  /// so black-screen / app-closed Covert SOS can record, encrypt, and upload
  /// 15s ambient audio clues natively without waking Flutter UI.
  Future<void> syncAudioCircleKeys(String keysJson) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'syncAudioCircleKeys',
        {'keysJson': keysJson},
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Silently records a compact AAC/M4A ambient audio clip (default 15s)
  /// directly into memory and deletes the temporary plaintext cache file
  /// immediately on Android before returning raw bytes for AES-256-GCM encryption.
  Future<Uint8List?> recordAudioClue({int durationSeconds = 15}) async {
    try {
      final res = await _methodChannel.invokeMethod<dynamic>(
        'recordAudioClue',
        {'durationSeconds': durationSeconds},
      );
      if (res is Uint8List && res.isNotEmpty) {
        return res;
      }
    } catch (_) {
      // Ignore outside Android runtime or if mic permission is denied.
    }
    return null;
  }

  /// Plays decrypted audio bytes via native Android MediaPlayer and deletes
  /// the temporary playback buffer immediately after playback finishes.
  Future<bool> playAudioBytes(Uint8List bytes) async {
    try {
      final res = await _methodChannel.invokeMethod<dynamic>(
        'playAudioBytes',
        {'bytes': bytes},
      );
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopAudioPlayback() async {
    try {
      await _methodChannel.invokeMethod<void>('stopAudioPlayback');
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Sends an offline cellular GSM SMS directly through the device's own SIM
  /// card when Wi-Fi / mobile data is unavailable. Zero external APIs.
  ///
  /// [simSlot]: `1` = SIM 2 (default), `0` = SIM 1, `-1` = System default SIM.
  Future<bool> sendOfflineSms({
    List<String> phoneNumbers = const [],
    String? phoneNumber,
    required String message,
    int simSlot = -1,
  }) async {
    final targets = [
      ...phoneNumbers,
      if (phoneNumber != null && phoneNumber.trim().isNotEmpty)
        phoneNumber.trim(),
    ].map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (targets.isEmpty) return false;
    try {
      final res = await _methodChannel.invokeMethod<dynamic>(
        'sendOfflineSms',
        {
          'phoneNumbers': targets,
          'phoneNumber': targets.first,
          'message': message,
          'simSlot': simSlot,
        },
      );
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// Syncs offline GSM SMS fallback configuration to native Android so
  /// `QuietpaneHardwareTriggerService` can fire SIM SMS to ALL saved contacts
  /// even when the app is closed or the screen is completely black and offline.
  Future<void> syncOfflineSmsConfig({
    required bool enabled,
    required List<String> phoneNumbers,
    required int simSlot,
    String? userFullName,
  }) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'syncOfflineSmsConfig',
        {
          'enabled': enabled,
          'phoneNumbers': phoneNumbers,
          'phoneNumber': phoneNumbers.isEmpty ? '' : phoneNumbers.first,
          'simSlot': simSlot,
          'userFullName': userFullName,
        },
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Syncs the active JWT + local server URL to native Android so
  /// `QuietpaneHardwareTriggerService` can fire Covert SOS directly even when
  /// the app is completely closed or the screen is off.
  Future<void> syncCovertSession({
    required String? accessToken,
    required String? apiBaseUrl,
    bool resetCount = false,
    bool sosAudioEnabled = true,
  }) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'syncCovertSession',
        {
          'accessToken': accessToken,
          'apiBaseUrl': apiBaseUrl,
          'resetCount': resetCount,
          'sosAudioEnabled': sosAudioEnabled,
        },
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  Future<void> syncOfflineSmsPingConfig({required bool enabled}) async {
    try {
      await _methodChannel.invokeMethod<void>(
        'syncOfflineSmsPingConfig',
        {'enabled': enabled},
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
  }

  /// Starts or stops the native Android 50 Hz accelerometer/gyroscope Fall &
  /// Crash Impact Monitor. Stopped cleanly when disabled for zero battery use.
  Future<bool> setImpactDetectionEnabled(bool enabled) async {
    try {
      final res = await _methodChannel.invokeMethod<dynamic>(
        'setImpactDetectionEnabled',
        {'enabled': enabled},
      );
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// Dispatches an HMAC-SHA256-authenticated offline SMS location ping to a
  /// trusted Circle member's phone number using the active Circle AES-256 key.
  Future<OfflineLocationPingResult> sendOfflineLocationPing({
    required String phoneNumber,
    String? circleId,
    required int simSlot,
  }) async {
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>(
        'sendOfflineLocationPing',
        {
          'phoneNumber': phoneNumber.trim(),
          'circleId': circleId,
          'simSlot': simSlot,
        },
      );
      if (raw is Map) {
        return OfflineLocationPingResult(
          ok: raw['ok'] == true,
          error: raw['error'] as String?,
        );
      }
      return const OfflineLocationPingResult(
        ok: false,
        error: 'Unable to send offline SMS ping on this device.',
      );
    } catch (_) {
      return const OfflineLocationPingResult(
        ok: false,
        error: 'Offline SMS ping is only available on Android devices.',
      );
    }
  }

  /// Reads and clears the newest cached offline SMS location reply (if any)
  /// received while the app was closed.
  Future<DeviceHardwareEvent?> consumeLatestSmsLocationReply() async {
    try {
      final rawJson = await _methodChannel
          .invokeMethod<String>('consumeLatestSmsLocationReply');
      if (rawJson == null || rawJson.isEmpty) return null;
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final lat = (decoded['latitude'] as num?)?.toDouble();
      final lng = (decoded['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) return null;
      final bat = (decoded['batteryPercent'] as num?)?.toInt();
      return DeviceHardwareEvent(
        type: 'sms_location_reply',
        senderPhone: (decoded['senderPhone'] as String?) ?? 'Circle Member',
        latitude: lat,
        longitude: lng,
        batteryPercent: bat,
        receivedAtMs: (decoded['receivedAtMs'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  Stream<DeviceHardwareEvent>? _sharedEvents;

  /// Returns a single shared broadcast stream over the native `EventChannel`
  /// so multiple Riverpod controllers (Dead-Man's Switch + Stealth Covert SOS)
  /// can listen and rebuild independently without ever cancelling the single
  /// Android `EventSink`.
  Stream<DeviceHardwareEvent> hardwareEvents() {
    if (_sharedEvents != null) return _sharedEvents!;
    final controller = StreamController<DeviceHardwareEvent>.broadcast();
    try {
      _eventChannel.receiveBroadcastStream().listen(
        (raw) {
          if (raw is Map) {
            final type = (raw['type'] as String?) ?? 'unknown';
            final pct = raw['percent'] ?? raw['batteryPercent'];
            final rawFeatures = raw['features'];
            List<double>? parsedFeatures;
            if (rawFeatures is List && rawFeatures.isNotEmpty) {
              parsedFeatures = rawFeatures
                  .map((v) => v is num ? v.toDouble() : 0.0)
                  .toList(growable: false);
            }
            controller.add(
              DeviceHardwareEvent(
                type: type,
                batteryPercent: pct is num ? pct.toInt().clamp(0, 100) : null,
                isCharging: raw['isCharging'] == true,
                alreadySentInNative: raw['alreadySentInNative'] == true,
                senderPhone: raw['senderPhone'] as String?,
                latitude: (raw['latitude'] as num?)?.toDouble(),
                longitude: (raw['longitude'] as num?)?.toDouble(),
                receivedAtMs: (raw['receivedAtMs'] as num?)?.toInt(),
                impactFeatures: parsedFeatures,
                aMagG: (raw['aMagG'] as num?)?.toDouble(),
                gyroRadS: (raw['gyroRadS'] as num?)?.toDouble(),
                tiltDeg: (raw['tiltDeg'] as num?)?.toDouble(),
              ),
            );
          }
        },
        onError: (_) {
          // Ignore platform channel errors in headless test environments.
        },
      );
    } catch (_) {
      // Ignore outside Android runtime.
    }
    _sharedEvents = controller.stream;
    return _sharedEvents!;
  }
}

final deviceHardwareServiceProvider = Provider<DeviceHardwareService>(
  (ref) => DeviceHardwareService(),
);
