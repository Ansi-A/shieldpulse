import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/hardware/device_hardware_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/widgets/sp_components.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../circles/presentation/circles_controller.dart';
import '../../maps/presentation/encrypted_map_controller.dart';
import 'safety_controller.dart';

/// Visual disguise shown over Quietpane when Covert Hardware SOS is active.
enum StealthDisguiseStyle {
  fakeOffScreen,
  calculator,
}

class StealthModeState {
  const StealthModeState({
    this.isActive = false,
    this.isPreviewOnly = false,
    this.preferredStyle = StealthDisguiseStyle.fakeOffScreen,
    this.followUpSosCount = 0,
    this.triggeredAt,
  });

  static const int maxExtraSosPerEmergency = 4; // 1 main + 4 follow-ups = 5 max

  final bool isActive;
  final bool isPreviewOnly;
  final StealthDisguiseStyle preferredStyle;

  /// Number of additional SOS updates sent after the initial active SOS (max 5).
  final int followUpSosCount;
  final DateTime? triggeredAt;

  bool get isExtraSosCapped => followUpSosCount >= maxExtraSosPerEmergency;

  StealthModeState copyWith({
    bool? isActive,
    bool? isPreviewOnly,
    StealthDisguiseStyle? preferredStyle,
    int? followUpSosCount,
    DateTime? triggeredAt,
    bool clearTriggeredAt = false,
  }) {
    return StealthModeState(
      isActive: isActive ?? this.isActive,
      isPreviewOnly: isPreviewOnly ?? this.isPreviewOnly,
      preferredStyle: preferredStyle ?? this.preferredStyle,
      followUpSosCount: followUpSosCount ?? this.followUpSosCount,
      triggeredAt: clearTriggeredAt ? null : (triggeredAt ?? this.triggeredAt),
    );
  }
}

/// Manages Quietpane's Zero-PIN Covert Hardware SOS & Stealth Disguise overlay.
///
/// Triggered via native Android hardware combo (`Vol Down ×3 + Vol Up ×1`
/// within 2.1s) in foreground, background, or screen-off (when Accessibility
/// service is enabled). Anti-spam capped at 5 follow-up SOS alerts per active
/// emergency session.
class StealthModeController extends Notifier<StealthModeState> {
  StreamSubscription<DeviceHardwareEvent>? _hwSub;

  @override
  StealthModeState build() {
    ref.onDispose(_cancelListener);
    final auth = ref.watch(
      authControllerProvider.select((s) => (s.status, s.user?.id, s.user?.fullName)),
    );
    final apiBaseUrl = ref.watch(apiBaseUrlProvider);
    final smsPrefs = ref.watch(
      appPreferencesProvider.select(
        (p) => (
          p.offlineSmsFallbackEnabled,
          p.offlineSmsNumbers,
          p.offlineSmsSimSlot,
          p.sosAudioEnabled,
          p.offlineSmsPingEnabled,
        ),
      ),
    );
    final circleKeySignature = ref.watch(
      circlesListControllerProvider.select((async) {
        final list = async.valueOrNull ?? const [];
        return list
            .where((c) => c.isActive)
            .map((c) => '${c.id}:${c.keyVersion}')
            .join('|');
      }),
    );
    // Reset follow-up anti-spam counter cleanly whenever active SOS is resolved.
    ref.listen<bool>(
      safetyControllerProvider.select((s) => s.isSosActive),
      (prev, next) {
        if (prev == true && next == false) {
          if (state.followUpSosCount > 0) {
            state = state.copyWith(followUpSosCount: 0);
          }
          unawaited(
            _syncNativeCovertSession(
              ref.read(apiBaseUrlProvider),
              resetCount: true,
            ),
          );
        }
      },
    );
    if (auth.$1 != AuthStatus.authenticated || auth.$2 == null) {
      _cancelListener();
      unawaited(
        ref.read(deviceHardwareServiceProvider).syncCovertSession(
              accessToken: null,
              apiBaseUrl: null,
              resetCount: true,
            ),
      );
      unawaited(
        ref.read(deviceHardwareServiceProvider).syncOfflineSmsConfig(
              enabled: false,
              phoneNumbers: const [],
              simSlot: 1,
            ),
      );
      unawaited(
        ref.read(deviceHardwareServiceProvider).syncAudioCircleKeys('[]'),
      );
      return const StealthModeState();
    }
    _ensureListener();
    unawaited(
      _syncNativeCovertSession(
        apiBaseUrl,
        resetCount: false,
        sosAudioEnabled: smsPrefs.$4,
      ),
    );
    unawaited(
      ref.read(deviceHardwareServiceProvider).syncOfflineSmsConfig(
            enabled: smsPrefs.$1,
            phoneNumbers: smsPrefs.$2,
            simSlot: smsPrefs.$3,
            userFullName: auth.$3,
          ),
    );
    unawaited(
      ref
          .read(deviceHardwareServiceProvider)
          .syncOfflineSmsPingConfig(enabled: smsPrefs.$5),
    );
    unawaited(_syncNativeAudioCircleKeys(auth.$2!, circleKeySignature));
    return const StealthModeState();
  }

  Future<void> _syncNativeAudioCircleKeys(
    String userId,
    String signature,
  ) async {
    try {
      if (signature.isEmpty) {
        await ref.read(deviceHardwareServiceProvider).syncAudioCircleKeys('[]');
        return;
      }
      final storage = ref.read(secureStorageProvider);
      final entries = <Map<String, dynamic>>[];
      for (final part in signature.split('|')) {
        final idx = part.lastIndexOf(':');
        if (idx <= 0) continue;
        final circleId = part.substring(0, idx);
        final keyVersion = int.tryParse(part.substring(idx + 1)) ?? 1;
        final keyB64 = await storage.readCircleKey(
          userId,
          circleId,
          keyVersion: keyVersion,
        );
        if (keyB64 != null && keyB64.isNotEmpty) {
          entries.add({
            'circle_id': circleId,
            'key_version': keyVersion,
            'key_b64': keyB64,
          });
        }
      }
      await ref
          .read(deviceHardwareServiceProvider)
          .syncAudioCircleKeys(jsonEncode(entries));
    } catch (_) {
      // Ignore outside Android runtime / headless tests.
    }
  }

  Future<void> _syncNativeCovertSession(
    String apiBaseUrl, {
    required bool resetCount,
    bool? sosAudioEnabled,
  }) async {
    try {
      final token = await ref.read(secureStorageProvider).readAccessToken();
      final audioEnabled =
          sosAudioEnabled ?? ref.read(appPreferencesProvider).sosAudioEnabled;
      await ref.read(deviceHardwareServiceProvider).syncCovertSession(
            accessToken: token,
            apiBaseUrl: apiBaseUrl,
            resetCount: resetCount,
            sosAudioEnabled: audioEnabled,
          );
    } catch (_) {
      // Ignore outside Android runtime / headless tests.
    }
  }

  void _ensureListener() {
    if (_hwSub != null) return;
    _hwSub = ref.read(deviceHardwareServiceProvider).hardwareEvents().listen(
      (event) {
        if (event.type == 'covert_sos_combo') {
          unawaited(
            activateCovertSos(alreadySentInNative: event.alreadySentInNative),
          );
        }
      },
    );
  }

  void setPreferredStyle(StealthDisguiseStyle style) {
    state = state.copyWith(preferredStyle: style);
  }

  /// Preview the selected stealth overlay safely without sending a real SOS.
  Future<void> openPreview() async {
    SpHaptics.selection();
    await _applySystemStealthUi(state.preferredStyle, excludeRecents: false);
    state = state.copyWith(
      isActive: true,
      isPreviewOnly: true,
      triggeredAt: DateTime.now().toUtc(),
    );
  }

  /// Activates real Covert SOS: silent 1-buzz haptic, hides app from recents,
  /// ALWAYS covers screen with Fake-Off or Calculator, and sends initial SOS
  /// (or up to 5 capped follow-up alerts if an SOS is already active).
  Future<void> activateCovertSos({bool alreadySentInNative = false}) async {
    SpHaptics.heavy();
    await _applySystemStealthUi(state.preferredStyle, excludeRecents: true);

    final safetyState = ref.read(safetyControllerProvider);
    final alreadyActive = safetyState.isSosActive;

    int nextFollowUps = state.followUpSosCount;
    bool shouldDispatchSos = false;
    String sosNote = '';

    final now = DateTime.now().toUtc();
    final insideCooldown = !alreadySentInNative &&
        state.triggeredAt != null &&
        now.difference(state.triggeredAt!) < const Duration(seconds: 16);

    if (!alreadySentInNative && !insideCooldown) {
      if (!alreadyActive) {
        nextFollowUps = 0;
        shouldDispatchSos = true;
        sosNote =
            'COVERT HARDWARE SOS — Victim triggered discreet pocket alarm. Do NOT call directly; live tracking & Dead-Man\'s Switch active.';
      } else if (state.followUpSosCount <
          StealthModeState.maxExtraSosPerEmergency) {
        nextFollowUps = state.followUpSosCount + 1;
        shouldDispatchSos = true;
        sosNote =
            'COVERT HARDWARE SOS (Follow-up #$nextFollowUps/${StealthModeState.maxExtraSosPerEmergency}) — Victim re-triggered alarm; still in danger.';
      }
    }

    state = state.copyWith(
      isActive: true,
      isPreviewOnly: false,
      followUpSosCount: nextFollowUps,
      triggeredAt: insideCooldown ? state.triggeredAt : now,
    );

    if (alreadySentInNative) {
      unawaited(() async {
        final safetyNotifier = ref.read(safetyControllerProvider.notifier);
        await safetyNotifier.refreshAll();
        final activeEvent = ref.read(safetyControllerProvider).myActiveSosEvent;
        if (activeEvent != null && !activeEvent.id.startsWith('offline-')) {
          await safetyNotifier.captureAudioClueForEvent(activeEvent.id);
        }
      }());
    } else if (shouldDispatchSos) {
      unawaited(
        ref.read(safetyControllerProvider.notifier).confirmSosNow(
              noteOverride: sosNote,
            ),
      );
    }
    final mapState = ref.read(encryptedMapControllerProvider);
    if (!mapState.isSharingLive) {
      unawaited(
        ref.read(encryptedMapControllerProvider.notifier).startLiveSharing(),
      );
    }
  }

  Future<void> exitStealthUi() async {
    SpHaptics.confirm();
    state = state.copyWith(
      isActive: false,
      isPreviewOnly: false,
      clearTriggeredAt: true,
    );
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
          .catchError((_) {}),
    );
    unawaited(
      ref.read(deviceHardwareServiceProvider).setExcludeFromRecents(false),
    );
  }

  Future<void> _applySystemStealthUi(
    StealthDisguiseStyle style, {
    required bool excludeRecents,
  }) async {
    if (excludeRecents) {
      unawaited(
        ref.read(deviceHardwareServiceProvider).setExcludeFromRecents(true),
      );
    }
    if (style == StealthDisguiseStyle.fakeOffScreen) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
            .catchError((_) {}),
      );
    }
  }

  void _cancelListener() {
    _hwSub?.cancel();
    _hwSub = null;
  }
}

final stealthModeProvider =
    NotifierProvider<StealthModeController, StealthModeState>(
  StealthModeController.new,
);
