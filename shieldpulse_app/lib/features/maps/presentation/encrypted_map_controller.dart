import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/hardware/device_hardware_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/realtime_sync_service.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../circles/domain/circle_models.dart';
import '../../circles/presentation/circles_controller.dart';
import '../../safety/data/safety_repository.dart';
import '../../safety/domain/safety_decision_engine.dart';
import '../../safety/presentation/safety_controller.dart';
import '../data/device_gps_service.dart';
import '../data/encrypted_location_repository.dart';
import '../data/encrypted_zones_repository.dart';
import '../domain/encrypted_location_models.dart';
import '../domain/geofence_and_motion_engine.dart';
import '../domain/ml/adaptive_battery_optimizer.dart';
import '../domain/ml/gps_quality_pipeline.dart';
import '../domain/ml/on_device_ml_bundle.dart';
import '../domain/safe_zone_models.dart';

class EncryptedMapState {
  const EncryptedMapState({
    this.selectedCircleId,
    this.availability = LocationAvailability.checking,
    this.isSharingLive = false,
    this.isBusy = false,
    this.myRealFix,
    this.myGpsQualityProb,
    this.myGpsReliable,
    this.myTravelMode = TravelMode.unknown,
    this.mySpeedKmh,
    this.memberLocations = const [],
    this.zones = const [],
    this.recentAlerts = const [],
    this.activeTrip,
    this.lastSyncedAt,
    this.errorMessage,
  });

  final String? selectedCircleId;
  final LocationAvailability availability;
  final bool isSharingLive;
  final bool isBusy;

  /// Real device GNSS fix (strictly null when GPS is off or unacquired).
  final RealLocationFix? myRealFix;

  /// Latest calibrated GPS reliability probability from on-device Model 1.
  final double? myGpsQualityProb;

  /// Whether the latest GPS fix passed reliability verification.
  final bool? myGpsReliable;
  final TravelMode myTravelMode;
  final double? mySpeedKmh;
  final List<DecryptedMemberLocation> memberLocations;
  final List<SafeZoneDefinition> zones;
  final List<DecryptedCircleAlert> recentAlerts;
  final MonitoredTrip? activeTrip;
  final DateTime? lastSyncedAt;
  final String? errorMessage;

  EncryptedMapState copyWith({
    String? selectedCircleId,
    bool clearSelectedCircle = false,
    LocationAvailability? availability,
    bool? isSharingLive,
    bool? isBusy,
    RealLocationFix? myRealFix,
    bool clearMyRealFix = false,
    double? myGpsQualityProb,
    bool? myGpsReliable,
    bool clearMyGpsQuality = false,
    TravelMode? myTravelMode,
    double? mySpeedKmh,
    bool clearMySpeed = false,
    List<DecryptedMemberLocation>? memberLocations,
    List<SafeZoneDefinition>? zones,
    List<DecryptedCircleAlert>? recentAlerts,
    MonitoredTrip? activeTrip,
    bool clearActiveTrip = false,
    DateTime? lastSyncedAt,
    String? errorMessage,
    bool clearError = false,
  }) {
    return EncryptedMapState(
      selectedCircleId: clearSelectedCircle
          ? null
          : (selectedCircleId ?? this.selectedCircleId),
      availability: availability ?? this.availability,
      isSharingLive: isSharingLive ?? this.isSharingLive,
      isBusy: isBusy ?? this.isBusy,
      myRealFix: clearMyRealFix ? null : (myRealFix ?? this.myRealFix),
      myGpsQualityProb: clearMyGpsQuality
          ? null
          : (myGpsQualityProb ?? this.myGpsQualityProb),
      myGpsReliable:
          clearMyGpsQuality ? null : (myGpsReliable ?? this.myGpsReliable),
      myTravelMode: myTravelMode ?? this.myTravelMode,
      mySpeedKmh: clearMySpeed ? null : (mySpeedKmh ?? this.mySpeedKmh),
      memberLocations: memberLocations ?? this.memberLocations,
      zones: zones ?? this.zones,
      recentAlerts: recentAlerts ?? this.recentAlerts,
      activeTrip: clearActiveTrip ? null : (activeTrip ?? this.activeTrip),
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Coordinates real Android GNSS streaming, AES-256-GCM encrypted location
/// publishing, zero-knowledge Safe Zone boundaries, Origin->Destination trips,
/// deterministic Driving detection, and decrypt-then-trigger notifications.
class EncryptedMapController extends Notifier<EncryptedMapState> {
  StreamSubscription<GpsFixReading>? _gpsSub;
  StreamSubscription<DeviceHardwareEvent>? _smsPingSub;
  Timer? _pollTimer;
  DateTime? _lastPublishAt;
  DateTime? _lastFixReceivedAt;
  RealLocationFix? _previousFix;
  final List<double> _recentSpeedsMps = [];
  late final GeofenceTransitionTracker _geofenceTracker =
      GeofenceTransitionTracker(
    evaluator: ref.read(geofenceEvaluatorProvider),
  );
  // Guardian-side per-peer Safe Zone trackers so zone exits/entries alert
  // Guardians even if the moving member's phone hasn't self-reported yet.
  final Map<String, GeofenceTransitionTracker> _peerZoneTrackers = {};
  final Map<String, DateTime> _lastEvaluatedPeerFixAt = {};
  // Deduplicates local Guardian-side zone alerts and incoming E2EE alerts
  // across a 3-minute window so Guardians never get double-notified.
  final Map<String, DateTime> _recentZoneAlertSentAt = {};
  late final GpsQualityPipeline _gpsQualityPipeline = GpsQualityPipeline(
    geofenceEvaluator: ref.read(geofenceEvaluatorProvider),
  );
  bool _drivingAlertSentThisSession = false;
  GpsTrackingProfile _activeProfile = GpsTrackingProfile.moving;
  int? _lastKnownBatteryPercent;
  bool _lastKnownIsCharging = false;
  bool _isAppInForeground = true;
  bool _isSignificantMotionSleeping = false;
  bool _isStartingLiveSharing = false;
  DateTime? _stationarySinceUtc;
  double? _lastUploadedLat;
  double? _lastUploadedLng;
  int? _lastUploadedBatteryPercent;
  DateTime? _lastUploadedAtUtc;
  final AdaptiveBatteryOptimizer _batteryOptimizer = AdaptiveBatteryOptimizer();
  int _stationaryStreak = 0;
  int _pollTickCount = 0;
  Timer? _foregroundSyncTimer;

  @override
  EncryptedMapState build() {
    ref.onDispose(_disposeAllStreams);
    // SP-007: Watch authenticated identity so logout or switching accounts
    // immediately cancels GPS streams/timers and wipes prior user map state.
    ref.watch(
      authControllerProvider.select((s) => (s.status, s.user?.id)),
    );
    _disposeAllStreams();
    _lastPublishAt = null;
    _lastFixReceivedAt = null;
    _previousFix = null;
    _recentSpeedsMps.clear();
    _geofenceTracker.clear();
    _peerZoneTrackers.clear();
    _lastEvaluatedPeerFixAt.clear();
    _recentZoneAlertSentAt.clear();
    _gpsQualityPipeline.reset();
    _drivingAlertSentThisSession = false;
    _activeProfile = GpsTrackingProfile.moving;
    _isStartingLiveSharing = false;
    _stationaryStreak = 0;
    _stationarySinceUtc = null;
    _lastUploadedLat = null;
    _lastUploadedLng = null;
    _lastUploadedBatteryPercent = null;
    _lastUploadedAtUtc = null;
    _pollTickCount = 0;
    return const EncryptedMapState();
  }

  /// Called by MainNavigationShell when app transitions foreground/background.
  void setAppForeground(bool isForeground) {
    _isAppInForeground = isForeground;
    if (isForeground) {
      _ensureForegroundSyncTimer();
      if (_activeSyncedCircles().isNotEmpty) {
        unawaited(refreshMemberLocations());
        unawaited(_autoStartLiveSharingIfAllowed());
      }
    } else {
      _foregroundSyncTimer?.cancel();
      _foregroundSyncTimer = null;
    }
  }

  void _ensureForegroundSyncTimer() {
    if (!_isAppInForeground || _activeSyncedCircles().isEmpty) {
      _foregroundSyncTimer?.cancel();
      _foregroundSyncTimer = null;
      return;
    }
    if (_foregroundSyncTimer != null) return;
    _foregroundSyncTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        if (!_isAppInForeground || _activeSyncedCircles().isEmpty) {
          _foregroundSyncTimer?.cancel();
          _foregroundSyncTimer = null;
          return;
        }
        unawaited(refreshMemberLocations());
      },
    );
  }

  /// Automatically enables live sharing whenever the user is in a synced
  /// circle, has OS GPS permission ready, and has not explicitly paused it
  /// in Settings.
  Future<void> _autoStartLiveSharingIfAllowed() async {
    if (state.isSharingLive || _isStartingLiveSharing) return;
    final user = ref.read(authControllerProvider).user;
    if (user == null || _activeSyncedCircles().isEmpty) return;

    bool? savedPref;
    try {
      savedPref = await ref
          .read(secureStorageProvider)
          .readLiveSharingPreference(user.id);
    } catch (_) {}
    if (savedPref == false) return;

    await checkGpsAvailability();
    if (state.availability == LocationAvailability.ready &&
        !state.isSharingLive) {
      await startLiveSharing(persistPreference: false);
    }
  }

  /// Dynamically boosts GPS sampling to 3s/2m during active SOS and restores
  /// battery-saving adaptive tracking once resolved.
  void setSosTrackingBoost(bool isSosActive) {
    if (!state.isSharingLive) return;
    final userId = ref.read(authControllerProvider).user?.id;
    if (userId == null) return;
    final desired = isSosActive
        ? GpsTrackingProfile.sos
        : (state.myTravelMode == TravelMode.stationary
            ? GpsTrackingProfile.stationary
            : GpsTrackingProfile.moving);
    if (isSosActive || desired != _activeProfile || _isSignificantMotionSleeping) {
      _wakeFromSignificantMotionSleep();
      _subscribeGpsStream(
        gps: ref.read(deviceGpsServiceProvider),
        userId: userId,
        profile: desired,
      );
    }
  }

  void _wakeFromSignificantMotionSleep() {
    if (!_isSignificantMotionSleeping) return;
    _isSignificantMotionSleeping = false;
    unawaited(
      ref.read(deviceHardwareServiceProvider).cancelSignificantMotionWake(),
    );
  }

  void _stopTimersAndStreams() {
    _wakeFromSignificantMotionSleep();
    _gpsSub?.cancel();
    _gpsSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _disposeAllStreams() {
    _stopTimersAndStreams();
    _foregroundSyncTimer?.cancel();
    _foregroundSyncTimer = null;
    _smsPingSub?.cancel();
    _smsPingSub = null;
  }

  void _ensureSmsReplyListener() {
    if (_smsPingSub != null) return;
    _smsPingSub = ref.read(deviceHardwareServiceProvider).hardwareEvents().listen(
      (event) {
        if (event.type == 'sms_location_reply') {
          applyOfflineSmsLocationReply(event);
        } else if (event.type == 'significant_motion_wake') {
          _onSignificantMotionWake();
        }
      },
    );
  }

  void _onSignificantMotionWake() {
    if (!_isSignificantMotionSleeping || !state.isSharingLive) return;
    _isSignificantMotionSleeping = false;
    _stationaryStreak = 0;
    _stationarySinceUtc = null;
    final userId = ref.read(authControllerProvider).user?.id;
    if (userId == null) return;
    final isSosActive = ref.read(safetyControllerProvider).isSosActive;
    _subscribeGpsStream(
      gps: ref.read(deviceGpsServiceProvider),
      userId: userId,
      profile: isSosActive ? GpsTrackingProfile.sos : GpsTrackingProfile.moving,
    );
  }

  /// Plots a received offline GSM SMS location ping reply directly on the map
  /// so Guardians can see the member's GPS pin even with zero internet.
  void applyOfflineSmsLocationReply(DeviceHardwareEvent event) {
    final lat = event.latitude;
    final lng = event.longitude;
    if (lat == null || lng == null) return;
    final sender = (event.senderPhone ?? 'Circle Member').trim();
    final capturedAt = event.receivedAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(event.receivedAtMs!, isUtc: true)
        : DateTime.now().toUtc();
    final smsPin = DecryptedMemberLocation(
      circleId: state.selectedCircleId ?? 'offline-sms',
      userId: 'sms-ping-$sender',
      fullName: 'SMS Pin ($sender)',
      role: 'member',
      latitude: lat,
      longitude: lng,
      accuracyMeters: 25,
      capturedAt: capturedAt,
      serverUpdatedAt: capturedAt,
      keyVersion: 1,
      isCurrentUser: false,
      travelMode: TravelMode.unknown,
      batteryPercent: event.batteryPercent,
    );
    final updated = [
      ...state.memberLocations.where((m) => m.userId != smsPin.userId),
      smsPin,
    ];
    state = state.copyWith(memberLocations: updated);
  }

  Future<void> initialize() async {
    _ensureSmsReplyListener();
    final cachedSmsReply = await ref
        .read(deviceHardwareServiceProvider)
        .consumeLatestSmsLocationReply();
    if (cachedSmsReply != null) {
      applyOfflineSmsLocationReply(cachedSmsReply);
    }
    await ref.read(localNotificationServiceProvider).initialize();
    // Warm up local LightGBM assets in a background isolate ONLY when an ML
    // feature is enabled (lazy-loaded on demand if toggled on later).
    final prefs = ref.read(appPreferencesProvider);
    if (prefs.smartLocationMlEnabled || prefs.impactDetectionEnabled) {
      unawaited(ref.read(onDeviceMlBundleProvider.future));
    }
    await checkGpsAvailability();
    final circles = ref.read(circlesListControllerProvider).valueOrNull ?? [];
    final syncedCircles = circles
        .where((c) => c.isActive && c.keyStatus == CircleKeyStatus.synced)
        .toList();

    if (syncedCircles.isEmpty) {
      final preservedSmsPins = state.memberLocations
          .where((loc) => loc.userId.startsWith('sms-ping-'))
          .toList(growable: false);
      state = state.copyWith(
        clearSelectedCircle: true,
        memberLocations: preservedSmsPins,
        zones: const [],
        recentAlerts: const [],
      );
      // Even in solo mode (0 circles), read a local-only real GPS fix when
      // permission is already granted so the Map tab centers on "You".
      if (state.availability == LocationAvailability.ready &&
          state.myRealFix == null) {
        unawaited(locateCurrentPosition());
      }
      return;
    }

    // SP-009: Restore persisted MonitoredTrip across app restarts.
    MonitoredTrip? restoredTrip = state.activeTrip;
    final user = ref.read(authControllerProvider).user;
    if (restoredTrip == null && user != null) {
      final rawTrip = await ref
          .read(secureStorageProvider)
          .readActiveMonitoredTripJson(user.id);
      if (rawTrip != null && rawTrip.isNotEmpty) {
        try {
          final parsed =
              MonitoredTrip.fromJson(jsonDecode(rawTrip) as Map<String, dynamic>);
          if (!parsed.hasArrivedDestination &&
              syncedCircles.any((c) => c.id == parsed.circleId)) {
            restoredTrip = parsed;
          }
        } catch (_) {
          // Ignore malformed persisted trip snapshot.
        }
      }
    }

    final targetId = restoredTrip != null &&
            syncedCircles.any((c) => c.id == restoredTrip!.circleId)
        ? restoredTrip.circleId
        : (state.selectedCircleId != null &&
                syncedCircles.any((c) => c.id == state.selectedCircleId)
            ? state.selectedCircleId!
            : syncedCircles.first.id);

    state = state.copyWith(
      selectedCircleId: targetId,
      activeTrip: restoredTrip,
    );
    _ensureForegroundSyncTimer();
    await Future.wait([
      refreshMemberLocations(),
      refreshZonesAndAlerts(),
    ]);

    // Automatically start live sharing whenever the user is in a synced circle
    // AND has granted OS location permission — unless they explicitly paused it.
    if (user != null &&
        state.availability == LocationAvailability.ready &&
        !state.isSharingLive) {
      bool? savedPref;
      try {
        savedPref = await ref
            .read(secureStorageProvider)
            .readLiveSharingPreference(user.id);
      } catch (_) {}
      if (savedPref != false) {
        unawaited(startLiveSharing(persistPreference: false));
        return;
      }
    }

    if (state.availability == LocationAvailability.ready &&
        state.myRealFix == null) {
      unawaited(locateCurrentPosition());
    }
  }

  /// Synchronizes map selection, member pins, and continuous live sharing after
  /// any circle membership or key-version change (create, QR approval, leave,
  /// removal, key rotation, or deletion).
  Future<void> syncAfterCircleChange({
    String? preferredCircleId,
    String? removedCircleId,
    bool autoStartSharingIfPermitted = false,
  }) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final syncedCircles = _activeSyncedCircles();
    if (syncedCircles.isEmpty) {
      if (state.isSharingLive) {
        _stopTimersAndStreams();
      }
      state = state.copyWith(
        clearSelectedCircle: true,
        isSharingLive: false,
        memberLocations: const [],
        zones: const [],
        recentAlerts: const [],
        clearActiveTrip: true,
      );
      return;
    }

    String targetId;
    if (preferredCircleId != null &&
        syncedCircles.any((c) => c.id == preferredCircleId)) {
      targetId = preferredCircleId;
    } else if (state.selectedCircleId != null &&
        state.selectedCircleId != removedCircleId &&
        syncedCircles.any((c) => c.id == state.selectedCircleId)) {
      targetId = state.selectedCircleId!;
    } else {
      targetId = syncedCircles.first.id;
    }

    final switchedCircle = state.selectedCircleId != targetId;
    if (switchedCircle) {
      _geofenceTracker.clear();
    }
    state = state.copyWith(
      selectedCircleId: targetId,
      clearActiveTrip: removedCircleId != null &&
          state.activeTrip?.circleId == removedCircleId,
      clearError: true,
    );

    _ensureForegroundSyncTimer();
    await Future.wait([
      refreshMemberLocations(),
      refreshZonesAndAlerts(),
    ]);

    if (state.isSharingLive) {
      // Immediately publish current encrypted fix to all synced circles (so a
      // newly approved member or newly rotated key sees our pin right away!).
      if (state.myRealFix != null) {
        await _publishFixToAllSyncedCircles(
          userId: user.id,
          fix: state.myRealFix!,
          travelMode: state.myTravelMode,
          speedKmh: state.mySpeedKmh,
        );
        await refreshMemberLocations();
      }
      return;
    }

    if (autoStartSharingIfPermitted) {
      await _autoStartLiveSharingIfAllowed();
    } else {
      // Even when a caller didn't explicitly pass autoStartSharingIfPermitted,
      // auto-enable live sharing as long as the user hasn't paused in Settings.
      await _autoStartLiveSharingIfAllowed();
    }
  }

  /// Reads a real on-device GNSS fix strictly locally for viewing yourself on
  /// the map (works even with 0 circles, NEVER uploads to backend and NEVER
  /// fabricates fake coordinates).
  Future<bool> locateCurrentPosition({bool requestIfDenied = false}) async {
    final gps = ref.read(deviceGpsServiceProvider);
    var availability = await gps.checkAvailability();
    if (requestIfDenied && availability == LocationAvailability.permissionDenied) {
      availability = await gps.requestPermission();
    }
    state = state.copyWith(availability: availability);
    if (availability != LocationAvailability.ready) {
      return false;
    }

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final reading = await gps.getCurrentFix();
      final prev = state.myRealFix;
      // Never let a coarse cell-tower jump (>80m) replace a recent clean fix (<30m).
      final isCoarseRegression = prev != null &&
          prev.accuracyMeters <= 30.0 &&
          reading.fix.accuracyMeters > 80.0 &&
          DateTime.now().toUtc().difference(prev.capturedAt.toUtc()).inMinutes < 5;
      state = state.copyWith(
        isBusy: false,
        availability: LocationAvailability.ready,
        myRealFix: isCoarseRegression ? prev : reading.fix,
        clearError: true,
      );
      if (!state.isSharingLive && _activeSyncedCircles().isNotEmpty) {
        unawaited(_autoStartLiveSharingIfAllowed());
      }
      return true;
    } catch (_) {
      state = state.copyWith(
        isBusy: false,
        errorMessage:
            'Could not acquire a GPS lock yet. Move near a window or outdoors and tap Locate.',
      );
      return false;
    }
  }

  Future<void> checkGpsAvailability() async {
    final availability =
        await ref.read(deviceGpsServiceProvider).checkAvailability();
    state = state.copyWith(availability: availability);
  }

  Future<void> requestLocationPermission() async {
    state = state.copyWith(isBusy: true, clearError: true);
    final availability =
        await ref.read(deviceGpsServiceProvider).requestPermission();
    state = state.copyWith(availability: availability, isBusy: false);
    if (availability == LocationAvailability.ready) {
      await locateCurrentPosition();
    }
  }

  Future<void> openLocationSettings() async {
    await ref.read(deviceGpsServiceProvider).openLocationSettings();
  }

  Future<void> openAppSettings() async {
    await ref.read(deviceGpsServiceProvider).openAppSettings();
  }

  Future<void> selectCircle(String circleId) async {
    if (state.selectedCircleId == circleId) return;

    // Never turn off live location sharing when switching which circle is
    // viewed on the Map — live sharing continues smoothly across all synced circles.
    _geofenceTracker.clear();
    final preservedSmsPins = state.memberLocations
        .where((loc) => loc.isOfflineSmsPin)
        .toList(growable: false);
    state = state.copyWith(
      selectedCircleId: circleId,
      memberLocations: preservedSmsPins,
      zones: const [],
      recentAlerts: const [],
      clearError: true,
    );
    await Future.wait([
      refreshMemberLocations(),
      refreshZonesAndAlerts(),
    ]);
    if (state.myRealFix != null) {
      _seedZoneBaselines(state.myRealFix!);
    }
  }

  Future<void> refreshMemberLocations() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    final synced = _activeSyncedCircles();
    final circleIds = synced.isNotEmpty
        ? synced.map((c) => c.id).toList(growable: false)
        : (state.selectedCircleId != null ? [state.selectedCircleId!] : <String>[]);
    if (circleIds.isEmpty) return;

    try {
      final repo = ref.read(encryptedLocationRepositoryProvider);
      final results = await Future.wait(
        circleIds.map((cid) async {
          try {
            return await repo.fetchDecryptedLocationsDetailed(
              currentUserId: user.id,
              circleId: cid,
            );
          } catch (_) {
            return null;
          }
        }),
      );

      // Merge across ALL synced circles, keeping the newest fix per userId.
      final byUserId = <String, DecryptedMemberLocation>{};
      var totalFailed = 0;
      for (final res in results) {
        if (res == null) continue;
        totalFailed += res.failedPacketCount;
        for (final loc in res.locations) {
          final existing = byUserId[loc.userId];
          if (existing == null || loc.capturedAt.isAfter(existing.capturedAt)) {
            byUserId[loc.userId] = loc;
          }
        }
      }
      // Preserve recent offline SMS reply pins (< 30 min old) across HTTP refreshes.
      final nowUtc = DateTime.now().toUtc();
      for (final existing in state.memberLocations) {
        if (existing.userId.startsWith('sms-ping-') &&
            nowUtc.difference(existing.capturedAt.toUtc()).inMinutes < 30) {
          byUserId.putIfAbsent(existing.userId, () => existing);
        }
      }
      final merged = byUserId.values.toList(growable: false)
        ..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));

      state = state.copyWith(
        memberLocations: merged,
        lastSyncedAt: DateTime.now().toUtc(),
        errorMessage: totalFailed > 0
            ? '$totalFailed encrypted location packet(s) could not be decrypted (key version mismatch or tampered ciphertext). Open Circles to re-sync your key.'
            : null,
        clearError: totalFailed == 0,
      );
      for (final loc in merged) {
        if (!loc.isCurrentUser) {
          unawaited(_evaluatePeerZones(loc));
        }
      }
    } on ApiException catch (e) {
      state = state.copyWith(errorMessage: e.message);
    } catch (_) {
      state = state.copyWith(
        errorMessage: 'Unable to fetch encrypted circle locations.',
      );
    }
  }

  Future<void> refreshZonesAndAlerts() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    final synced = _activeSyncedCircles();
    final circleIds = synced.isNotEmpty
        ? synced.map((c) => c.id).toList(growable: false)
        : (state.selectedCircleId != null ? [state.selectedCircleId!] : <String>[]);
    if (circleIds.isEmpty) return;

    final repo = ref.read(encryptedZonesRepositoryProvider);
    try {
      final fetched = await Future.wait(
        circleIds.map((cid) async {
          try {
            final pair = await Future.wait([
              repo.fetchDecryptedZones(currentUserId: user.id, circleId: cid),
              repo.fetchDecryptedAlerts(currentUserId: user.id, circleId: cid),
            ]);
            return pair;
          } catch (_) {
            return null;
          }
        }),
      );

      final zonesById = <String, SafeZoneDefinition>{};
      final alertsById = <String, DecryptedCircleAlert>{};
      for (final pair in fetched) {
        if (pair == null) continue;
        for (final z in pair[0] as List<SafeZoneDefinition>) {
          zonesById[z.id] = z;
        }
        for (final a in pair[1] as List<DecryptedCircleAlert>) {
          alertsById[a.id] = a;
        }
      }
      final mergedZones = zonesById.values.toList(growable: false)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      // QP-ADV-013: Prune remotely deleted zones from trackers and cancel any
      // orphaned MonitoredTrip referencing a deleted zone.
      final survivingZoneIds = zonesById.keys.toSet();
      for (final oldZone in state.zones) {
        if (!survivingZoneIds.contains(oldZone.id)) {
          _geofenceTracker.removeZone(oldZone.id);
          for (final tracker in _peerZoneTrackers.values) {
            tracker.removeZone(oldZone.id);
          }
        }
      }
      final currentTrip = state.activeTrip;
      if (currentTrip != null &&
          (!survivingZoneIds.contains(currentTrip.originZoneId) ||
              !survivingZoneIds.contains(currentTrip.destinationZoneId))) {
        cancelMonitoredTrip();
      }
      // Preserve recent local Guardian-side peer zone alerts (< 30 min old).
      final nowUtc = DateTime.now().toUtc();
      for (final existing in state.recentAlerts) {
        if (existing.id.startsWith('peer-zone:') &&
            nowUtc.difference(existing.createdAt.toUtc()).inMinutes < 30) {
          alertsById.putIfAbsent(existing.id, () => existing);
        }
      }
      final mergedAlerts = alertsById.values.toList(growable: false)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      state = state.copyWith(
        zones: mergedZones,
        recentAlerts: mergedAlerts,
      );
      if (state.myRealFix != null) {
        _seedZoneBaselines(state.myRealFix!);
      }
      _seedPeerZoneBaselines();
    } catch (_) {
      // Keep existing zones/alerts on transient errors.
    }
  }

  Future<bool> createSafeZone({
    required String name,
    required ZoneShapeType shapeType,
    double? centerLatitude,
    double? centerLongitude,
    double? radiusMeters,
    List<SafeZonePoint> polygonPoints = const [],
    bool notifyOnEnter = true,
    bool notifyOnExit = true,
  }) async {
    final user = ref.read(authControllerProvider).user;
    final circleId = state.selectedCircleId;
    if (user == null || circleId == null) return false;

    final keyVersion = _selectedCircleKeyVersion(circleId);
    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final draft = SafeZoneDefinition(
        id: '',
        circleId: circleId,
        createdByUserId: user.id,
        createdByName: user.fullName,
        name: name.trim(),
        shapeType: shapeType,
        centerLatitude: centerLatitude,
        centerLongitude: centerLongitude,
        radiusMeters: radiusMeters,
        polygonPoints: polygonPoints,
        notifyOnEnter: notifyOnEnter,
        notifyOnExit: notifyOnExit,
        keyVersion: keyVersion,
        createdAt: DateTime.now().toUtc(),
      );

      final created =
          await ref.read(encryptedZonesRepositoryProvider).createEncryptedZone(
                currentUserId: user.id,
                circleId: circleId,
                keyVersion: keyVersion,
                draftZone: draft,
              );

      // Seed inside/outside baseline if we already have a real fix so we don't misfire.
      if (state.myRealFix != null) {
        _geofenceTracker.seedBaseline(created, state.myRealFix!);
      }
      _seedPeerZoneBaselines(onlyZone: created);

      state = state.copyWith(
        isBusy: false,
        zones: [created, ...state.zones],
        clearError: true,
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.message);
      return false;
    }
  }

  Future<void> deleteSafeZone(String zoneId) async {
    final targetZone = state.zones.where((z) => z.id == zoneId).firstOrNull;
    final circleId = targetZone?.circleId ?? state.selectedCircleId;
    if (circleId == null) return;
    try {
      await ref
          .read(encryptedZonesRepositoryProvider)
          .deleteZone(circleId: circleId, zoneId: zoneId);
      _geofenceTracker.removeZone(zoneId);
      for (final tracker in _peerZoneTrackers.values) {
        tracker.removeZone(zoneId);
      }
      final trip = state.activeTrip;
      if (trip != null &&
          (trip.originZoneId == zoneId || trip.destinationZoneId == zoneId)) {
        cancelMonitoredTrip();
      }
      state = state.copyWith(
        zones: state.zones.where((z) => z.id != zoneId).toList(growable: false),
      );
    } on ApiException catch (e) {
      state = state.copyWith(errorMessage: e.message);
    }
  }

  /// Starts an Origin -> Destination Monitored Trip (e.g. NUTECH -> Institute).
  Future<void> startMonitoredTrip({
    required SafeZoneDefinition origin,
    required SafeZoneDefinition destination,
  }) async {
    final user = ref.read(authControllerProvider).user;
    final circleId = state.selectedCircleId;
    if (user == null || circleId == null) return;

    final trip = MonitoredTrip(
      circleId: circleId,
      originZoneId: origin.id,
      originZoneName: origin.name,
      destinationZoneId: destination.id,
      destinationZoneName: destination.name,
      startedAt: DateTime.now().toUtc(),
    );
    state = state.copyWith(activeTrip: trip, clearError: true);
    await ref
        .read(secureStorageProvider)
        .writeActiveMonitoredTripJson(user.id, jsonEncode(trip.toJson()));

    await _publishEncryptedCircleAlert(
      circleId: circleId,
      eventType: 'trip_started',
      title: '${user.firstName} started trip',
      body: '${user.fullName} is heading from ${origin.name} to ${destination.name}.',
      zoneName: destination.name,
    );

    if (!state.isSharingLive) {
      await startLiveSharing();
    }
  }

  void cancelMonitoredTrip() {
    final user = ref.read(authControllerProvider).user;
    if (user != null) {
      unawaited(
        ref.read(secureStorageProvider).deleteActiveMonitoredTripJson(user.id),
      );
    }
    state = state.copyWith(clearActiveTrip: true);
  }

  Future<void> startLiveSharing({bool persistPreference = true}) async {
    if (_isStartingLiveSharing) return;
    final user = ref.read(authControllerProvider).user;
    final syncedCircles = _activeSyncedCircles();
    final circleId = state.selectedCircleId ??
        (syncedCircles.isNotEmpty ? syncedCircles.first.id : null);
    if (user == null || circleId == null || syncedCircles.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Select an active E2EE circle before sharing location.',
      );
      return;
    }

    // Already streaming live GPS — just ensure preference & latest fix are synced.
    if (state.isSharingLive && _gpsSub != null) {
      if (persistPreference) {
        unawaited(
          ref.read(secureStorageProvider).writeLiveSharingEnabled(user.id, true),
        );
      }
      if (state.myRealFix != null) {
        await _publishFixToAllSyncedCircles(
          userId: user.id,
          fix: state.myRealFix!,
          travelMode: state.myTravelMode,
          speedKmh: state.mySpeedKmh,
        );
        await refreshMemberLocations();
      }
      return;
    }

    _isStartingLiveSharing = true;
    _ensureSmsReplyListener();
    state = state.copyWith(
      selectedCircleId: circleId,
      isBusy: true,
      clearError: true,
    );

    try {
      final gps = ref.read(deviceGpsServiceProvider);
      var availability = await gps.checkAvailability();
      if (availability == LocationAvailability.permissionDenied) {
        availability = await gps.requestPermission();
      }

      if (availability != LocationAvailability.ready) {
        state = state.copyWith(
          availability: availability,
          isBusy: false,
          isSharingLive: false,
          errorMessage: availability == LocationAvailability.serviceDisabled
              ? 'Turn on Android Location (GPS) to share your real position.'
              : 'Location permission is required to read real GPS coordinates.',
        );
        return;
      }

      _recentSpeedsMps.clear();
      _previousFix = null;
      _geofenceTracker.clear();
      _peerZoneTrackers.clear();
      _lastEvaluatedPeerFixAt.clear();
      _recentZoneAlertSentAt.clear();
      _gpsQualityPipeline.reset();
      _drivingAlertSentThisSession = false;

      final mlBundle = await _loadMlBundleSafely();

      // Flip to Live immediately once OS permission is ready so an indoor GPS
      // timeout NEVER aborts the user back into Private/Paused mode.
      if (persistPreference) {
        unawaited(
          ref.read(secureStorageProvider).writeLiveSharingEnabled(user.id, true),
        );
      }

      RealLocationFix? initialFix;
      double? initialSpeedMps;
      double? initialHeading;
      TravelMode initialMotion = state.myTravelMode;
      double? initialSpeedKmh = state.mySpeedKmh;
      double? initialQualityProb = state.myGpsQualityProb;
      bool? initialReliable = state.myGpsReliable;

      try {
        final initialReading = await gps.getCurrentFix();
        final initialQuality = _gpsQualityPipeline.evaluate(
          initialReading,
          model: mlBundle?.gpsQualityModel,
          enableMl: _isSmartLocationMlEnabled,
        );
        final initialEffectiveReading = GpsFixReading(
          fix: initialQuality.effectiveFix,
          speedMetersPerSecond: initialReading.speedMetersPerSecond,
          speedAccuracyMetersPerSecond:
              initialReading.speedAccuracyMetersPerSecond,
          headingDegrees: initialReading.headingDegrees,
          isMocked: initialReading.isMocked,
        );
        final motion = _classifyReading(initialEffectiveReading);
        initialFix = initialQuality.effectiveFix;
        initialSpeedMps = initialReading.speedMetersPerSecond;
        initialHeading = initialReading.headingDegrees;
        initialMotion = motion.mode;
        initialSpeedKmh = motion.speedKmh;
        initialQualityProb = initialQuality.qualityProbability;
        initialReliable = initialQuality.isReliable;
        _seedZoneBaselines(initialFix);
        _lastFixReceivedAt = DateTime.now().toUtc();
      } catch (_) {
        // Indoor GPS lock timed out — fall back to last known fix if we have
        // one and keep Live Sharing active while the GPS stream acquires lock.
        initialFix = state.myRealFix;
      }

      state = state.copyWith(
        availability: LocationAvailability.ready,
        isSharingLive: true,
        isBusy: false,
        myRealFix: initialFix ?? state.myRealFix,
        myGpsQualityProb: initialQualityProb,
        myGpsReliable: initialReliable,
        myTravelMode: initialMotion,
        mySpeedKmh: initialSpeedKmh,
        clearError: true,
      );

      if (initialFix != null) {
        try {
          await _publishFixToAllSyncedCircles(
            userId: user.id,
            fix: initialFix,
            speedMetersPerSecond: initialSpeedMps,
            headingDegrees: initialHeading,
            travelMode: initialMotion,
            speedKmh: initialSpeedKmh,
          );
          _lastPublishAt = DateTime.now().toUtc();
        } catch (_) {
          // Stream will retry on next fix without dropping Live state.
        }
      }

      await refreshMemberLocations();

      _stopTimersAndStreams();
      _ensureForegroundSyncTimer();
      final isSosActive = ref.read(safetyControllerProvider).isSosActive;
      final initialProfile = isSosActive
          ? GpsTrackingProfile.sos
          : GpsTrackingProfile.moving;
      _stationaryStreak = 0;
      _pollTickCount = 0;
      _subscribeGpsStream(gps: gps, userId: user.id, profile: initialProfile);

      _pollTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) {
          _pollTickCount++;
          // SP-010: Decay stuck "Driving" state back to Stationary if parked >= 90s.
          if (state.isSharingLive &&
              state.myTravelMode == TravelMode.driving &&
              _lastFixReceivedAt != null &&
              DateTime.now().toUtc().difference(_lastFixReceivedAt!).inSeconds >=
                  90) {
            _recentSpeedsMps.clear();
            state = state.copyWith(
              myTravelMode: TravelMode.stationary,
              mySpeedKmh: 0,
            );
          }
          // Smart fallback polling: skip HTTP polling while WebSocket is live
          // (only run a lightweight 120s sweep when foregrounded; 0 background HTTP
          // wakeups while WebSocket is healthy!).
          final syncStatus = ref.read(realtimeSyncControllerProvider);
          final shouldPoll = syncStatus != RealtimeSyncStatus.connected ||
              (_isAppInForeground && _pollTickCount % 6 == 0);
          if (shouldPoll) {
            refreshMemberLocations();
          }
        },
      );
    } on ApiException catch (e) {
      state = state.copyWith(
        isBusy: false,
        isSharingLive: false,
        errorMessage: e.message,
      );
    } catch (_) {
      state = state.copyWith(
        isBusy: false,
        isSharingLive: false,
        errorMessage:
            'Could not acquire a real GPS fix. Make sure GPS is enabled and try again outdoors or near a window.',
      );
    } finally {
      _isStartingLiveSharing = false;
    }
  }

  void _subscribeGpsStream({
    required DeviceGpsService gps,
    required String userId,
    required GpsTrackingProfile profile,
  }) {
    _gpsSub?.cancel();
    _activeProfile = profile;
    _gpsSub = gps.positionStream(profile: profile).listen(
      (reading) async {
        if (!state.isSharingLive) return;
        _lastFixReceivedAt = DateTime.now().toUtc();

        // Google-Maps-Grade Coarse Cell-Tower Guard:
        // Never allow a coarse indoor cell-tower jump (>65m) to overwrite a
        // recent clean GPS fix (<=35m) or pollute your friend's map!
        final prevClean = state.myRealFix;
        if (prevClean != null &&
            prevClean.accuracyMeters <= 35.0 &&
            reading.fix.accuracyMeters > 65.0 &&
            _lastFixReceivedAt!
                    .difference(prevClean.capturedAt.toUtc())
                    .inMinutes <
                15) {
          return;
        }

        final currentBundle = ref.read(onDeviceMlBundleProvider).valueOrNull;
        final mlEnabled = _isSmartLocationMlEnabled;
        final quality = _gpsQualityPipeline.evaluate(
          reading,
          model: currentBundle?.gpsQualityModel,
          enableMl: mlEnabled,
        );
        final effectiveReading = GpsFixReading(
          fix: quality.effectiveFix,
          speedMetersPerSecond: reading.speedMetersPerSecond,
          speedAccuracyMetersPerSecond: reading.speedAccuracyMetersPerSecond,
          headingDegrees: reading.headingDegrees,
          isMocked: reading.isMocked,
        );
        final liveMotion = quality.isReliable
            ? _classifyReading(effectiveReading)
            : MotionClassification(
                mode: state.myTravelMode == TravelMode.unknown
                    ? TravelMode.stationary
                    : state.myTravelMode,
                speedKmh: state.mySpeedKmh ?? 0.0,
                classifierId: ref.read(motionClassifierProvider).classifierId,
              );
        state = state.copyWith(
          myRealFix: quality.effectiveFix,
          myGpsQualityProb: quality.qualityProbability,
          myGpsReliable: quality.isReliable,
          myTravelMode: liveMotion.mode,
          mySpeedKmh: liveMotion.speedKmh,
        );

        final activeViewCircleId = state.selectedCircleId;
        if (activeViewCircleId != null) {
          // Run on-device ML-filtered geofence & deterministic driving rules locally!
          await _evaluateZonesAndTravelRules(
            circleId: activeViewCircleId,
            fix: quality.effectiveFix,
            motion: liveMotion,
            gpsQuality: quality,
            mlBundle: currentBundle,
            mlEnabled: mlEnabled,
          );
        }
        if (!state.isSharingLive) return;

        // Adaptive ML Battery Optimizer (Model #4: battery_optimizer_v1):
        // Combines online-learned degraded-battery drain rate, Safe-Zone sleep,
        // motion speed, and hard SOS/charging overrides.
        final sosActive = ref.read(safetyControllerProvider).isSosActive;
        final nowUtc = DateTime.now().toUtc();
        if (liveMotion.mode == TravelMode.stationary) {
          _stationaryStreak++;
          _stationarySinceUtc ??= nowUtc;
        } else {
          _stationaryStreak = 0;
          _stationarySinceUtc = null;
        }
        final minutesStationary = _stationarySinceUtc == null
            ? 0.0
            : nowUtc.difference(_stationarySinceUtc!).inSeconds / 60.0;
        const geoEval = GeofenceEvaluator();
        final insideSafeZone = state.zones.any(
          (z) => geoEval.isInsideZone(
            z,
            quality.effectiveFix.latitude,
            quality.effectiveFix.longitude,
          ),
        );
        final safetyState = ref.read(safetyControllerProvider);
        final hasActiveTrip = state.activeTrip != null &&
            !state.activeTrip!.hasArrivedDestination;
        final journeyActive = hasActiveTrip ||
            safetyState.circleEvents.any(
              (e) =>
                  e.userId == userId &&
                  e.eventType == 'journey_started' &&
                  !e.isResolved,
            );

        final batteryDecision = _batteryOptimizer.evaluate(
          sosActive: sosActive,
          batteryPercent: _lastKnownBatteryPercent,
          isCharging: _lastKnownIsCharging,
          insideSafeZone: insideSafeZone,
          minutesStationary: minutesStationary,
          speedMps: (liveMotion.speedKmh / 3.6).clamp(0.0, 60.0),
          gpsAccuracyMeters: quality.effectiveFix.accuracyMeters,
          journeyActive: journeyActive,
          nowLocal: DateTime.now(),
          model: currentBundle?.batteryOptimizerModel,
          enableMl: mlEnabled,
        );

        final desiredProfile = batteryDecision.profile;
        if (!sosActive && desiredProfile != _activeProfile) {
          // Wake up immediately when moving; require brief calm confirmation
          // (or degraded/low battery) before stepping down into deeper sleep.
          final steppingDown = desiredProfile.index > _activeProfile.index;
          final allowStepDown = _stationaryStreak >= 2 ||
              batteryDecision.isDegradedBatterySuspected ||
              batteryDecision.shouldSendPreDeathFix;
          if (!steppingDown || allowStepDown) {
            // Hardware SignificantMotion True Zero-GPS Sleep:
            // Only pause GNSS completely when there are NO Safe Zones to monitor
            // (when Safe Zones exist, keep high-accuracy GPS alive so exits always fire!).
            if (desiredProfile == GpsTrackingProfile.deepSleep &&
                state.zones.isEmpty &&
                !journeyActive &&
                !batteryDecision.shouldSendPreDeathFix) {
              final armed = await ref
                  .read(deviceHardwareServiceProvider)
                  .armSignificantMotionWake();
              if (!state.isSharingLive) return;
              if (armed) {
                _gpsSub?.cancel();
                _gpsSub = null;
                _activeProfile = GpsTrackingProfile.deepSleep;
                _isSignificantMotionSleeping = true;
                return;
              }
            }
            _wakeFromSignificantMotionSleep();
            _subscribeGpsStream(
              gps: gps,
              userId: userId,
              profile: desiredProfile,
            );
            if (steppingDown && !batteryDecision.shouldSendPreDeathFix) {
              return;
            }
          }
        }

        // Avoid broadcasting severe GPS teleport glitches over the circle map.
        if (mlEnabled &&
            quality.usedMlModel &&
            !quality.isReliable &&
            quality.qualityProbability < 0.10) {
          return;
        }

        final now = DateTime.now().toUtc();
        if (_lastPublishAt != null &&
            now.difference(_lastPublishAt!).inSeconds <
                _activeProfile.minPublishSeconds) {
          return;
        }

        // Zero-Change Radio Suppressor: when stationary/calm (no SOS or pre-death),
        // skip waking the 4G/5G radio if we moved < 15m, battery changed < 2%,
        // and we already uploaded within the last 5 minutes.
        if (!sosActive &&
            !batteryDecision.shouldSendPreDeathFix &&
            _lastUploadedAtUtc != null &&
            _lastUploadedLat != null &&
            _lastUploadedLng != null) {
          final movedM = geoEval.distanceMeters(
            _lastUploadedLat!,
            _lastUploadedLng!,
            quality.effectiveFix.latitude,
            quality.effectiveFix.longitude,
          );
          final battDelta = (_lastKnownBatteryPercent != null &&
                  _lastUploadedBatteryPercent != null)
              ? (_lastKnownBatteryPercent! - _lastUploadedBatteryPercent!).abs()
              : 0;
          final sinceUploadMin = now.difference(_lastUploadedAtUtc!).inMinutes;
          if (movedM < 15.0 && battDelta < 2 && sinceUploadMin < 2) {
            return;
          }
        }

        if (!state.isSharingLive) return;
        _lastPublishAt = now;
        try {
          // Publish independently encrypted packets to EVERY active synced circle.
          // WebSocket 1-hop push updates all peers directly — no redundant self HTTP GET.
          await _publishFixToAllSyncedCircles(
            userId: userId,
            fix: quality.effectiveFix,
            speedMetersPerSecond: reading.speedMetersPerSecond,
            headingDegrees: reading.headingDegrees,
            travelMode: liveMotion.mode,
            speedKmh: liveMotion.speedKmh,
          );
          _lastUploadedLat = quality.effectiveFix.latitude;
          _lastUploadedLng = quality.effectiveFix.longitude;
          _lastUploadedBatteryPercent = _lastKnownBatteryPercent;
          _lastUploadedAtUtc = now;
        } on ApiException catch (e) {
          state = state.copyWith(errorMessage: e.message);
        }
      },
      onError: (_) async {
        final availability =
            await ref.read(deviceGpsServiceProvider).checkAvailability();
        final gpsUnavailable = availability != LocationAvailability.ready;
        state = state.copyWith(
          availability: availability,
          isSharingLive: gpsUnavailable ? false : state.isSharingLive,
          errorMessage: gpsUnavailable
              ? 'GPS stopped: Android Location or permission was disabled.'
              : 'GPS signal temporarily interrupted.',
        );
      },
      onDone: () async {
        if (!state.isSharingLive || _isSignificantMotionSleeping) return;
        final availability =
            await ref.read(deviceGpsServiceProvider).checkAvailability();
        if (availability != LocationAvailability.ready) {
          state = state.copyWith(
            availability: availability,
            isSharingLive: false,
            errorMessage:
                'GPS sharing paused because Android Location is unavailable.',
          );
        }
      },
    );
  }

  /// Smoothly applies a live encrypted location packet pushed over WebSocket
  /// (1-hop zero-HTTP delivery) across ANY active synced circle.
  Future<void> handleLiveLocationPacket({
    required String circleId,
    required Map<String, dynamic> packetJson,
  }) async {
    final synced = _activeSyncedCircles();
    final isKnownCircle = synced.any((c) => c.id == circleId) ||
        state.selectedCircleId == null ||
        state.selectedCircleId == circleId;
    if (!isKnownCircle) {
      return;
    }
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final decrypted = await ref
        .read(encryptedLocationRepositoryProvider)
        .decryptSinglePacket(
          currentUserId: user.id,
          circleId: circleId,
          packetJson: packetJson,
        );
    if (decrypted == null) return;

    final updated = mergeMemberLocationPacket(
      state.memberLocations,
      decrypted,
    );
    if (identical(updated, state.memberLocations)) return;

    state = state.copyWith(
      selectedCircleId: state.selectedCircleId ?? circleId,
      memberLocations: updated,
      lastSyncedAt: DateTime.now().toUtc(),
      clearError: true,
    );

    if (!decrypted.isCurrentUser) {
      unawaited(_evaluatePeerZones(decrypted));
    }
  }

  /// Removes a member's pin instantly when they stop live GPS sharing
  /// across ANY active synced circle.
  void handleLiveLocationStopped({
    required String circleId,
    required String userId,
  }) {
    final synced = _activeSyncedCircles();
    final isKnownCircle = synced.any((c) => c.id == circleId) ||
        state.selectedCircleId == circleId;
    if (!isKnownCircle) return;
    final remaining = state.memberLocations
        .where((loc) => !(loc.userId == userId && loc.circleId == circleId))
        .toList(growable: false);
    state = state.copyWith(
      memberLocations: remaining,
      lastSyncedAt: DateTime.now().toUtc(),
    );
  }

  /// Immediately publishes the already-acquired `state.myRealFix` to all
  /// synced circles (avoids calling `gps.getCurrentFix()` a second time).
  Future<void> publishCurrentFixNow() async {
    if (!state.isSharingLive) return;
    final user = ref.read(authControllerProvider).user;
    final fix = state.myRealFix;
    if (user == null || fix == null) return;
    _lastPublishAt = DateTime.now().toUtc();
    try {
      await _publishFixToAllSyncedCircles(
        userId: user.id,
        fix: fix,
        travelMode: state.myTravelMode,
        speedKmh: state.mySpeedKmh,
      );
    } catch (_) {
      // Best-effort publish.
    }
  }

  /// Requests an immediate on-demand encrypted GPS update from ONE specific
  /// circle member and also pulls the latest server snapshot immediately.
  Future<LiveLocationPingResult> requestMemberLiveLocation({
    required String circleId,
    required String targetUserId,
  }) async {
    unawaited(refreshMemberLocations());
    try {
      return await ref
          .read(encryptedLocationRepositoryProvider)
          .requestMemberLiveLocation(
            circleId: circleId,
            targetUserId: targetUserId,
          );
    } on ApiException catch (e) {
      return LiveLocationPingResult(
        targetOnline: false,
        targetSharing: false,
        errorMessage: e.message,
      );
    } catch (_) {
      return const LiveLocationPingResult(
        targetOnline: false,
        targetSharing: false,
        errorMessage: 'Could not reach server for live GPS.',
      );
    }
  }

  /// Responds to a targeted `location.ping_requested` WebSocket event by
  /// publishing a fresh AES-256-GCM GPS fix immediately (only if live sharing
  /// is currently enabled by the user).
  Future<void> respondToLiveLocationPing({required String circleId}) async {
    if (!state.isSharingLive) return;
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    RealLocationFix? fix;
    double? speedMps;
    double? heading;
    try {
      final reading = await ref.read(deviceGpsServiceProvider).getCurrentFix();
      fix = reading.fix;
      speedMps = reading.speedMetersPerSecond;
      heading = reading.headingDegrees;
    } catch (_) {
      fix = state.myRealFix;
    }
    if (fix == null) return;

    _lastPublishAt = DateTime.now().toUtc();
    try {
      await _publishFixToAllSyncedCircles(
        userId: user.id,
        fix: fix,
        speedMetersPerSecond: speedMps,
        headingDegrees: heading,
        travelMode: state.myTravelMode,
        speedKmh: state.mySpeedKmh,
      );
    } catch (_) {
      // Best-effort live response.
    }
  }

  /// Decrypts an incoming AES-256-GCM circle alert locally and fires a native
  /// Android notification (zero plaintext alert data ever seen by server).
  Future<void> handleIncomingEncryptedAlert({
    required String circleId,
    required Map<String, dynamic> alertJson,
  }) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final decrypted = await ref
        .read(encryptedZonesRepositoryProvider)
        .decryptAlertPacket(
          currentUserId: user.id,
          circleId: circleId,
          alertJson: alertJson,
        );
    if (decrypted == null) return;

    // Log decrypted alert locally into Drift SQLite audit log.
    await ref.read(safetyRepositoryProvider).logLocalEvent(
          eventType: decrypted.eventType,
          statusCode: decrypted.eventType.contains('exit') ||
                  decrypted.eventType.contains('driving')
              ? 'attention'
              : 'safe',
          detail: '${decrypted.title}: ${decrypted.body}',
          createdAt: decrypted.createdAt,
        );

    final synced = _activeSyncedCircles();
    final isRelevantCircle = state.selectedCircleId == circleId ||
        synced.any((c) => c.id == circleId);
    if (isRelevantCircle) {
      final updatedAlerts = [
        decrypted,
        for (final existing in state.recentAlerts)
          if (existing.id != decrypted.id) existing,
      ].take(30).toList(growable: false);
      state = state.copyWith(recentAlerts: updatedAlerts);
    }

    // Trigger native Android notification strictly AFTER local decryption,
    // deduplicating against Guardian-side peer zone alerts in a 3-min window.
    if (decrypted.senderUserId != user.id) {
      final nowUtc = DateTime.now().toUtc();
      final direction = _zoneAlertDirection(decrypted.eventType);
      if (direction != null &&
          decrypted.zoneName != null &&
          decrypted.zoneName!.trim().isNotEmpty) {
        if (_isDuplicateZoneAlert(
          decrypted.senderUserId,
          decrypted.zoneName!,
          direction,
          nowUtc,
        )) {
          return;
        }
        _markZoneAlertNotified(
          decrypted.senderUserId,
          decrypted.zoneName!,
          direction,
          nowUtc,
        );
      }
      await ref.read(localNotificationServiceProvider).showDecryptedSafetyAlert(
            title: decrypted.title,
            body: decrypted.body,
            dedupKey: 'alert:${decrypted.id}',
            routePayload: '/maps',
          );
    }
  }

  String? _zoneAlertDirection(String eventType) {
    if (eventType == 'zone_exited' || eventType == 'trip_departed') {
      return 'exit';
    }
    if (eventType == 'zone_entered' || eventType == 'trip_arrived') {
      return 'enter';
    }
    return null;
  }

  String _zoneAlertDedupKey(String userId, String zoneName, String direction) =>
      '${userId.toLowerCase()}:${zoneName.trim().toLowerCase()}:$direction';

  bool _isDuplicateZoneAlert(
    String userId,
    String zoneName,
    String direction,
    DateTime nowUtc,
  ) {
    final key = _zoneAlertDedupKey(userId, zoneName, direction);
    final lastAt = _recentZoneAlertSentAt[key];
    return lastAt != null &&
        nowUtc.difference(lastAt) < const Duration(minutes: 3);
  }

  void _markZoneAlertNotified(
    String userId,
    String zoneName,
    String direction,
    DateTime nowUtc,
  ) {
    final key = _zoneAlertDedupKey(userId, zoneName, direction);
    _recentZoneAlertSentAt[key] = nowUtc;
  }

  /// Seeds inside/outside baselines for currently visible peers so newly loaded
  /// or newly drawn zones never fire a false alert for someone already outside.
  void _seedPeerZoneBaselines({SafeZoneDefinition? onlyZone}) {
    final targetZones = onlyZone != null ? [onlyZone] : state.zones;
    if (targetZones.isEmpty || state.memberLocations.isEmpty) return;

    final nowUtc = DateTime.now().toUtc();
    for (final loc in state.memberLocations) {
      if (loc.isCurrentUser) continue;
      if (loc.accuracyMeters > 35.0) continue;
      if (nowUtc.difference(loc.capturedAt.toUtc()).inMinutes > 5) continue;

      final matchingZones =
          targetZones.where((z) => z.circleId == loc.circleId).toList();
      if (matchingZones.isEmpty) continue;

      final tracker = _peerZoneTrackers.putIfAbsent(
        loc.userId,
        () => GeofenceTransitionTracker(
          evaluator: ref.read(geofenceEvaluatorProvider),
          maxAcceptableAccuracyMeters: 35.0,
          requiredConsecutiveSamples: 2,
          transitionCooldown: const Duration(minutes: 3),
        ),
      );
      final fix = RealLocationFix(
        latitude: loc.latitude,
        longitude: loc.longitude,
        accuracyMeters: loc.accuracyMeters,
        capturedAt: loc.capturedAt,
      );
      for (final z in matchingZones) {
        tracker.seedBaseline(z, fix);
      }
      _lastEvaluatedPeerFixAt.putIfAbsent(
        loc.userId,
        () => loc.capturedAt.toUtc(),
      );
    }
  }

  /// Guardian-side peer Safe Zone monitor: evaluates incoming decrypted peer
  /// fixes against all Safe Zones in that peer's circle with strict false-alarm
  /// guards (freshness <= 3 min, accuracy <= 35m, 2 consecutive opposite-side
  /// fixes, Model 2 ML verification, and 3-minute deduplication).
  Future<void> _evaluatePeerZones(DecryptedMemberLocation loc) async {
    if (loc.isCurrentUser || loc.isOfflineSmsPin || state.zones.isEmpty) return;

    final nowUtc = DateTime.now().toUtc();
    final fixUtc = loc.capturedAt.toUtc();
    final serverUtc = loc.serverUpdatedAt.toUtc();
    if (loc.accuracyMeters > 35.0) return;
    // QP-ADV-029: Gate freshness by server receipt time so minor peer clock
    // skew never drops live fixes in Guardian-side zone monitoring.
    if (nowUtc.difference(serverUtc).inMinutes > 3) return;

    // Never double-count the exact same peer GPS packet across periodic polls.
    final lastEvaluated = _lastEvaluatedPeerFixAt[loc.userId];
    if (lastEvaluated != null && !fixUtc.isAfter(lastEvaluated)) {
      return;
    }
    _lastEvaluatedPeerFixAt[loc.userId] = fixUtc;

    final circleZones =
        state.zones.where((z) => z.circleId == loc.circleId).toList();
    if (circleZones.isEmpty) return;

    final tracker = _peerZoneTrackers.putIfAbsent(
      loc.userId,
      () => GeofenceTransitionTracker(
        evaluator: ref.read(geofenceEvaluatorProvider),
        maxAcceptableAccuracyMeters: 35.0,
        requiredConsecutiveSamples: 2,
        transitionCooldown: const Duration(minutes: 3),
      ),
    );

    final fix = RealLocationFix(
      latitude: loc.latitude,
      longitude: loc.longitude,
      accuracyMeters: loc.accuracyMeters,
      capturedAt: loc.capturedAt,
    );

    // Conservative accuracy-derived quality proxy for peer fixes.
    final peerGpsQuality = loc.accuracyMeters <= 15.0
        ? 0.90
        : (loc.accuracyMeters <= 22.0 ? 0.78 : 0.55);

    final mlEnabled = _isSmartLocationMlEnabled;
    final mlBundle = mlEnabled ? await _loadMlBundleSafely() : null;
    final mlGeofenceActive =
        mlEnabled && mlBundle?.geofenceFilterModel != null;

    final firstName = loc.fullName.trim().split(RegExp(r'\s+')).first;

    for (final zone in circleZones) {
      final transition = tracker.evaluateFix(
        zone,
        fix,
        nowUtc: nowUtc,
        gpsQualityProb: peerGpsQuality,
        speedMps: (loc.speedKmh ?? 0.0) / 3.6,
        geofenceFilterModel: mlBundle?.geofenceFilterModel,
        enableMlFilter: mlGeofenceActive,
      );
      if (transition == GeofenceTransition.none) continue;

      final isExit = transition == GeofenceTransition.exited;
      if (isExit && !zone.notifyOnExit) continue;
      if (!isExit && !zone.notifyOnEnter) continue;

      final direction = isExit ? 'exit' : 'enter';
      if (_isDuplicateZoneAlert(loc.userId, zone.name, direction, nowUtc)) {
        continue;
      }
      _markZoneAlertNotified(loc.userId, zone.name, direction, nowUtc);

      final eventType = isExit ? 'zone_exited' : 'zone_entered';
      final title =
          isExit ? '$firstName left ${zone.name}' : '$firstName arrived at ${zone.name}';
      final body = isExit
          ? '${loc.fullName} exited the ${zone.name} boundary (${loc.travelMode.label}).'
          : '${loc.fullName} entered the ${zone.name} safe zone.';

      final localAlert = DecryptedCircleAlert(
        id: 'peer-zone:${loc.userId}:${zone.id}:${nowUtc.millisecondsSinceEpoch}',
        circleId: loc.circleId,
        senderUserId: loc.userId,
        senderFullName: loc.fullName,
        eventType: eventType,
        title: title,
        body: body,
        zoneName: zone.name,
        travelMode: loc.travelMode,
        speedKmh: loc.speedKmh,
        createdAt: nowUtc,
      );

      state = state.copyWith(
        recentAlerts: [
          localAlert,
          ...state.recentAlerts,
        ].take(30).toList(growable: false),
      );

      unawaited(
        ref.read(safetyRepositoryProvider).logLocalEvent(
              eventType: eventType,
              statusCode: isExit ? 'attention' : 'safe',
              detail: '$title: $body',
              createdAt: nowUtc,
            ),
      );

      await ref.read(localNotificationServiceProvider).showDecryptedSafetyAlert(
            title: title,
            body: body,
            // QP-ADV-008: Unique per-transition dedupKey so repeat crossings
            // later in the session are never permanently silenced.
            dedupKey: localAlert.id,
            routePayload: '/maps',
          );
    }
  }

  Future<void> stopLiveSharing({bool persistPreference = true}) async {
    _stopTimersAndStreams();
    final user = ref.read(authControllerProvider).user;
    if (persistPreference && user != null) {
      unawaited(
        ref.read(secureStorageProvider).writeLiveSharingEnabled(user.id, false),
      );
    }

    final syncedCircles = _activeSyncedCircles();
    final circleIdsToClear = <String>{
      if (state.selectedCircleId != null) state.selectedCircleId!,
      ...syncedCircles.map((c) => c.id),
    };
    state = state.copyWith(
      isBusy: true,
      isSharingLive: false,
      myTravelMode: TravelMode.unknown,
      clearMySpeed: true,
      clearError: true,
    );

    final repo = ref.read(encryptedLocationRepositoryProvider);
    for (final cid in circleIdsToClear) {
      try {
        await repo.stopSharingLocation(circleId: cid);
      } on ApiException catch (e) {
        state = state.copyWith(errorMessage: e.message);
      }
    }

    state = state.copyWith(
      isBusy: false,
      clearMyGpsQuality: true,
    );
    await refreshMemberLocations();
  }

  List<SafetyCircleSummary> _activeSyncedCircles() {
    final circles = ref.read(circlesListControllerProvider).valueOrNull ?? [];
    return circles
        .where((c) => c.isActive && c.keyStatus == CircleKeyStatus.synced)
        .toList(growable: false);
  }

  Future<void> _publishFixToAllSyncedCircles({
    required String userId,
    required RealLocationFix fix,
    double? speedMetersPerSecond,
    double? headingDegrees,
    TravelMode? travelMode,
    double? speedKmh,
  }) async {
    final synced = _activeSyncedCircles();
    if (synced.isEmpty) return;
    final repo = ref.read(encryptedLocationRepositoryProvider);
    int? batteryPercent;
    try {
      final batt = await ref.read(deviceHardwareServiceProvider).getBatteryInfo();
      batteryPercent = batt.percent;
      _lastKnownBatteryPercent = batt.percent;
      _lastKnownIsCharging = batt.isCharging;
      _batteryOptimizer.recordBatterySample(
        batteryPercent: batt.percent,
        isCharging: batt.isCharging,
        nowUtc: DateTime.now().toUtc(),
      );
    } catch (_) {}
    ApiException? lastError;
    for (final circle in synced) {
      try {
        await repo.publishEncryptedLocation(
          userId: userId,
          circleId: circle.id,
          keyVersion: circle.keyVersion,
          fix: fix,
          speedMetersPerSecond: speedMetersPerSecond,
          headingDegrees: headingDegrees,
          travelMode: travelMode ?? TravelMode.unknown,
          speedKmh: speedKmh,
          batteryPercent: batteryPercent,
        );
      } on ApiException catch (e) {
        lastError = e;
      } catch (_) {
        // Continue publishing to other isolated circles even if one fails.
      }
    }
    if (lastError != null && synced.length == 1) {
      throw lastError;
    }
  }

  bool get _isSmartLocationMlEnabled =>
      ref.read(appPreferencesProvider).smartLocationMlEnabled;

  Future<OnDeviceMlBundle?> _loadMlBundleSafely() async {
    try {
      return await ref.read(onDeviceMlBundleProvider.future);
    } catch (_) {
      return null;
    }
  }

  MotionClassification _classifyReading(GpsFixReading reading) {
    final classifier = ref.read(motionClassifierProvider);
    final result = classifier.classify(
      currentFix: reading.fix,
      previousFix: _previousFix,
      reportedSpeedMps: reading.speedMetersPerSecond,
      recentSpeedsMps: _recentSpeedsMps,
    );
    _previousFix = reading.fix;
    _recentSpeedsMps.add(result.speedKmh / 3.6);
    if (_recentSpeedsMps.length > 5) {
      _recentSpeedsMps.removeAt(0);
    }
    return result;
  }

  void _seedZoneBaselines(RealLocationFix fix) {
    for (final zone in state.zones) {
      _geofenceTracker.seedBaseline(zone, fix);
    }
  }

  Future<void> _evaluateZonesAndTravelRules({
    required String circleId,
    required RealLocationFix fix,
    required MotionClassification motion,
    required GpsQualityAssessment gpsQuality,
    OnDeviceMlBundle? mlBundle,
    bool mlEnabled = true,
  }) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final mlGeofenceActive =
        mlEnabled && mlBundle?.geofenceFilterModel != null;

    // 1. Driving detection alert (once per session when crossing driving threshold
    //    on a reliable, non-mocked fix <= 65m accuracy).
    if (fix.accuracyMeters <= 65.0 &&
        gpsQuality.isReliable &&
        !gpsQuality.isMocked &&
        motion.mode == TravelMode.driving &&
        !_drivingAlertSentThisSession) {
      _drivingAlertSentThisSession = true;
      await _publishEncryptedCircleAlert(
        circleId: circleId,
        eventType: 'driving_started',
        title: '${user.firstName} may be Driving',
        body:
            '${user.fullName} appears to be moving at vehicle speed (~${motion.speedKmh.round()} km/h, GPS estimate).',
        travelMode: motion.mode,
        speedKmh: motion.speedKmh,
      );
    }

    // In deterministic mode, reject poor-accuracy fixes (>65m) upfront.
    // In ML mode, Model 2 evaluates fixes up to 150m using gps_quality_prob.
    if (!mlGeofenceActive && fix.accuracyMeters > 65.0) {
      return;
    }

    // 2. Drawn Safe Zone boundary Exit / Enter transitions + Trip Milestones
    //    with consecutive-fix debounce, cooldown, and optional on-device
    //    LightGBM false-alert filtering (plus mandatory deterministic safety override).
    for (final zone in state.zones) {
      final transition = _geofenceTracker.evaluateFix(
        zone,
        fix,
        gpsQualityProb: gpsQuality.qualityProbability,
        speedMps: motion.speedKmh / 3.6,
        geofenceFilterModel: mlBundle?.geofenceFilterModel,
        enableMlFilter: mlGeofenceActive,
      );
      if (transition == GeofenceTransition.none) continue;

      // Crossed Inside -> Outside (Departed Safe Zone)
      if (transition == GeofenceTransition.exited) {
        final trip = state.activeTrip;
        if (trip != null &&
            trip.originZoneId == zone.id &&
            !trip.hasDepartedOrigin) {
          final departedTrip = trip.copyWith(
            hasDepartedOrigin: true,
            departedAt: DateTime.now().toUtc(),
          );
          state = state.copyWith(activeTrip: departedTrip);
          unawaited(
            ref.read(secureStorageProvider).writeActiveMonitoredTripJson(
                  user.id,
                  jsonEncode(departedTrip.toJson()),
                ),
          );
          await _publishEncryptedCircleAlert(
            circleId: zone.circleId,
            eventType: 'trip_departed',
            title: '${user.firstName} left ${zone.name}',
            body:
                '${user.fullName} departed ${zone.name} heading toward ${trip.destinationZoneName} (${motion.mode.label}).',
            zoneName: zone.name,
            travelMode: motion.mode,
            speedKmh: motion.speedKmh,
          );
        } else if (zone.notifyOnExit) {
          await _publishEncryptedCircleAlert(
            circleId: zone.circleId,
            eventType: 'zone_exited',
            title: '${user.firstName} left ${zone.name}',
            body:
                '${user.fullName} exited the ${zone.name} boundary (${motion.mode.label}).',
            zoneName: zone.name,
            travelMode: motion.mode,
            speedKmh: motion.speedKmh,
          );
        }
      }

      // Crossed Outside -> Inside (Arrived at Safe Zone)
      if (transition == GeofenceTransition.entered) {
        final trip = state.activeTrip;
        if (trip != null &&
            trip.destinationZoneId == zone.id &&
            !trip.hasArrivedDestination) {
          final arrivedTrip = trip.copyWith(
            hasArrivedDestination: true,
            arrivedAt: DateTime.now().toUtc(),
          );
          state = state.copyWith(activeTrip: arrivedTrip);
          unawaited(
            ref
                .read(secureStorageProvider)
                .deleteActiveMonitoredTripJson(user.id),
          );
          await _publishEncryptedCircleAlert(
            circleId: zone.circleId,
            eventType: 'trip_arrived',
            title: '${user.firstName} reached ${zone.name}',
            body:
                '${user.fullName} safely arrived at destination ${zone.name} from ${trip.originZoneName}.',
            zoneName: zone.name,
            travelMode: motion.mode,
            speedKmh: motion.speedKmh,
          );
        } else if (zone.notifyOnEnter) {
          await _publishEncryptedCircleAlert(
            circleId: zone.circleId,
            eventType: 'zone_entered',
            title: '${user.firstName} arrived at ${zone.name}',
            body: '${user.fullName} entered the ${zone.name} safe zone.',
            zoneName: zone.name,
            travelMode: motion.mode,
            speedKmh: motion.speedKmh,
          );
        }
      }
    }
  }

  Future<void> _publishEncryptedCircleAlert({
    required String circleId,
    required String eventType,
    required String title,
    required String body,
    String? zoneName,
    TravelMode? travelMode,
    double? speedKmh,
  }) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    try {
      await ref.read(encryptedZonesRepositoryProvider).publishEncryptedAlert(
            senderUserId: user.id,
            circleId: circleId,
            keyVersion: _selectedCircleKeyVersion(circleId),
            eventType: eventType,
            title: title,
            body: body,
            zoneName: zoneName,
            travelMode: travelMode ?? TravelMode.unknown,
            speedKmh: speedKmh,
          );
    } catch (_) {
      // Non-fatal: local audit log still records events on-device.
    }
  }

  int _selectedCircleKeyVersion(String circleId) {
    final circles = ref.read(circlesListControllerProvider).valueOrNull ?? [];
    return circles.where((c) => c.id == circleId).firstOrNull?.keyVersion ?? 1;
  }
}

/// Pure SP-001 helper: merges an incoming decrypted location fix while rejecting
/// stale out-of-order packets whose `capturedAt` is older than the currently
/// displayed fix for the same member.
List<DecryptedMemberLocation> mergeMemberLocationPacket(
  List<DecryptedMemberLocation> current,
  DecryptedMemberLocation incoming,
) {
  final existingForUser =
      current.where((loc) => loc.userId == incoming.userId).firstOrNull;
  if (existingForUser != null &&
      incoming.capturedAt.toUtc().isBefore(existingForUser.capturedAt.toUtc())) {
    return current;
  }

  return [
    for (final existing in current)
      if (existing.userId != incoming.userId) existing,
    incoming,
  ]..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
}

final encryptedMapControllerProvider =
    NotifierProvider<EncryptedMapController, EncryptedMapState>(
  EncryptedMapController.new,
);
