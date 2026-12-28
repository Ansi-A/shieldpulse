import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../router/app_router.dart';

/// Reported Android notification permission status (SP-012).
enum NotificationPermissionStatus {
  unknown,
  granted,
  denied,
}

/// Deterministic positive 31-bit Android notification ID derived from [key]
/// using FNV-1a hashing so app restarts never reset IDs to `1000` and overwrite
/// unread alerts (SP-012).
int stableNotificationId(String key) {
  var hash = 0x811c9dc5;
  for (final codeUnit in key.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 1000 + (hash & 0x7fffffff) % 1000000000;
}

/// Fires native Android notifications strictly AFTER client-side AES-256-GCM
/// decryption of incoming circle alert payloads (zero plaintext on server).
class LocalNotificationService {
  LocalNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    void Function(NotificationPermissionStatus status)? onPermissionChanged,
    void Function(String route)? onSelectRoute,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _onPermissionChanged = onPermissionChanged,
        _onSelectRoute = onSelectRoute;

  static const String _safetyChannelId = 'shieldpulse_safety_alerts';
  static const String _safetyChannelName = 'ShieldPulse Safety & Zone Alerts';
  static const String _emergencyChannelId = 'shieldpulse_emergency_sos';
  static const String _emergencyChannelName = 'ShieldPulse Emergency SOS';
  static const int _maxDedupEntries = 200;

  final FlutterLocalNotificationsPlugin _plugin;
  final void Function(NotificationPermissionStatus status)?
      _onPermissionChanged;
  final void Function(String route)? _onSelectRoute;

  bool _initialized = false;
  int _fallbackSequence = 0;
  final LinkedHashSet<String> _recentDedupKeys = LinkedHashSet<String>();
  NotificationPermissionStatus _permissionStatus =
      NotificationPermissionStatus.unknown;

  NotificationPermissionStatus get permissionStatus => _permissionStatus;

  /// Records [dedupKey] and returns `true` if this key was already notified
  /// recently (SP-012 duplicate suppression).
  bool recordAndCheckDuplicate(String dedupKey) {
    if (_recentDedupKeys.contains(dedupKey)) {
      return true;
    }
    _recentDedupKeys.add(dedupKey);
    while (_recentDedupKeys.length > _maxDedupEntries) {
      _recentDedupKeys.remove(_recentDedupKeys.first);
    }
    return false;
  }

  void _setPermissionStatus(NotificationPermissionStatus status) {
    _permissionStatus = status;
    _onPermissionChanged?.call(status);
  }

  void _handlePayload(String? payload) {
    if (payload == null || !payload.startsWith('/')) return;
    _onSelectRoute?.call(payload);
  }

  Future<NotificationPermissionStatus> initialize() async {
    if (kIsWeb) return NotificationPermissionStatus.unknown;
    if (_initialized) return _permissionStatus;

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);
    try {
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (response) {
          _handlePayload(response.payload);
        },
      );
      _initialized = true;

      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        _handlePayload(launchDetails?.notificationResponse?.payload);
      }

      return await requestPermission();
    } catch (_) {
      // Ignore in headless unit/widget test environments without platform channels.
      return NotificationPermissionStatus.unknown;
    }
  }

  Future<NotificationPermissionStatus> requestPermission() async {
    if (kIsWeb) return NotificationPermissionStatus.unknown;
    try {
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin == null) {
        return NotificationPermissionStatus.unknown;
      }
      final requested = await androidPlugin.requestNotificationsPermission();
      final enabled = await androidPlugin.areNotificationsEnabled();
      final granted = (enabled ?? requested);
      if (granted == true) {
        _setPermissionStatus(NotificationPermissionStatus.granted);
      } else if (granted == false) {
        _setPermissionStatus(NotificationPermissionStatus.denied);
      }
      return _permissionStatus;
    } catch (_) {
      return NotificationPermissionStatus.unknown;
    }
  }

  Future<void> refreshPermissionStatus() async {
    if (kIsWeb) return;
    try {
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final enabled = await androidPlugin?.areNotificationsEnabled();
      if (enabled == true) {
        _setPermissionStatus(NotificationPermissionStatus.granted);
      } else if (enabled == false) {
        _setPermissionStatus(NotificationPermissionStatus.denied);
      }
    } catch (_) {
      // Ignore in headless test environments.
    }
  }

  Future<bool> showDecryptedSafetyAlert({
    required String title,
    required String body,
    bool isEmergency = false,
    String? dedupKey,
    String? routePayload,
  }) async {
    if (kIsWeb) return false;
    if (dedupKey != null &&
        dedupKey.isNotEmpty &&
        recordAndCheckDuplicate(dedupKey)) {
      return false;
    }

    if (!_initialized) {
      await initialize();
    }
    if (!_initialized) return false;

    final notificationId = dedupKey != null && dedupKey.isNotEmpty
        ? stableNotificationId(dedupKey)
        : stableNotificationId(
            '${DateTime.now().microsecondsSinceEpoch}:${_fallbackSequence++}:$title',
          );

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        isEmergency ? _emergencyChannelId : _safetyChannelId,
        isEmergency ? _emergencyChannelName : _safetyChannelName,
        channelDescription: isEmergency
            ? 'High-priority emergency SOS alerts from Trusted Safety Circles'
            : 'Calm background updates for safe zones, check-ins, and trips',
        importance: isEmergency ? Importance.max : Importance.defaultImportance,
        priority: isEmergency ? Priority.max : Priority.defaultPriority,
        enableVibration: isEmergency,
        playSound: isEmergency,
        visibility: NotificationVisibility.private,
        category: isEmergency
            ? AndroidNotificationCategory.alarm
            : AndroidNotificationCategory.status,
      ),
    );

    try {
      await _plugin.show(
        notificationId,
        title,
        body,
        details,
        payload: routePayload ?? (isEmergency ? '/safety' : '/maps'),
      );
      return true;
    } catch (_) {
      // Silently ignore when platform channel is unavailable in tests.
      return false;
    }
  }

  /// QP-ADV-038: Dismisses an active notification (e.g., when a peer SOS is resolved).
  Future<void> cancelNotificationByKey(String dedupKey) async {
    if (kIsWeb || dedupKey.isEmpty) return;
    try {
      await _plugin.cancel(stableNotificationId(dedupKey));
    } catch (_) {
      // Ignore in headless tests.
    }
  }
}

final notificationPermissionProvider =
    StateProvider<NotificationPermissionStatus>(
  (ref) => NotificationPermissionStatus.unknown,
);

final localNotificationServiceProvider = Provider<LocalNotificationService>(
  (ref) => LocalNotificationService(
    onPermissionChanged: (status) {
      ref.read(notificationPermissionProvider.notifier).state = status;
    },
    onSelectRoute: (route) {
      try {
        final authStatus = ref.read(authControllerProvider).status;
        if (authStatus != AuthStatus.authenticated) {
          // QP-ADV-009: Preserve cold-start notification deep link across /splash.
          ref.read(pendingNotificationRouteProvider.notifier).state = route;
          return;
        }
        ref.read(appRouterProvider).go(route);
      } catch (_) {
        // Ignore navigation errors if router is unavailable.
      }
    },
  ),
);
