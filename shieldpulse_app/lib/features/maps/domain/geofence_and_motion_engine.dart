import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../safety/domain/safety_decision_engine.dart';
import 'ml/geofence_ml_filter.dart';
import 'ml/lgbm_tree_model.dart';
import 'safe_zone_models.dart';

/// Deterministic geometric geofence evaluator (Circle Haversine + Polygon ray-casting).
///
/// Zero ML/AI: runs 100% locally on-device using decrypted [SafeZoneDefinition]s
/// and real GNSS fixes.
class GeofenceEvaluator {
  const GeofenceEvaluator({this.circleExitHysteresisMeters = 12.0});

  static const double _earthRadiusMeters = 6371000.0;
  final double circleExitHysteresisMeters;

  /// Great-circle Haversine distance in meters between two WGS84 coordinates.
  double distanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final dLat = _toRadians(lat2 - lat1);
    final dLng = _toRadians(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRadians(lat1)) *
            math.cos(_toRadians(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return _earthRadiusMeters * c;
  }

  /// Jordan-curve ray-casting test for custom user-drawn map polygons.
  bool isPointInPolygon(
    double latitude,
    double longitude,
    List<SafeZonePoint> vertices,
  ) {
    if (vertices.length < 3) return false;

    bool inside = false;
    for (int i = 0, j = vertices.length - 1; i < vertices.length; j = i++) {
      final yi = vertices[i].latitude;
      final xi = vertices[i].longitude;
      final yj = vertices[j].latitude;
      final xj = vertices[j].longitude;

      final intersects = ((yi > latitude) != (yj > latitude)) &&
          (longitude <
              (xj - xi) * (latitude - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                  xi);
      if (intersects) {
        inside = !inside;
      }
    }
    return inside;
  }

  /// Evaluates whether `(latitude, longitude)` is inside [zone].
  ///
  /// When [wasInside] is true for circle zones, adds a small outer hysteresis
  /// buffer so minor GPS drift on a boundary doesn't spam exit/enter alerts.
  bool isInsideZone(
    SafeZoneDefinition zone,
    double latitude,
    double longitude, {
    bool wasInside = false,
  }) {
    if (zone.shapeType == ZoneShapeType.polygon) {
      if (isPointInPolygon(latitude, longitude, zone.polygonPoints)) {
        return true;
      }
      // QP-ADV-041: Apply edge-distance hysteresis to polygons when already inside.
      if (wasInside && zone.polygonPoints.length >= 3) {
        return signedDistanceToZoneEdgeMeters(zone, latitude, longitude) >=
            -circleExitHysteresisMeters;
      }
      return false;
    }

    if (zone.centerLatitude == null ||
        zone.centerLongitude == null ||
        zone.radiusMeters == null) {
      return false;
    }

    final dist = distanceMeters(
      latitude,
      longitude,
      zone.centerLatitude!,
      zone.centerLongitude!,
    );
    final effectiveRadius = wasInside
        ? zone.radiusMeters! + circleExitHysteresisMeters
        : zone.radiusMeters!;
    return dist <= effectiveRadius;
  }

  /// Exact signed distance in meters from `(latitude, longitude)` to [zone]'s
  /// boundary:
  /// - `> 0`: strictly inside the zone (distance to nearest edge).
  /// - `== 0`: on the boundary.
  /// - `< 0`: outside the zone (negative distance to nearest edge).
  double signedDistanceToZoneEdgeMeters(
    SafeZoneDefinition zone,
    double latitude,
    double longitude,
  ) {
    if (zone.shapeType == ZoneShapeType.circle) {
      if (zone.centerLatitude == null ||
          zone.centerLongitude == null ||
          zone.radiusMeters == null) {
        return 0.0;
      }
      final distToCenter = distanceMeters(
        latitude,
        longitude,
        zone.centerLatitude!,
        zone.centerLongitude!,
      );
      return zone.radiusMeters! - distToCenter;
    }

    final vertices = zone.polygonPoints;
    if (vertices.length < 3) return 0.0;

    final inside = isPointInPolygon(latitude, longitude, vertices);
    final cosLat = math.cos(_toRadians(latitude)).clamp(0.01, 1.0);
    const metersPerDegLat = 111320.0;
    final metersPerDegLng = metersPerDegLat * cosLat;

    double minDistSq = double.infinity;
    for (int i = 0, j = vertices.length - 1; i < vertices.length; j = i++) {
      final ax = (vertices[j].longitude - longitude) * metersPerDegLng;
      final ay = (vertices[j].latitude - latitude) * metersPerDegLat;
      final bx = (vertices[i].longitude - longitude) * metersPerDegLng;
      final by = (vertices[i].latitude - latitude) * metersPerDegLat;

      final dx = bx - ax;
      final dy = by - ay;
      final lenSq = dx * dx + dy * dy;
      final double t = lenSq <= 1e-12
          ? 0.0
          : (-(ax * dx + ay * dy) / lenSq).clamp(0.0, 1.0);
      final projX = ax + t * dx;
      final projY = ay + t * dy;
      final distSq = projX * projX + projY * projY;
      if (distSq < minDistSq) {
        minDistSq = distSq;
      }
    }

    final minDist = minDistSq.isFinite ? math.sqrt(minDistSq) : 0.0;
    return inside ? minDist : -minDist;
  }

  /// Approximate surface area of [zone] in square meters.
  double zoneAreaSquareMeters(SafeZoneDefinition zone) {
    if (zone.shapeType == ZoneShapeType.circle) {
      final r = (zone.radiusMeters ?? 0.0).clamp(0.0, 1e6);
      return math.pi * r * r;
    }
    final vertices = zone.polygonPoints;
    if (vertices.length < 3) return 0.0;

    double refLat = 0.0;
    double refLng = 0.0;
    for (final v in vertices) {
      refLat += v.latitude;
      refLng += v.longitude;
    }
    refLat /= vertices.length;
    refLng /= vertices.length;

    const metersPerDegLat = 111320.0;
    final metersPerDegLng =
        metersPerDegLat * math.cos(_toRadians(refLat)).clamp(0.01, 1.0);

    double twiceArea = 0.0;
    for (int i = 0, j = vertices.length - 1; i < vertices.length; j = i++) {
      final xj = (vertices[j].longitude - refLng) * metersPerDegLng;
      final yj = (vertices[j].latitude - refLat) * metersPerDegLat;
      final xi = (vertices[i].longitude - refLng) * metersPerDegLng;
      final yi = (vertices[i].latitude - refLat) * metersPerDegLat;
      twiceArea += (xj * yi) - (xi * yj);
    }
    return twiceArea.abs() * 0.5;
  }

  double _toRadians(double degrees) => degrees * math.pi / 180.0;
}

/// Confirmed geofence boundary transition after accuracy gating, consecutive-fix
/// debounce, and cooldown filtering (SP-010).
enum GeofenceTransition {
  none,
  entered,
  exited,
}

/// Stateful per-zone debounce & cooldown tracker preventing GPS boundary jitter
/// from spamming repeated exit/arrival alerts on polygons or circles (SP-010).
class GeofenceTransitionTracker {
  GeofenceTransitionTracker({
    GeofenceEvaluator? evaluator,
    this.maxAcceptableAccuracyMeters = 65.0,
    this.requiredConsecutiveSamples = 2,
    this.transitionCooldown = const Duration(seconds: 60),
  })  : _geo = evaluator ?? const GeofenceEvaluator(),
        _mlFilter = GeofenceMlFilter(
          evaluator: evaluator ?? const GeofenceEvaluator(),
        );

  final GeofenceEvaluator _geo;
  final GeofenceMlFilter _mlFilter;
  final double maxAcceptableAccuracyMeters;
  final int requiredConsecutiveSamples;
  final Duration transitionCooldown;

  final Map<String, bool> _confirmedInside = {};
  final Map<String, bool> _candidateInside = {};
  final Map<String, int> _candidateCount = {};
  final Map<String, DateTime> _candidateFirstAt = {};
  final Map<String, DateTime> _candidatePrevAt = {};
  final Map<String, double> _candidatePrevAbsDist = {};
  final Map<String, DateTime> _lastTransitionAt = {};
  final Map<String, GeofenceMlDecision> _lastDecisions = {};

  GeofenceMlDecision? lastDecisionForZone(String zoneId) =>
      _lastDecisions[zoneId];

  void clear() {
    _confirmedInside.clear();
    _candidateInside.clear();
    _candidateCount.clear();
    _candidateFirstAt.clear();
    _candidatePrevAt.clear();
    _candidatePrevAbsDist.clear();
    _lastTransitionAt.clear();
    _lastDecisions.clear();
  }

  void removeZone(String zoneId) {
    _confirmedInside.remove(zoneId);
    _candidateInside.remove(zoneId);
    _candidateCount.remove(zoneId);
    _candidateFirstAt.remove(zoneId);
    _candidatePrevAt.remove(zoneId);
    _candidatePrevAbsDist.remove(zoneId);
    _lastTransitionAt.remove(zoneId);
    _lastDecisions.remove(zoneId);
  }

  void _clearCandidate(String zoneId) {
    _candidateInside.remove(zoneId);
    _candidateCount.remove(zoneId);
    _candidateFirstAt.remove(zoneId);
    _candidatePrevAt.remove(zoneId);
    _candidatePrevAbsDist.remove(zoneId);
  }

  void seedBaseline(SafeZoneDefinition zone, RealLocationFix fix) {
    if (fix.accuracyMeters > maxAcceptableAccuracyMeters) return;
    _confirmedInside[zone.id] = _geo.isInsideZone(
      zone,
      fix.latitude,
      fix.longitude,
    );
    _clearCandidate(zone.id);
  }

  GeofenceTransition evaluateFix(
    SafeZoneDefinition zone,
    RealLocationFix fix, {
    DateTime? nowUtc,
    double? gpsQualityProb,
    double? speedMps,
    LgbmTreeModel? geofenceFilterModel,
    bool enableMlFilter = false,
  }) {
    final mlActive = enableMlFilter && geofenceFilterModel != null;
    final maxAllowedAcc = mlActive ? 150.0 : maxAcceptableAccuracyMeters;

    // Reject low-accuracy fixes (e.g. cell-tower jumps) from triggering alerts.
    if (fix.accuracyMeters > maxAllowedAcc) {
      return GeofenceTransition.none;
    }

    final previousConfirmed = _confirmedInside[zone.id];
    final measuredInside = _geo.isInsideZone(
      zone,
      fix.latitude,
      fix.longitude,
      wasInside: previousConfirmed ?? false,
    );

    if (previousConfirmed == null) {
      if (fix.accuracyMeters <= maxAcceptableAccuracyMeters) {
        _confirmedInside[zone.id] = measuredInside;
      }
      return GeofenceTransition.none;
    }

    if (measuredInside == previousConfirmed) {
      _clearCandidate(zone.id);
      return GeofenceTransition.none;
    }

    final now = (nowUtc ?? fix.capturedAt).toUtc();
    final signedDist = _geo.signedDistanceToZoneEdgeMeters(
      zone,
      fix.latitude,
      fix.longitude,
    );
    final absDist = signedDist.abs();

    double radialVelocityMps = 0.0;
    if (_candidateInside[zone.id] == measuredInside) {
      _candidateCount[zone.id] = (_candidateCount[zone.id] ?? 0) + 1;
      final prevAt = _candidatePrevAt[zone.id];
      final prevAbsDist = _candidatePrevAbsDist[zone.id];
      if (prevAt != null && prevAbsDist != null) {
        final dtS = now.difference(prevAt).inMilliseconds / 1000.0;
        if (dtS >= 0.5) {
          radialVelocityMps = (absDist - prevAbsDist) / dtS;
        }
      }
    } else {
      _candidateInside[zone.id] = measuredInside;
      _candidateCount[zone.id] = 1;
      _candidateFirstAt[zone.id] = now;
    }
    _candidatePrevAt[zone.id] = now;
    _candidatePrevAbsDist[zone.id] = absDist;

    final candidateCount = _candidateCount[zone.id] ?? 0;
    if (candidateCount < requiredConsecutiveSamples) {
      return GeofenceTransition.none;
    }

    final lastAt = _lastTransitionAt[zone.id];
    if (lastAt != null && now.difference(lastAt) < transitionCooldown) {
      return GeofenceTransition.none;
    }

    if (mlActive) {
      final firstAt = _candidateFirstAt[zone.id] ?? now;
      final timeOnOppositeS =
          math.max(0.0, now.difference(firstAt).inMilliseconds / 1000.0);
      final decision = _mlFilter.evaluateCandidate(
        zone: zone,
        signedDistToEdgeMeters: signedDist,
        accuracyMeters: fix.accuracyMeters,
        gpsQualityProb: gpsQualityProb ?? 0.5,
        consecutiveOppositeCount: candidateCount,
        timeOnOppositeSeconds: timeOnOppositeS,
        radialVelocityMps: radialVelocityMps,
        speedMps: speedMps ?? 0.0,
        model: geofenceFilterModel,
        enableMl: true,
      );
      _lastDecisions[zone.id] = decision;
      if (!decision.shouldTrigger) {
        return GeofenceTransition.none;
      }
    }

    _confirmedInside[zone.id] = measuredInside;
    _clearCandidate(zone.id);
    _lastTransitionAt[zone.id] = now;
    return measuredInside
        ? GeofenceTransition.entered
        : GeofenceTransition.exited;
  }
}

/// Output of a [MotionClassifier].
class MotionClassification {
  const MotionClassification({
    required this.mode,
    required this.speedKmh,
    required this.classifierId,
  });

  final TravelMode mode;
  final double speedKmh;
  final String classifierId;
}

/// Abstract motion classifier interface so future Stage-2 anomaly detection
/// (unusual stops / route deviation) can extend or swap implementations cleanly.
abstract interface class MotionClassifier {
  String get classifierId;

  MotionClassification classify({
    required RealLocationFix currentFix,
    RealLocationFix? previousFix,
    double? reportedSpeedMps,
    List<double> recentSpeedsMps = const [],
  });
}

/// Deterministic physics-based travel mode classifier (NO ML/AI).
///
/// Uses a smoothed sliding window over real GNSS speed (with Haversine Δd/Δt
/// fallback) to distinguish Stationary, Walking, Cycling, and Driving.
class RuleBasedMotionClassifier implements MotionClassifier {
  const RuleBasedMotionClassifier({
    GeofenceEvaluator? geofenceEvaluator,
  }) : _geo = geofenceEvaluator ?? const GeofenceEvaluator();

  final GeofenceEvaluator _geo;

  @override
  String get classifierId => 'shieldpulse.motion.rules.v1';

  @override
  MotionClassification classify({
    required RealLocationFix currentFix,
    RealLocationFix? previousFix,
    double? reportedSpeedMps,
    List<double> recentSpeedsMps = const [],
  }) {
    // SP-010: Ignore poor-accuracy GNSS glitches (>65m) and handle Android's
    // speed == 0.0 sentinel when actual displacement clearly exceeds GPS error.
    double? instantaneousMps =
        (reportedSpeedMps != null && reportedSpeedMps > 0)
            ? reportedSpeedMps
            : null;

    if (instantaneousMps == null &&
        previousFix != null &&
        currentFix.accuracyMeters <= 65.0) {
      final dtSeconds = currentFix.capturedAt
              .difference(previousFix.capturedAt)
              .inMilliseconds /
          1000.0;
      if (dtSeconds >= 1.0) {
        final dist = _geo.distanceMeters(
          previousFix.latitude,
          previousFix.longitude,
          currentFix.latitude,
          currentFix.longitude,
        );
        // Ignore sub-accuracy GPS jitter when computing fallback velocity.
        if (dist > math.max(15.0, currentFix.accuracyMeters * 0.75)) {
          instantaneousMps = dist / dtSeconds;
        } else if (reportedSpeedMps != null && reportedSpeedMps == 0.0) {
          instantaneousMps = 0.0;
        } else {
          instantaneousMps = 0.0;
        }
      }
    } else if (instantaneousMps == null &&
        reportedSpeedMps != null &&
        reportedSpeedMps == 0.0) {
      instantaneousMps = 0.0;
    }

    final samples = <double>[
      ...recentSpeedsMps.where((s) => s >= 0),
      if (instantaneousMps != null) instantaneousMps,
    ];

    if (samples.isEmpty) {
      return MotionClassification(
        mode: TravelMode.stationary,
        speedKmh: 0,
        classifierId: classifierId,
      );
    }

    // Clamp outlier GPS glitches above 220 km/h (~61 m/s).
    final window = samples.length > 3
        ? samples.sublist(samples.length - 3)
        : samples;
    final avgMps = window
            .map((v) => v.clamp(0.0, 61.0))
            .reduce((a, b) => a + b) /
        window.length;
    final speedKmh = avgMps * 3.6;

    final TravelMode mode;
    if (speedKmh < 2.5) {
      mode = TravelMode.stationary;
    } else if (speedKmh < 9.0) {
      mode = TravelMode.walking;
    } else if (speedKmh < 23.0) {
      mode = TravelMode.cycling;
    } else {
      mode = TravelMode.driving;
    }

    return MotionClassification(
      mode: mode,
      speedKmh: double.parse(speedKmh.toStringAsFixed(1)),
      classifierId: classifierId,
    );
  }
}

final geofenceEvaluatorProvider = Provider<GeofenceEvaluator>(
  (ref) => const GeofenceEvaluator(),
);

final motionClassifierProvider = Provider<MotionClassifier>(
  (ref) => RuleBasedMotionClassifier(
    geofenceEvaluator: ref.read(geofenceEvaluatorProvider),
  ),
);
