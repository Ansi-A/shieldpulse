import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/hardware/device_hardware_service.dart';
import '../../../core/network/api_client.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../maps/presentation/encrypted_map_controller.dart';
import 'safety_controller.dart';

/// Live state of Quietpane's Battery-Aware Dead-Man's Switch.
class DeadmanSwitchState {
  const DeadmanSwitchState({
    this.isArmed = false,
    this.monitoringMode = 'standby',
    this.lastBatteryPercent,
    this.lastHeartbeatAt,
  });

  final bool isArmed;
  final String monitoringMode;
  final int? lastBatteryPercent;
  final DateTime? lastHeartbeatAt;
}

/// Automatically sends 15-second battery-aware heartbeats to the local FastAPI
/// watchdog whenever an Emergency SOS or Monitored Trip is active, and fires an
/// immediate Last-Gasp alert if Android broadcasts `ACTION_SHUTDOWN`.
class DeadmanHeartbeatController extends Notifier<DeadmanSwitchState> {
  Timer? _heartbeatTimer;
  StreamSubscription<DeviceHardwareEvent>? _hwSub;
  bool _wasArmed = false;

  @override
  DeadmanSwitchState build() {
    ref.onDispose(_cleanup);

    final auth = ref.watch(
      authControllerProvider.select((s) => (s.status, s.user?.id)),
    );
    final isSosActive = ref.watch(
      safetyControllerProvider.select((s) => s.isSosActive),
    );
    final hasActiveTrip = ref.watch(
      encryptedMapControllerProvider.select(
        (s) => s.activeTrip != null && !s.activeTrip!.hasArrivedDestination,
      ),
    );

    if (auth.$1 != AuthStatus.authenticated || auth.$2 == null) {
      _cleanup();
      _wasArmed = false;
      return const DeadmanSwitchState();
    }

    final shouldArm = isSosActive || hasActiveTrip;
    final mode = isSosActive
        ? 'sos'
        : hasActiveTrip
            ? 'trip'
            : 'standby';

    _ensureHardwareListener();

    if (shouldArm) {
      _wasArmed = true;
      _startHeartbeatLoop(mode);
      return DeadmanSwitchState(
        isArmed: true,
        monitoringMode: mode,
      );
    } else {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      if (_wasArmed) {
        _wasArmed = false;
        Future.microtask(() => _sendHeartbeat(armed: false, mode: 'standby'));
      }
      return const DeadmanSwitchState(isArmed: false, monitoringMode: 'standby');
    }
  }

  void _ensureHardwareListener() {
    if (_hwSub != null) return;
    _hwSub = ref.read(deviceHardwareServiceProvider).hardwareEvents().listen(
      (event) {
        if (event.type == 'shutdown' && state.isArmed) {
          unawaited(
            _sendShutdownGasp(
              batteryPercent: event.batteryPercent,
              isCharging: event.isCharging,
              mode: state.monitoringMode,
            ),
          );
        }
      },
    );
  }

  void _startHeartbeatLoop(String mode) {
    _heartbeatTimer?.cancel();
    Future.microtask(() => _sendHeartbeat(armed: true, mode: mode));
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _sendHeartbeat(armed: true, mode: mode),
    );
  }

  Future<void> _sendHeartbeat({
    required bool armed,
    required String mode,
  }) async {
    try {
      final batt = await ref.read(deviceHardwareServiceProvider).getBatteryInfo();
      await ref.read(apiClientProvider).postJson(
        '${AppConfig.apiV1Path}/safety/heartbeat',
        body: {
          'battery_percent': batt.percent,
          'is_charging': batt.isCharging,
          'monitoring_mode': mode,
          'watchdog_armed': armed,
          'timeout_seconds': 75,
        },
      );
      state = DeadmanSwitchState(
        isArmed: armed,
        monitoringMode: mode,
        lastBatteryPercent: batt.percent,
        lastHeartbeatAt: DateTime.now().toUtc(),
      );
    } catch (_) {
      // Transient offline hiccups are expected; server watchdog handles prolonged silence.
    }
  }

  Future<void> _sendShutdownGasp({
    required int? batteryPercent,
    required bool isCharging,
    required String mode,
  }) async {
    try {
      await ref.read(apiClientProvider).postJson(
        '${AppConfig.apiV1Path}/safety/shutdown-gasp',
        body: {
          'battery_percent': batteryPercent,
          'is_charging': isCharging,
          'monitoring_mode': mode,
        },
      );
    } catch (_) {
      // If network is already down during power-off, server Dead-Man's Switch
      // watchdog automatically catches the silence within 35 seconds.
    }
  }

  void _cleanup() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _hwSub?.cancel();
    _hwSub = null;
  }
}

final deadmanHeartbeatProvider =
    NotifierProvider<DeadmanHeartbeatController, DeadmanSwitchState>(
  DeadmanHeartbeatController.new,
);
