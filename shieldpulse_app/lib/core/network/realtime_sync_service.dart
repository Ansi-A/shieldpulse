import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../features/auth/presentation/auth_controller.dart';
import '../../features/circles/presentation/circles_controller.dart';
import '../../features/maps/presentation/encrypted_map_controller.dart';
import '../../features/safety/data/safety_repository.dart';
import '../../features/safety/presentation/safety_controller.dart';
import '../config/app_config.dart';
import '../notifications/local_notification_service.dart';
import '../storage/secure_storage_service.dart';
import 'api_client.dart';
import 'offline_sync_queue.dart';

enum RealtimeSyncStatus {
  disconnected,
  connecting,
  connected,
}

/// Converts an HTTP(S) API base URL into the WebSocket endpoint URI WITHOUT
/// embedding authentication tokens in URL query parameters (SP-005).
Uri buildRealtimeWsUri(String httpBaseUrl) {
  final base = Uri.parse(AppConfig.normalizeBaseUrl(httpBaseUrl));
  final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
  return base.replace(
    scheme: wsScheme,
    path: '${AppConfig.apiV1Path}/ws',
    queryParameters: null,
    query: null,
  );
}

/// Maintains a persistent, auto-reconnecting WebSocket connection while the
/// user is signed in so Circles, approvals, and Encrypted Map pins sync live
/// without manual pull-to-refresh.
class RealtimeSyncController extends Notifier<RealtimeSyncStatus> {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _pongTimeoutTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _awaitingPong = false;
  bool _isConnecting = false;
  bool _disposed = false;

  @override
  RealtimeSyncStatus build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _teardown();
    });

    final authState = ref.watch(authControllerProvider);
    ref.watch(apiBaseUrlProvider);

    if (authState.status == AuthStatus.authenticated) {
      Future.microtask(_connect);
      return RealtimeSyncStatus.connecting;
    } else {
      _teardown();
      return RealtimeSyncStatus.disconnected;
    }
  }

  void _teardown() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;
    _awaitingPong = false;
    _sub?.cancel();
    _sub = null;
    try {
      _channel?.sink.close();
    } catch (_) {
      // Ignore close errors on already-closed sockets.
    }
    _channel = null;
  }

  /// Called when Android brings the app back to the foreground after screen-off
  /// or Doze (SP-011). Immediately detects half-open sockets or reconnects.
  void onAppResumed() {
    if (_disposed) return;
    final authState = ref.read(authControllerProvider);
    if (authState.status != AuthStatus.authenticated) return;

    if (state != RealtimeSyncStatus.connected || _channel == null) {
      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      Future.microtask(_connect);
      return;
    }

    // Socket appears connected — probe liveness with a 5s pong deadline so a
    // silently dropped Android Doze socket heals immediately on unlock.
    try {
      _awaitingPong = true;
      _channel?.sink.add(jsonEncode({'type': 'ping'}));
      _pongTimeoutTimer?.cancel();
      _pongTimeoutTimer = Timer(const Duration(seconds: 5), () {
        if (!_disposed && _awaitingPong) {
          _scheduleReconnect();
        }
      });
    } catch (_) {
      _scheduleReconnect();
    }
  }

  Future<void> _connect() async {
    if (_disposed || _isConnecting) return;
    final authState = ref.read(authControllerProvider);
    if (authState.status != AuthStatus.authenticated) return;

    _isConnecting = true;
    try {
      final token = await ref.read(secureStorageProvider).readAccessToken();
      if (_disposed || token == null || token.isEmpty) return;

      _teardown();
      state = RealtimeSyncStatus.connecting;

      final baseUrl = ref.read(apiBaseUrlProvider);
      final uri = buildRealtimeWsUri(baseUrl);

      final WebSocketChannel channel;
      if (kIsWeb) {
        channel = WebSocketChannel.connect(uri);
        channel.sink.add(jsonEncode({'type': 'auth', 'token': token}));
      } else {
        channel = IOWebSocketChannel.connect(
          uri,
          headers: {'Authorization': 'Bearer $token'},
        );
      }
      _channel = channel;

      _sub = channel.stream.listen(
        _onMessage,
        onError: (_) => _handleSocketClosed(),
        onDone: _handleSocketClosed,
        cancelOnError: true,
      );

      // 45s keepalive cuts cellular radio wakeups nearly in half while staying
      // safely inside NAT/Cloudflare idle windows (server idle timeout = 110s).
      _pingTimer = Timer.periodic(const Duration(seconds: 45), (_) {
        if (_awaitingPong) {
          // Previous ping never received a pong — TCP socket is half-open.
          _scheduleReconnect();
          return;
        }
        try {
          _awaitingPong = true;
          _channel?.sink.add(jsonEncode({'type': 'ping'}));
        } catch (_) {
          _scheduleReconnect();
        }
      });
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _isConnecting = false;
    }
  }

  void _handleSocketClosed() {
    if (_disposed) return;
    final closeCode = _channel?.closeCode;
    if (closeCode == 4401) {
      // SP-005: Token expired or revoked — stop reconnecting and verify session.
      _teardown();
      state = RealtimeSyncStatus.disconnected;
      Future.microtask(
        () => ref.read(authControllerProvider.notifier).refreshProfile(),
      );
      return;
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    final authState = ref.read(authControllerProvider);
    if (authState.status != AuthStatus.authenticated) {
      state = RealtimeSyncStatus.disconnected;
      return;
    }

    _teardown();
    state = RealtimeSyncStatus.disconnected;

    final delaySeconds = switch (_reconnectAttempt) {
      0 => 2,
      1 => 4,
      2 => 8,
      _ => 15,
    };
    _reconnectAttempt = (_reconnectAttempt + 1).clamp(0, 4);

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), _connect);
  }

  void _onMessage(dynamic raw) {
    if (_disposed || raw is! String) return;
    Map<String, dynamic> event;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      event = decoded;
    } catch (_) {
      return;
    }

    final type = event['type'] as String?;
    if (type == null) return;

    if (type == 'connected') {
      _reconnectAttempt = 0;
      _awaitingPong = false;
      _pongTimeoutTimer?.cancel();
      _pongTimeoutTimer = null;
      state = RealtimeSyncStatus.connected;
      // Flush any offline-queued check-ins, SOS alerts, or encrypted zone alerts
      // AND unconditionally reconcile circles, active SOS events, and locations
      // so reconnecting guardians never miss an active emergency (QP-ADV-004).
      Future.microtask(() async {
        if (_disposed) return;
        await ref
            .read(offlineSyncQueueProvider)
            .flushQueue(ignoreBackoff: true);
        if (_disposed) return;
        await ref.read(circlesListControllerProvider.notifier).silentRefresh();
        if (_disposed) return;
        await ref.read(safetyControllerProvider.notifier).refreshAll();
        if (_disposed) return;
        await ref
            .read(encryptedMapControllerProvider.notifier)
            .refreshMemberLocations();
        if (_disposed) return;
        await ref
            .read(encryptedMapControllerProvider.notifier)
            .refreshZonesAndAlerts();
      });
      return;
    }
    if (type == 'pong') {
      _awaitingPong = false;
      _pongTimeoutTimer?.cancel();
      _pongTimeoutTimer = null;
      return;
    }

    final circleId = event['circle_id'] as String?;

    if (type.startsWith('circle.')) {
      // Smooth background sync for Circles list & open Circle detail.
      // Await silentRefresh first so newly approved or rotated keys are unsealed
      // and stored BEFORE map locations/zones try to decrypt with the new key!
      Future.microtask(() async {
        if (_disposed) return;
        await ref.read(circlesListControllerProvider.notifier).silentRefresh();
        if (_disposed) return;
        if (circleId != null && type != 'circle.deleted') {
          await ref
              .read(circleDetailControllerProvider(circleId).notifier)
              .silentRefresh();
          if (_disposed) return;
        }

        if (type == 'circle.join_requested' && circleId != null) {
          final memberId = event['member_id'] as String?;
          final requesterName =
              (event['requester_name'] as String?) ?? 'Someone';
          final circleName = (event['circle_name'] as String?) ?? 'your circle';
          if (memberId != null && memberId.isNotEmpty) {
            ref.read(pendingJoinRequestBannerProvider.notifier).state =
                PendingJoinRequestBanner(
              circleId: circleId,
              circleName: circleName,
              memberId: memberId,
              requesterName: requesterName,
            );
          }
          return;
        }

        if (type == 'circle.member_approved' && circleId != null) {
          final currentBanner = ref.read(pendingJoinRequestBannerProvider);
          if (currentBanner?.circleId == circleId) {
            ref.read(pendingJoinRequestBannerProvider.notifier).state = null;
          }
          await ref
              .read(encryptedMapControllerProvider.notifier)
              .syncAfterCircleChange(
                preferredCircleId: circleId,
                autoStartSharingIfPermitted: true,
              );
          return;
        }

        if (type == 'circle.member_left' && circleId != null) {
          final requiresRotation = event['requires_key_rotation'] == true;
          final circles =
              ref.read(circlesListControllerProvider).valueOrNull ?? const [];
          final isOwner = circles.any((c) => c.id == circleId && c.isOwner);
          if (requiresRotation && isOwner) {
            await ref
                .read(circleDetailControllerProvider(circleId).notifier)
                .autoRotateKeyAfterDeparture();
          } else {
            await ref
                .read(encryptedMapControllerProvider.notifier)
                .syncAfterCircleChange();
          }
          return;
        }

        if (type == 'circle.key_rotated') {
          await ref
              .read(encryptedMapControllerProvider.notifier)
              .syncAfterCircleChange(preferredCircleId: circleId);
          return;
        }

        if (type == 'circle.member_removed' || type == 'circle.deleted') {
          final myUserId = ref.read(authControllerProvider).user?.id;
          final targetUserId = event['user_id'] as String?;
          final iLostAccess =
              type == 'circle.deleted' || targetUserId == myUserId;
          if (iLostAccess && myUserId != null && circleId != null) {
            await ref
                .read(secureStorageProvider)
                .deleteCircleKey(myUserId, circleId);
          }
          if (_disposed) return;
          await ref
              .read(encryptedMapControllerProvider.notifier)
              .syncAfterCircleChange(
                removedCircleId: iLostAccess ? circleId : null,
              );
        }
      });
      return;
    }

    if (type == 'location.updated' && circleId != null) {
      final packet = event['packet'];
      if (packet is Map<String, dynamic>) {
        ref
            .read(encryptedMapControllerProvider.notifier)
            .handleLiveLocationPacket(circleId: circleId, packetJson: packet);
      }
      return;
    }

    if (type == 'location.stopped' && circleId != null) {
      final userId = event['user_id'] as String?;
      if (userId != null) {
        ref
            .read(encryptedMapControllerProvider.notifier)
            .handleLiveLocationStopped(circleId: circleId, userId: userId);
      }
      return;
    }

    if (type == 'location.ping_requested' && circleId != null) {
      unawaited(
        ref
            .read(encryptedMapControllerProvider.notifier)
            .respondToLiveLocationPing(circleId: circleId),
      );
      return;
    }

    if (type == 'zone.updated' && circleId != null) {
      ref.read(encryptedMapControllerProvider.notifier).refreshZonesAndAlerts();
      return;
    }

    if (type == 'alert.encrypted' && circleId != null) {
      final alert = event['alert'];
      if (alert is Map<String, dynamic>) {
        ref
            .read(encryptedMapControllerProvider.notifier)
            .handleIncomingEncryptedAlert(circleId: circleId, alertJson: alert);
      }
      return;
    }

    if (type.startsWith('safety.')) {
      if (type == 'safety.audio_clue_added') {
        ref.read(audioClueRefreshTickProvider.notifier).state++;
        return;
      }
      ref.read(safetyControllerProvider.notifier).refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();
      if (circleId != null) {
        ref
            .read(circleDetailControllerProvider(circleId).notifier)
            .silentRefresh();
      }
      if (type == 'safety.sos_resolved') {
        final resolvedId = event['resolved_sos_id'] as String?;
        if (resolvedId != null && resolvedId.isNotEmpty) {
          unawaited(
            ref
                .read(localNotificationServiceProvider)
                .cancelNotificationByKey('sos:$resolvedId'),
          );
        }
      }
      if (type == 'safety.sos_triggered' || type == 'safety.deadman_triggered') {
        final sosEvent = event['event'];
        final myUserId = ref.read(authControllerProvider).user?.id;
        if (sosEvent is Map<String, dynamic> &&
            sosEvent['user_id'] != myUserId) {
          final eventId = sosEvent['id'] as String?;
          final isDeadman = type == 'safety.deadman_triggered';
          final reason = (event['reason'] as String?) ?? '';
          final isLowBattery = reason == 'deadman_battery_loss';
          if ((type == 'safety.sos_triggered' || (isDeadman && !isLowBattery)) &&
              eventId != null &&
              eventId.isNotEmpty) {
            unawaited(
              ref.read(safetyRepositoryProvider).markSosDelivered(eventId),
            );
          }
          final name = (sosEvent['user_full_name'] as String?) ?? 'Circle Member';
          final title = isDeadman
              ? (isLowBattery
                  ? 'SIGNAL LOST (LOW BATTERY): $name'
                  : 'FORCED POWER-OFF DETECTED: $name')
              : 'EMERGENCY SOS: $name';
          final msg = (sosEvent['message'] as String?) ??
              'Emergency SOS triggered!';
          ref.read(localNotificationServiceProvider).showDecryptedSafetyAlert(
                title: title,
                body: msg,
                isEmergency: !isLowBattery,
                dedupKey:
                    eventId != null && eventId.isNotEmpty ? 'sos:$eventId' : null,
                routePayload: '/safety',
              );
        }
      }
    }
  }
}

final realtimeSyncControllerProvider =
    NotifierProvider<RealtimeSyncController, RealtimeSyncStatus>(
  RealtimeSyncController.new,
);
