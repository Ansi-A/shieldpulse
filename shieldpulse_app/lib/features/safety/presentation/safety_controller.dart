import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/aes_gcm_crypto.dart';
import '../../../core/hardware/device_hardware_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/offline_sync_queue.dart';
import '../../../core/network/realtime_sync_service.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../circles/presentation/circles_controller.dart';
import '../../maps/presentation/encrypted_map_controller.dart';
import '../data/safety_repository.dart';
import '../domain/safety_decision_engine.dart';
import '../domain/safety_event_models.dart';

class SafetyState {
  const SafetyState({
    this.isSosActive = false,
    this.mySosDeliveryState,
    this.myActiveSosEvent,
    this.activeSosById = const {},
    this.resolvingSosIds = const {},
    this.sosResolveQueuedOffline = false,
    this.sosFailedRetryCount = 0,
    this.sosCountdownSeconds,
    this.lastCheckInAt,
    this.checkInDueAt,
    this.isCheckInOverdue = false,
    this.remainingCheckInSeconds,
    this.circleEvents = const [],
    this.localAuditLog = const [],
    this.isBusy = false,
    this.errorMessage,
    this.isRecordingAudioClue = false,
    this.audioClueStatusMessage,
  });

  final bool isSosActive;

  /// Explicit delivery lifecycle for the user's current active SOS (SP-002).
  final SosDeliveryState? mySosDeliveryState;
  final SafetyEventRecord? myActiveSosEvent;

  /// Independent map of ALL active unresolved SOS alerts keyed by unique `sos_id`.
  /// Resolving/cancelling one entry MUST NEVER clear or overwrite another entry.
  final Map<String, SafetyEventRecord> activeSosById;

  /// Set of `sos_id`s currently being resolved so only that card shows loading.
  final Set<String> resolvingSosIds;

  /// True when the user tapped Resolve while offline and sync is still pending.
  final bool sosResolveQueuedOffline;

  /// Non-zero when a queued SOS has hit repeated server delivery failures.
  final int sosFailedRetryCount;

  /// Non-null (3..1) while SOS countdown cancellation window is active.
  final int? sosCountdownSeconds;
  final DateTime? lastCheckInAt;
  final DateTime? checkInDueAt;
  final bool isCheckInOverdue;
  final int? remainingCheckInSeconds;
  final List<SafetyEventRecord> circleEvents;
  final List<LocalSafetyAuditEntry> localAuditLog;
  final bool isBusy;
  final String? errorMessage;

  /// Live state of the 15-second AES-256-GCM black-box audio clue recorder.
  final bool isRecordingAudioClue;
  final String? audioClueStatusMessage;

  bool get isSosCountingDown => sosCountdownSeconds != null;
  bool get isSosQueuedLocally =>
      isSosActive && mySosDeliveryState == SosDeliveryState.queuedLocally;

  /// Active unresolved SOS alerts raised by any member in our circles,
  /// deduplicated by unique `sos_id` and sorted newest-first.
  List<SafetyEventRecord> get activeSosAlerts {
    final merged = <String, SafetyEventRecord>{};
    for (final e in circleEvents) {
      if (e.isActiveSos) merged[e.id] = e;
    }
    merged.addAll(activeSosById);
    final list = merged.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  SafetyState copyWith({
    bool? isSosActive,
    SosDeliveryState? mySosDeliveryState,
    bool clearMySosDeliveryState = false,
    SafetyEventRecord? myActiveSosEvent,
    bool clearMyActiveSosEvent = false,
    Map<String, SafetyEventRecord>? activeSosById,
    Set<String>? resolvingSosIds,
    bool? sosResolveQueuedOffline,
    int? sosFailedRetryCount,
    int? sosCountdownSeconds,
    bool clearSosCountdown = false,
    DateTime? lastCheckInAt,
    DateTime? checkInDueAt,
    bool clearCheckInDueAt = false,
    bool? isCheckInOverdue,
    int? remainingCheckInSeconds,
    bool clearRemainingCheckIn = false,
    List<SafetyEventRecord>? circleEvents,
    List<LocalSafetyAuditEntry>? localAuditLog,
    bool? isBusy,
    String? errorMessage,
    bool clearError = false,
    bool? isRecordingAudioClue,
    String? audioClueStatusMessage,
    bool clearAudioClueStatus = false,
  }) {
    return SafetyState(
      isSosActive: isSosActive ?? this.isSosActive,
      mySosDeliveryState: clearMySosDeliveryState
          ? null
          : (mySosDeliveryState ?? this.mySosDeliveryState),
      myActiveSosEvent: clearMyActiveSosEvent
          ? null
          : (myActiveSosEvent ?? this.myActiveSosEvent),
      activeSosById: activeSosById ?? this.activeSosById,
      resolvingSosIds: resolvingSosIds ?? this.resolvingSosIds,
      sosResolveQueuedOffline:
          sosResolveQueuedOffline ?? this.sosResolveQueuedOffline,
      sosFailedRetryCount: sosFailedRetryCount ?? this.sosFailedRetryCount,
      sosCountdownSeconds: clearSosCountdown
          ? null
          : (sosCountdownSeconds ?? this.sosCountdownSeconds),
      lastCheckInAt: lastCheckInAt ?? this.lastCheckInAt,
      checkInDueAt:
          clearCheckInDueAt ? null : (checkInDueAt ?? this.checkInDueAt),
      isCheckInOverdue: isCheckInOverdue ?? this.isCheckInOverdue,
      remainingCheckInSeconds: clearRemainingCheckIn
          ? null
          : (remainingCheckInSeconds ?? this.remainingCheckInSeconds),
      circleEvents: circleEvents ?? this.circleEvents,
      localAuditLog: localAuditLog ?? this.localAuditLog,
      isBusy: isBusy ?? this.isBusy,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isRecordingAudioClue:
          isRecordingAudioClue ?? this.isRecordingAudioClue,
      audioClueStatusMessage: clearAudioClueStatus
          ? null
          : (audioClueStatusMessage ?? this.audioClueStatusMessage),
    );
  }
}

/// Manages Phase 4 timed check-ins, deterministic overdue escalation,
/// one-tap SOS with 5-second cancellation countdown, and Drift audit logs.
class SafetyController extends Notifier<SafetyState> {
  Timer? _sosCountdownTimer;
  Timer? _checkInTickTimer;
  static const int sosCooldownSeconds = 16;
  static const int maxActiveSosPerUser = 5;

  bool _overdueEscalatedForCurrentTimer = false;
  String? _pendingSosNote;
  DateTime? _lastSosDispatchedAt;
  final Set<String> _capturedAudioEventIds = <String>{};
  Uint8List? _pendingOfflineAudioBytes;
  String? _pendingOfflineAudioUserId;

  @override
  SafetyState build() {
    ref.onDispose(_cancelAllTimers);
    // QP-ADV-035: Reset per-user mutable fields on auth/account switch so
    // User A's 16s SOS cooldown or pending note never leaks into User B.
    _overdueEscalatedForCurrentTimer = false;
    _pendingSosNote = null;
    _lastSosDispatchedAt = null;
    _capturedAudioEventIds.clear();
    final authState = ref.watch(authControllerProvider);
    if (authState.status == AuthStatus.authenticated) {
      Future.microtask(refreshAll);
    } else {
      _cancelAllTimers();
    }
    return const SafetyState();
  }

  void _cancelAllTimers() {
    _sosCountdownTimer?.cancel();
    _sosCountdownTimer = null;
    _checkInTickTimer?.cancel();
    _checkInTickTimer = null;
  }

  Future<void> refreshAll() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    final repo = ref.read(safetyRepositoryProvider);

    final pendingOffline = await repo.getPendingOfflineSosState();

    // SP-009: Restore persisted timed check-in deadline across app restarts.
    if (state.checkInDueAt == null) {
      final persistedDue = await ref
          .read(secureStorageProvider)
          .readActiveCheckInDueAt(user.id);
      if (persistedDue != null) {
        final remainingSecs =
            persistedDue.difference(DateTime.now().toUtc()).inSeconds;
        if (remainingSecs > 0) {
          state = state.copyWith(
            checkInDueAt: persistedDue,
            remainingCheckInSeconds: remainingSecs.clamp(0, 86400),
            isCheckInOverdue: false,
          );
          _startCheckInTicker();
        } else {
          state = state.copyWith(
            checkInDueAt: persistedDue,
            remainingCheckInSeconds: 0,
            isCheckInOverdue: true,
          );
          if (!_overdueEscalatedForCurrentTimer) {
            _overdueEscalatedForCurrentTimer = true;
            unawaited(_escalateMissedCheckIn());
          }
        }
      }
    }

    try {
      final results = await Future.wait([
        repo.fetchCircleSafetyEvents(),
        repo.loadLocalAuditLog(),
      ]);
      final events = results[0] as List<SafetyEventRecord>;
      final localLogs = results[1] as List<LocalSafetyAuditEntry>;

      final nextActiveMap = <String, SafetyEventRecord>{};
      for (final e in events) {
        if (e.isActiveSos) {
          nextActiveMap[e.id] = e;
        }
      }
      // Preserve locally-queued offline SOS placeholders ONLY while the offline
      // queue still has an unsynced SOS — drop them cleanly once flushed so no
      // ghost duplicate card lingers alongside the real server UUID.
      if (pendingOffline.hasPendingSos) {
        for (final entry in state.activeSosById.entries) {
          if (entry.key.startsWith('offline-')) {
            nextActiveMap.putIfAbsent(entry.key, () => entry.value);
          }
        }
      }

      final myActiveList = nextActiveMap.values
          .where((e) => e.userId == user.id || e.userId == 'local')
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final myActiveSosEvent = myActiveList.firstOrNull;
      final myLatestSafeCheckIn = events
          .where(
            (e) =>
                e.userId == user.id &&
                (e.eventType == 'check_in_ok' ||
                    e.eventType == 'check_in_started' ||
                    e.eventType == 'sos_resolved'),
          )
          .firstOrNull;

      final bool effectiveSosActive =
          pendingOffline.hasPendingSos || myActiveList.isNotEmpty;
      final SosDeliveryState? effectiveDeliveryState = myActiveSosEvent != null
          ? myActiveSosEvent.deliveryState
          : (pendingOffline.hasPendingSos
              ? SosDeliveryState.queuedLocally
              : null);

      state = state.copyWith(
        isSosActive: effectiveSosActive,
        mySosDeliveryState: effectiveDeliveryState,
        clearMySosDeliveryState: effectiveDeliveryState == null,
        myActiveSosEvent: myActiveSosEvent,
        clearMyActiveSosEvent: myActiveSosEvent == null,
        activeSosById: nextActiveMap,
        sosResolveQueuedOffline: pendingOffline.hasPendingResolve,
        sosFailedRetryCount: pendingOffline.failedSosRetryCount,
        lastCheckInAt: myLatestSafeCheckIn?.createdAt ?? state.lastCheckInAt,
        circleEvents: events,
        localAuditLog: localLogs,
        clearError: true,
      );

      // Confirm genuine device receipt AND fire local alarm notification for
      // any active peer SOS not yet marked delivered (QP-ADV-004: ensures
      // guardians who were offline when the SOS fired are alerted on reconnect).
      final notifier = ref.read(localNotificationServiceProvider);
      for (final peerSos in events) {
        if (peerSos.isActiveSos &&
            peerSos.userId != user.id &&
            !peerSos.isDeliveredTo(user.id)) {
          unawaited(repo.markSosDelivered(peerSos.id));
          unawaited(
            notifier.showDecryptedSafetyAlert(
              title: 'EMERGENCY SOS • ${peerSos.userFullName}',
              body: peerSos.message ??
                  '${peerSos.userFullName} triggered an Emergency SOS.',
              dedupKey: 'sos:${peerSos.id}',
              routePayload: '/safety',
              isEmergency: true,
            ),
          );
        }
      }

      // If an offline SOS recorded a 15s evidence audio clip while disconnected,
      // encrypt & upload it automatically the moment the SOS gets a server ID.
      if (_pendingOfflineAudioBytes != null) {
        if (_pendingOfflineAudioUserId != user.id) {
          _pendingOfflineAudioBytes = null;
          _pendingOfflineAudioUserId = null;
        } else {
          final myServerSos = events
              .where(
                (e) =>
                    e.isActiveSos &&
                    e.userId == user.id &&
                    !e.id.startsWith('offline-'),
              )
              .firstOrNull;
          if (myServerSos != null) {
            final pendingBytes = _pendingOfflineAudioBytes!;
            _pendingOfflineAudioBytes = null;
            _pendingOfflineAudioUserId = null;
            unawaited(
              _encryptAndUploadOrQueueAudio(
                userId: user.id,
                safetyEventId: myServerSos.id,
                audioBytes: pendingBytes,
              ),
            );
          }
        }
      }
    } on ApiException catch (e) {
      final localLogs = await repo.loadLocalAuditLog();
      state = state.copyWith(
        // QP-ADV-007: Never falsely clear isSosActive while offline just
        // because a resolve is queued locally awaiting server confirmation.
        isSosActive: pendingOffline.hasPendingSos ? true : state.isSosActive,
        mySosDeliveryState: pendingOffline.hasPendingSos
            ? SosDeliveryState.queuedLocally
            : state.mySosDeliveryState,
        sosResolveQueuedOffline: pendingOffline.hasPendingResolve,
        sosFailedRetryCount: pendingOffline.failedSosRetryCount,
        localAuditLog: localLogs,
        errorMessage: e.message,
      );
    } catch (_) {
      final localLogs = await repo.loadLocalAuditLog();
      state = state.copyWith(
        // QP-ADV-007: Never falsely clear isSosActive while offline just
        // because a resolve is queued locally awaiting server confirmation.
        isSosActive: pendingOffline.hasPendingSos ? true : state.isSosActive,
        mySosDeliveryState: pendingOffline.hasPendingSos
            ? SosDeliveryState.queuedLocally
            : state.mySosDeliveryState,
        sosResolveQueuedOffline: pendingOffline.hasPendingResolve,
        sosFailedRetryCount: pendingOffline.failedSosRetryCount,
        localAuditLog: localLogs,
      );
    }
  }

  /// Records an immediate "I'm Safe" check-in and clears any active timer/overdue state.
  Future<bool> checkInSafe({String? note}) async {
    state = state.copyWith(isBusy: true, clearError: true);
    _checkInTickTimer?.cancel();
    _checkInTickTimer = null;
    _overdueEscalatedForCurrentTimer = false;

    try {
      final record = await ref.read(safetyRepositoryProvider).recordCheckIn(
            note: note,
          );
      final user = ref.read(authControllerProvider).user;
      if (user != null) {
        await ref.read(secureStorageProvider).deleteActiveCheckInDueAt(user.id);
      }
      state = state.copyWith(
        isBusy: false,
        lastCheckInAt: record.createdAt,
        clearCheckInDueAt: true,
        clearRemainingCheckIn: true,
        isCheckInOverdue: false,
        clearError: true,
        isRecordingAudioClue: false,
        clearAudioClueStatus: true,
      );
      _capturedAudioEventIds.clear();
      await refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }

  /// Starts a timed check-in countdown (e.g. 1, 15, 30, or 60 minutes).
  Future<bool> startTimedCheckIn({
    required int minutes,
    String? note,
  }) async {
    state = state.copyWith(isBusy: true, clearError: true);
    _checkInTickTimer?.cancel();
    _overdueEscalatedForCurrentTimer = false;

    try {
      final record = await ref.read(safetyRepositoryProvider).recordCheckIn(
            nextCheckInMinutes: minutes,
            note: note,
          );
      final dueAt = record.checkInDueAt ??
          DateTime.now().toUtc().add(Duration(minutes: minutes));
      final user = ref.read(authControllerProvider).user;
      if (user != null) {
        await ref
            .read(secureStorageProvider)
            .writeActiveCheckInDueAt(user.id, dueAt);
      }

      state = state.copyWith(
        isBusy: false,
        lastCheckInAt: record.createdAt,
        checkInDueAt: dueAt,
        isCheckInOverdue: false,
        remainingCheckInSeconds:
            dueAt.difference(DateTime.now().toUtc()).inSeconds.clamp(0, 86400),
        clearError: true,
      );

      _startCheckInTicker();
      await refreshAll();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }

  void cancelTimedCheckIn() {
    _checkInTickTimer?.cancel();
    _checkInTickTimer = null;
    _overdueEscalatedForCurrentTimer = false;
    final user = ref.read(authControllerProvider).user;
    if (user != null) {
      unawaited(
        ref.read(secureStorageProvider).deleteActiveCheckInDueAt(user.id),
      );
    }
    state = state.copyWith(
      clearCheckInDueAt: true,
      clearRemainingCheckIn: true,
      isCheckInOverdue: false,
    );
    ref.read(safetyRepositoryProvider).logLocalEvent(
          eventType: 'check_in_cancelled',
          statusCode: state.isSosActive ? 'emergency' : 'safe',
          detail: 'Timed safety check-in cancelled by user.',
        );
    // QP-ADV-012: Call dedicated /check-in/cancel so cancelling a timer during
    // an active SOS never broadcasts a fake green "Checked In Safe" event.
    unawaited(
      ref
          .read(apiClientProvider)
          .postJson('/api/v1/safety/check-in/cancel', body: const {})
          .then((_) => refreshAll())
          .catchError((_) => refreshAll()),
    );
  }

  void _startCheckInTicker() {
    _checkInTickTimer?.cancel();
    _checkInTickTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final due = state.checkInDueAt;
      if (due == null) {
        _checkInTickTimer?.cancel();
        return;
      }
      final diff = due.difference(DateTime.now().toUtc()).inSeconds;
      if (diff > 0) {
        state = state.copyWith(remainingCheckInSeconds: diff);
      } else {
        state = state.copyWith(
          remainingCheckInSeconds: 0,
          isCheckInOverdue: true,
        );
        if (!_overdueEscalatedForCurrentTimer) {
          _overdueEscalatedForCurrentTimer = true;
          _checkInTickTimer?.cancel();
          await _escalateMissedCheckIn();
        }
      }
    });
  }

  Future<void> _escalateMissedCheckIn() async {
    try {
      await ref.read(safetyRepositoryProvider).reportCheckInOverdue();
      await refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();
    } catch (_) {
      await ref.read(safetyRepositoryProvider).logLocalEvent(
            eventType: 'check_in_overdue',
            statusCode: 'attention',
            detail: 'Timed safety check-in missed (pending network sync).',
          );
      await refreshAll();
    }
  }

  /// Starts the 3-second cancellable countdown before broadcasting a new
  /// independent SOS alert (allowed even when another SOS is already active).
  void beginSosCountdown({String? note, int countdownSeconds = 3}) {
    if (state.isSosCountingDown) return;
    _pendingSosNote = note;
    state = state.copyWith(
      sosCountdownSeconds: countdownSeconds,
      clearError: true,
    );

    _sosCountdownTimer?.cancel();
    _sosCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final current = state.sosCountdownSeconds;
      if (current == null) {
        _sosCountdownTimer?.cancel();
        return;
      }
      if (current <= 1) {
        _sosCountdownTimer?.cancel();
        _sosCountdownTimer = null;
        await confirmSosNow();
      } else {
        state = state.copyWith(sosCountdownSeconds: current - 1);
      }
    });
  }

  /// Cancels an in-progress SOS countdown before anything is transmitted.
  Future<void> cancelSosCountdown() async {
    _sosCountdownTimer?.cancel();
    _sosCountdownTimer = null;
    _pendingSosNote = null;
    state = state.copyWith(clearSosCountdown: true);
    await ref.read(safetyRepositoryProvider).logLocalEvent(
          eventType: 'sos_cancelled',
          statusCode: 'safe',
          detail: 'SOS countdown cancelled before broadcast.',
        );
    await refreshAll();
  }

  /// Immediately broadcasts SOS (called automatically when countdown hits 0,
  /// on "Send Now", or via Zero-PIN Covert Hardware SOS).
  Future<bool> confirmSosNow({
    String? noteOverride,
    bool bypassCooldown = false,
  }) async {
    _sosCountdownTimer?.cancel();
    _sosCountdownTimer = null;

    final user = ref.read(authControllerProvider).user;
    final myActiveCount = state.activeSosById.values
        .where(
          (e) =>
              e.isActiveSos &&
              (user == null || e.userId == user.id || e.userId == 'local'),
        )
        .length;
    if (myActiveCount >= maxActiveSosPerUser) {
      state = state.copyWith(
        clearSosCountdown: true,
        isBusy: false,
        errorMessage:
            'Maximum $maxActiveSosPerUser active SOS alerts reached. Resolve an active SOS before sending another.',
      );
      return false;
    }

    if (!bypassCooldown) {
      final now = DateTime.now().toUtc();
      final elapsedSecs = _lastSosDispatchedAt == null
          ? sosCooldownSeconds
          : now.difference(_lastSosDispatchedAt!).inSeconds;
      if (state.isRecordingAudioClue || elapsedSecs < sosCooldownSeconds) {
        final remaining = (sosCooldownSeconds - elapsedSecs).clamp(1, sosCooldownSeconds);
        state = state.copyWith(
          clearSosCountdown: true,
          isBusy: false,
          errorMessage:
              'Please wait ${remaining}s while the current SOS & audio complete before sending another.',
        );
        return false;
      }
    }

    state = state.copyWith(
      clearSosCountdown: true,
      isBusy: true,
      clearError: true,
    );

    try {
      final record = await ref.read(safetyRepositoryProvider).triggerSos(
            note: noteOverride ?? _pendingSosNote,
            includeEmergencyNote: true,
          );
      _pendingSosNote = null;
      _lastSosDispatchedAt = DateTime.now().toUtc();
      final queuedOffline =
          record.deliveryState == SosDeliveryState.queuedLocally;
      final updatedMap = Map<String, SafetyEventRecord>.from(state.activeSosById)
        ..[record.id] = record;
      state = state.copyWith(
        isSosActive: true,
        mySosDeliveryState: record.deliveryState,
        myActiveSosEvent: queuedOffline ? state.myActiveSosEvent : record,
        activeSosById: updatedMap,
        sosResolveQueuedOffline: false,
        isBusy: false,
        clearError: true,
      );
      await refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();

      // Step 3A: Start 15-second Zero-Knowledge Black-Box Audio Clue capture
      // on ALL SOS triggers (online OR offline) strictly when user opted in
      // (`sosAudioEnabled == true`). Never delays SOS delivery.
      unawaited(
        captureAudioClueForEvent(
          record.id,
          isQueuedOfflineSos: queuedOffline || record.id.startsWith('offline-'),
        ),
      );

      // Step 3B: If internet is cut (queued offline) and user opted into
      // SIM-based Offline GSM SMS fallback, dispatch cellular SMS directly.
      if (queuedOffline) {
        unawaited(
          _dispatchOfflineGsmSmsFallback(noteOverride ?? record.message),
        );
      }

      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }

  /// Captures a single 15-second AES-256-GCM black-box audio clue for [safetyEventId].
  /// Strictly gated by user opt-in (`sosAudioEnabled`) and microphone permission.
  /// Works for ALL SOS triggers — online or offline:
  /// - Online: encrypts & uploads immediately (queuing in OfflineSyncQueue if
  ///   internet drops mid-recording).
  /// - Offline SOS: records immediately, holds the clip in memory/queue, and
  ///   uploads encrypted automatically as soon as the SOS syncs to the server.
  Future<void> captureAudioClueForEvent(
    String safetyEventId, {
    bool isQueuedOfflineSos = false,
  }) async {
    if (!ref.read(appPreferencesProvider).sosAudioEnabled) {
      return;
    }
    if (_capturedAudioEventIds.contains(safetyEventId)) return;
    _capturedAudioEventIds.add(safetyEventId);
    try {
      final user = ref.read(authControllerProvider).user;
      if (user == null) {
        _capturedAudioEventIds.remove(safetyEventId);
        return;
      }
      final hw = ref.read(deviceHardwareServiceProvider);
      final perms = await hw.checkRuntimePermissions();
      if (!perms.microphone) {
        _capturedAudioEventIds.remove(safetyEventId);
        state = state.copyWith(
          isRecordingAudioClue: false,
          audioClueStatusMessage:
              'Microphone permission is off — enable it in Permissions to capture 15s encrypted SOS audio.',
        );
        return;
      }

      final circles = ref.read(circlesListControllerProvider).valueOrNull ??
          const [];
      final activeCircles = circles.where((c) => c.myStatus == 'active').toList();
      if (activeCircles.isEmpty) {
        _capturedAudioEventIds.remove(safetyEventId);
        state = state.copyWith(
          isRecordingAudioClue: false,
          audioClueStatusMessage:
              'No active circle with synced encryption keys — black-box audio skipped.',
        );
        return;
      }

      state = state.copyWith(
        isRecordingAudioClue: true,
        audioClueStatusMessage:
            'Recording 15s encrypted black-box audio clue...',
      );

      final audioBytes = await hw.recordAudioClue(durationSeconds: 15);
      if (audioBytes == null || audioBytes.isEmpty) {
        state = state.copyWith(
          isRecordingAudioClue: false,
          audioClueStatusMessage:
              'Could not capture ambient audio (microphone busy or unavailable).',
        );
        return;
      }

      if (isQueuedOfflineSos || safetyEventId.startsWith('offline-')) {
        _pendingOfflineAudioBytes = audioBytes;
        _pendingOfflineAudioUserId = user.id;
        state = state.copyWith(
          isRecordingAudioClue: false,
          audioClueStatusMessage:
              '15s SOS audio recorded offline — queued to encrypt & upload once internet returns.',
        );
        return;
      }

      await _encryptAndUploadOrQueueAudio(
        userId: user.id,
        safetyEventId: safetyEventId,
        audioBytes: audioBytes,
      );
    } catch (_) {
      state = state.copyWith(
        isRecordingAudioClue: false,
        audioClueStatusMessage:
            'Audio clue upload failed — SOS alert remains active.',
      );
    }
  }

  Future<void> _encryptAndUploadOrQueueAudio({
    required String userId,
    required String safetyEventId,
    required Uint8List audioBytes,
  }) async {
    final circles =
        ref.read(circlesListControllerProvider).valueOrNull ?? const [];
    final activeCircles = circles.where((c) => c.myStatus == 'active').toList();
    final storage = ref.read(secureStorageProvider);
    final crypto = ref.read(aesGcmCryptoProvider);
    final repo = ref.read(safetyRepositoryProvider);
    final offlineQueue = ref.read(offlineSyncQueueProvider);
    int uploadedCount = 0;
    int queuedCount = 0;

    for (final circle in activeCircles) {
      final keyB64 = await storage.readCircleKey(
        userId,
        circle.id,
        keyVersion: circle.keyVersion,
      );
      if (keyB64 == null || keyB64.isEmpty) continue;
      final secretKey = crypto.importKeyBase64(keyB64);
      final aad = utf8.encode(
        'quietpane:audio-clue:v1:circle:${circle.id}:event:$safetyEventId',
      );
      final encrypted = await crypto.encryptBytes(
        plaintext: audioBytes,
        secretKey: secretKey,
        aad: aad,
      );
      try {
        await repo.uploadEncryptedAudioClue(
          safetyEventId: safetyEventId,
          circleId: circle.id,
          keyVersion: circle.keyVersion,
          nonceB64: encrypted.nonceBase64,
          ciphertextB64: encrypted.ciphertextBase64,
          macB64: encrypted.macBase64,
          durationSeconds: 15,
          byteSize: audioBytes.length,
        );
        uploadedCount++;
      } on ApiException catch (e) {
        if (e.isNetworkError) {
          await offlineQueue.enqueue(
            actionType: 'sos_audio_clue',
            httpMethod: 'POST',
            endpointPath: '/api/v1/safety/sos/$safetyEventId/audio',
            body: {
              'circle_id': circle.id,
              'key_version': circle.keyVersion,
              'algorithm': 'AES-256-GCM',
              'nonce_b64': encrypted.nonceBase64,
              'ciphertext_b64': encrypted.ciphertextBase64,
              'mac_b64': encrypted.macBase64,
              'duration_seconds': 15,
              'byte_size': audioBytes.length,
            },
          );
          queuedCount++;
        } else {
          rethrow;
        }
      }
    }

    if (uploadedCount > 0) {
      await repo.logLocalEvent(
        eventType: 'sos_audio_clue_uploaded',
        statusCode: 'emergency',
        detail:
            '15s black-box audio clue encrypted (AES-256-GCM) and uploaded to active circles.',
      );
      ref.read(audioClueRefreshTickProvider.notifier).state++;
      state = state.copyWith(
        isRecordingAudioClue: false,
        audioClueStatusMessage:
            '15s black-box audio encrypted (AES-256-GCM) & uploaded to active circles.',
      );
    } else if (queuedCount > 0) {
      state = state.copyWith(
        isRecordingAudioClue: false,
        audioClueStatusMessage:
            '15s black-box audio encrypted & queued offline — will upload automatically on reconnect.',
      );
    } else {
      state = state.copyWith(
        isRecordingAudioClue: false,
        audioClueStatusMessage:
            'No synced circle key found to encrypt the audio clue.',
      );
    }
  }

  Future<void> _dispatchOfflineGsmSmsFallback(String? note) async {
    try {
      final prefs = ref.read(appPreferencesProvider);
      if (!prefs.offlineSmsFallbackEnabled) return;
      final targets = prefs.offlineSmsNumbers;
      if (targets.isEmpty) return;

      final hw = ref.read(deviceHardwareServiceProvider);
      final perms = await hw.checkRuntimePermissions();
      if (!perms.sms) return;

      final user = ref.read(authControllerProvider).user;
      final mapState = ref.read(encryptedMapControllerProvider);
      final fix = mapState.myRealFix;
      final coords = fix != null
          ? ' Last GPS: https://maps.google.com/?q=${fix.latitude.toStringAsFixed(5)},${fix.longitude.toStringAsFixed(5)}'
          : '';
      final msg =
          'SHIELDPULSE OFFLINE SOS from ${user?.fullName ?? 'User'}: ${note ?? 'Emergency! Internet unavailable.'}$coords';

      final sent = await hw.sendOfflineSms(
        phoneNumbers: targets,
        message: msg,
        simSlot: prefs.offlineSmsSimSlot,
      );
      if (sent) {
        final simLabel = switch (prefs.offlineSmsSimSlot) {
          0 => 'SIM 1',
          1 => 'SIM 2',
          _ => 'Default SIM',
        };
        await ref.read(safetyRepositoryProvider).logLocalEvent(
              eventType: 'sos_offline_sms_sent',
              statusCode: 'emergency',
              detail:
                  'Offline GSM SMS fallback sent via $simLabel to ${targets.length} contact${targets.length == 1 ? '' : 's'} (${targets.join(', ')}).',
            );
      }
    } catch (_) {
      // Non-fatal fallback.
    }
  }

  /// Explicitly acknowledges an active SOS raised by another circle member.
  Future<bool> acknowledgePeerSos(String eventId, {String? note}) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await ref.read(safetyRepositoryProvider).acknowledgeSos(
            eventId,
            note: note,
          );
      state = state.copyWith(isBusy: false, clearError: true);
      await refreshAll();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }

  /// Resolves ONLY the single SOS identified by [sosId], keeping all other
  /// active SOS events (from different times or circle members) intact.
  Future<bool> resolveSosById(
    String sosId, {
    String? resolutionNote,
  }) async {
    final nextResolving = {...state.resolvingSosIds, sosId};
    state = state.copyWith(resolvingSosIds: nextResolving, clearError: true);
    try {
      final record = await ref.read(safetyRepositoryProvider).resolveSos(
            sosEventId: sosId,
            resolutionNote: resolutionNote,
          );
      final resolveQueuedOffline =
          record.deliveryState == SosDeliveryState.queuedLocally;
      if (resolveQueuedOffline) {
        // QP-ADV-007: Resolution is queued offline — keep SOS visually active
        // (never show Green "Checked In Safe") until the server confirms!
        state = state.copyWith(
          resolvingSosIds: {...state.resolvingSosIds}..remove(sosId),
          sosResolveQueuedOffline: true,
          clearError: true,
        );
        await refreshAll();
        return true;
      }
      final user = ref.read(authControllerProvider).user;
      final remainingMap =
          Map<String, SafetyEventRecord>.from(state.activeSosById)
            ..remove(sosId);
      final updatedEvents = state.circleEvents
          .map(
            (e) => e.id == sosId
                ? SafetyEventRecord(
                    id: e.id,
                    userId: e.userId,
                    userFullName: e.userFullName,
                    userPhoneNumber: e.userPhoneNumber,
                    userEmergencyNote: e.userEmergencyNote,
                    circleId: e.circleId,
                    clientEventId: e.clientEventId,
                    eventType: e.eventType,
                    safetyStatus: e.safetyStatus,
                    deliveryState: SosDeliveryState.resolved,
                    deliveredCount: e.deliveredCount,
                    acknowledgedCount: e.acknowledgedCount,
                    receipts: e.receipts,
                    message: e.message,
                    checkInDueAt: e.checkInDueAt,
                    isResolved: true,
                    createdAt: e.createdAt,
                  )
                : e,
          )
          .toList(growable: false);

      final myRemaining = remainingMap.values
          .where((e) => user == null || e.userId == user.id || e.userId == 'local')
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      final stillActive = myRemaining.isNotEmpty;
      state = state.copyWith(
        activeSosById: remainingMap,
        resolvingSosIds: {...state.resolvingSosIds}..remove(sosId),
        circleEvents: updatedEvents,
        isSosActive: stillActive,
        myActiveSosEvent: myRemaining.firstOrNull,
        clearMyActiveSosEvent: !stillActive,
        mySosDeliveryState: myRemaining.firstOrNull?.deliveryState,
        clearMySosDeliveryState: !stillActive,
        sosResolveQueuedOffline: false,
        lastCheckInAt: !stillActive ? record.createdAt : state.lastCheckInAt,
        clearError: true,
        isRecordingAudioClue: stillActive ? state.isRecordingAudioClue : false,
        clearAudioClueStatus: !stillActive,
      );
      _capturedAudioEventIds.remove(sosId);
      await refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        resolvingSosIds: {...state.resolvingSosIds}..remove(sosId),
        errorMessage: e.message,
      );
      return false;
    }
  }

  /// Marks the user safe and resolves all active SOS alerts across circles.
  Future<bool> resolveActiveSos({String? resolutionNote}) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final record = await ref.read(safetyRepositoryProvider).resolveSos(
            resolutionNote: resolutionNote,
          );
      final user = ref.read(authControllerProvider).user;
      if (user != null) {
        await ref.read(secureStorageProvider).deleteActiveCheckInDueAt(user.id);
      }
      final resolveQueuedOffline =
          record.deliveryState == SosDeliveryState.queuedLocally;
      if (resolveQueuedOffline) {
        // QP-ADV-007: Keep SOS visually active until server confirms resolve.
        state = state.copyWith(
          sosResolveQueuedOffline: true,
          isBusy: false,
          clearError: true,
        );
        await refreshAll();
        return true;
      }
      final remainingPeerSos = Map<String, SafetyEventRecord>.from(
        state.activeSosById,
      )..removeWhere(
          (_, e) => user == null || e.userId == user.id || e.userId == 'local',
        );
      state = state.copyWith(
        isSosActive: false,
        clearMySosDeliveryState: true,
        clearMyActiveSosEvent: true,
        activeSosById: remainingPeerSos,
        sosResolveQueuedOffline: resolveQueuedOffline,
        isBusy: false,
        lastCheckInAt: record.createdAt,
        clearCheckInDueAt: true,
        clearRemainingCheckIn: true,
        isCheckInOverdue: false,
        clearError: true,
        isRecordingAudioClue: false,
        clearAudioClueStatus: true,
      );
      _capturedAudioEventIds.clear();
      await refreshAll();
      ref.read(circlesListControllerProvider.notifier).silentRefresh();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }
}

/// Bumped whenever a new encrypted black-box audio clue is uploaded (locally
/// or via WebSocket `safety.audio_clue_added`) so open SOS views refresh live.
final audioClueRefreshTickProvider = StateProvider<int>((ref) => 0);

final safetyControllerProvider =
    NotifierProvider<SafetyController, SafetyState>(
  SafetyController.new,
);

/// Evaluates the deterministic [RuleBasedSafetyDecisionEngine] from live app state.
final liveSafetyDecisionProvider =
    FutureProvider.autoDispose<SafetyDecision>((ref) async {
  final engine = ref.read(safetyDecisionEngineProvider);
  final safetyState = ref.watch(safetyControllerProvider);
  final mapState = ref.watch(encryptedMapControllerProvider);
  final syncStatus = ref.watch(realtimeSyncControllerProvider);

  return engine.evaluate(
    SafetySignalSnapshot(
      evaluatedAt: DateTime.now().toUtc(),
      isMonitoringActive: mapState.isSharingLive,
      hasNetworkConnection: syncStatus == RealtimeSyncStatus.connected ||
          (syncStatus == RealtimeSyncStatus.connecting &&
              mapState.errorMessage == null),
      manualSosTriggered: safetyState.isSosActive,
      locationFix: mapState.myRealFix,
      lastCheckInAt: safetyState.lastCheckInAt,
      checkInDueAt: safetyState.checkInDueAt,
    ),
  );
});
