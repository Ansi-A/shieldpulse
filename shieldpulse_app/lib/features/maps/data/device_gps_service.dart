import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../safety/domain/safety_decision_engine.dart';
import '../domain/encrypted_location_models.dart';

/// Adaptive GNSS sampling profiles balancing real-time smoothness and battery.
enum GpsTrackingProfile {
  /// Emergency SOS active: ultra-fast 3s / 2m high-accuracy tracking.
  sos(
    interval: Duration(seconds: 3),
    distanceFilterMeters: 2,
    minPublishSeconds: 3,
    accuracy: LocationAccuracy.high,
  ),

  /// Walking / Cycling / Driving: responsive 8s / 12m high-accuracy tracking.
  moving(
    interval: Duration(seconds: 8),
    distanceFilterMeters: 12,
    minPublishSeconds: 8,
    accuracy: LocationAccuracy.high,
  ),

  /// Stationary: high-accuracy GPS with relaxed 60s / 20m interval
  /// (saves battery via interval + Zero-Change Radio Suppressor without ever
  /// dropping to 300-500m cell-tower fixes!).
  stationary(
    interval: Duration(seconds: 60),
    distanceFilterMeters: 20,
    minPublishSeconds: 45,
    accuracy: LocationAccuracy.high,
  ),

  /// Degraded-battery or low-power shield: high-accuracy 120s / 35m interval
  /// (never degrades to coarse cell-tower accuracy).
  ultraEco(
    interval: Duration(seconds: 120),
    distanceFilterMeters: 35,
    minPublishSeconds: 90,
    accuracy: LocationAccuracy.high,
  ),

  /// Safe-Zone / Overnight Deep Sleep: high-accuracy 180s / 50m interval.
  deepSleep(
    interval: Duration(seconds: 180),
    distanceFilterMeters: 50,
    minPublishSeconds: 150,
    accuracy: LocationAccuracy.high,
  );

  const GpsTrackingProfile({
    required this.interval,
    required this.distanceFilterMeters,
    required this.minPublishSeconds,
    required this.accuracy,
  });

  final Duration interval;
  final int distanceFilterMeters;
  final int minPublishSeconds;
  final LocationAccuracy accuracy;
}

/// Real device GPS fix + motion telemetry from Android GNSS/FusedLocation.
class GpsFixReading {
  const GpsFixReading({
    required this.fix,
    this.speedMetersPerSecond,
    this.speedAccuracyMetersPerSecond,
    this.headingDegrees,
    this.isMocked = false,
  });

  final RealLocationFix fix;
  final double? speedMetersPerSecond;
  final double? speedAccuracyMetersPerSecond;
  final double? headingDegrees;
  final bool isMocked;
}

/// Wrapper over Android/device GNSS via `geolocator`.
///
/// Strictly adheres to ShieldPulse Core rule #1: NEVER fabricates fake/default
/// GPS coordinates.
class DeviceGpsService {
  Future<LocationAvailability> checkAvailability() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationAvailability.serviceDisabled;
    }

    final permission = await Geolocator.checkPermission();
    return _mapPermission(permission);
  }

  Future<LocationAvailability> requestPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationAvailability.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return _mapPermission(permission);
  }

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<GpsFixReading> getCurrentFix() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      return _toReading(pos);
    } catch (_) {
      // SP-010: Indoor fallback to medium-accuracy real GNSS/FusedLocation,
      // then recent (<5m) OS last-known real fix. NEVER fabricates coordinates.
      try {
        final medium = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 8),
          ),
        );
        return _toReading(medium);
      } catch (_) {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          final age = DateTime.now().toUtc().difference(lastKnown.timestamp.toUtc());
          if (age.inMinutes < 5) {
            return _toReading(lastKnown);
          }
        }
        rethrow;
      }
    }
  }

  Stream<GpsFixReading> positionStream({
    GpsTrackingProfile profile = GpsTrackingProfile.moving,
  }) {
    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: profile.accuracy,
        distanceFilter: profile.distanceFilterMeters,
        intervalDuration: profile.interval,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'ShieldPulse Core • Live Protection Active',
          notificationText:
              'Encrypting real GPS & monitoring Safe Zones in the background.',
          enableWakeLock: false,
          setOngoing: true,
        ),
      ),
    ).map(_toReading);
  }

  LocationAvailability _mapPermission(LocationPermission permission) {
    return switch (permission) {
      LocationPermission.always ||
      LocationPermission.whileInUse =>
        LocationAvailability.ready,
      LocationPermission.deniedForever =>
        LocationAvailability.permissionDeniedForever,
      LocationPermission.denied ||
      LocationPermission.unableToDetermine =>
        LocationAvailability.permissionDenied,
    };
  }

  GpsFixReading _toReading(Position pos) {
    return GpsFixReading(
      fix: RealLocationFix(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        capturedAt: pos.timestamp.toUtc(),
      ),
      speedMetersPerSecond: pos.speed >= 0 ? pos.speed : null,
      speedAccuracyMetersPerSecond:
          pos.speedAccuracy >= 0 ? pos.speedAccuracy : null,
      headingDegrees: pos.heading >= 0 ? pos.heading : null,
      isMocked: pos.isMocked,
    );
  }
}

final deviceGpsServiceProvider = Provider<DeviceGpsService>(
  (ref) => DeviceGpsService(),
);
