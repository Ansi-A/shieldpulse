import 'dart:math' as math;

import '../../data/device_gps_service.dart';
import '../../../safety/domain/safety_decision_engine.dart';
import '../geofence_and_motion_engine.dart';
import 'lgbm_tree_model.dart';

/// Result of scoring (and optionally smoothing) a single real Android GNSS fix.
class GpsQualityAssessment {
  const GpsQualityAssessment({
    required this.rawFix,
    required this.effectiveFix,
    required this.qualityProbability,
    required this.isReliable,
    required this.isMocked,
    required this.usedMlModel,
    required this.wasSmoothed,
    required this.features,
  });

  /// Original unmodified fix reported by Android GNSS/FusedLocation.
  final RealLocationFix rawFix;

  /// Position used for local rendering and geofence checks (identical to
  /// [rawFix] when smoothing is off, on the first fix, or when unreliable).
  final RealLocationFix effectiveFix;

  /// Calibrated reliability probability in `[0.0, 1.0]`.
  final double qualityProbability;

  /// Whether this fix meets the reliability threshold and is not mocked.
  final bool isReliable;

  /// Android `Position.isMocked` flag.
  final bool isMocked;

  /// True when evaluated by Model 1 (`gps_quality_v1.json`); false when using
  /// the deterministic fallback.
  final bool usedMlModel;

  /// True when [effectiveFix] applied lightweight inverse-variance smoothing
  /// between consecutive real fixes from this device.
  final bool wasSmoothed;

  /// Exact 10-element feature vector fed to Model 1.
  final List<double> features;
}

/// Stateful per-session Model 1 feature extractor + lightweight GPS smoother.
///
/// Privacy & honesty guarantees:
/// - Runs 100% on-device with zero network calls.
/// - Never fabricates coordinates; smoothing is strictly a convex blend of
///   consecutive real GNSS fixes from the local device.
/// - Mocked Android fixes (`isMocked == true`) are always marked unreliable.
class GpsQualityPipeline {
  GpsQualityPipeline({
    GeofenceEvaluator? geofenceEvaluator,
    this.deterministicMaxAccuracyMeters = 65.0,
  }) : _geo = geofenceEvaluator ?? const GeofenceEvaluator();

  final GeofenceEvaluator _geo;
  final double deterministicMaxAccuracyMeters;

  RealLocationFix? _anchorRawFix;
  RealLocationFix? _smoothedAnchor;
  double? _prevImpliedSpeedMps;
  double? _prevHeadingDeg;
  final List<double> _recentAccuracies = [];
  int _consecutiveUnreliableCount = 0;

  void reset() {
    _anchorRawFix = null;
    _smoothedAnchor = null;
    _prevImpliedSpeedMps = null;
    _prevHeadingDeg = null;
    _recentAccuracies.clear();
    _consecutiveUnreliableCount = 0;
  }

  GpsQualityAssessment evaluate(
    GpsFixReading reading, {
    LgbmTreeModel? model,
    bool enableMl = true,
  }) {
    final rawFix = reading.fix;
    // QP-ADV-028C: Sanitize NaN/Infinity before clamping so rolling state is never poisoned.
    final accuracyM = rawFix.accuracyMeters.isFinite
        ? rawFix.accuracyMeters.clamp(0.0, 5000.0)
        : 5000.0;
    final reportedSpeedMps = (reading.speedMetersPerSecond != null &&
            reading.speedMetersPerSecond!.isFinite &&
            reading.speedMetersPerSecond! >= 0)
        ? reading.speedMetersPerSecond!.clamp(0.0, 120.0)
        : -1.0;
    final speedAccuracyMps = (reading.speedAccuracyMetersPerSecond != null &&
            reading.speedAccuracyMetersPerSecond!.isFinite &&
            reading.speedAccuracyMetersPerSecond! >= 0)
        ? reading.speedAccuracyMetersPerSecond!.clamp(0.0, 100.0)
        : -1.0;

    final double dtPrevS;
    final double distM;
    final double impliedSpeedMps;
    if (_anchorRawFix == null) {
      dtPrevS = 10.0;
      distM = 0.0;
      impliedSpeedMps = 0.0;
    } else {
      final rawDt = rawFix.capturedAt
              .difference(_anchorRawFix!.capturedAt)
              .inMilliseconds /
          1000.0;
      dtPrevS = rawDt.clamp(1.0, 300.0);
      distM = _geo.distanceMeters(
        _anchorRawFix!.latitude,
        _anchorRawFix!.longitude,
        rawFix.latitude,
        rawFix.longitude,
      );
      impliedSpeedMps = distM / dtPrevS;
    }

    final speedDiscrepancyMps = reportedSpeedMps >= 0
        ? (reportedSpeedMps - impliedSpeedMps).abs()
        : 0.0;

    final impliedAccelMps2 = _prevImpliedSpeedMps == null
        ? 0.0
        : (impliedSpeedMps - _prevImpliedSpeedMps!).abs() / dtPrevS;

    final double headingDeltaDeg;
    if (reading.headingDegrees != null && _prevHeadingDeg != null) {
      final diff = (reading.headingDegrees! - _prevHeadingDeg!).abs() % 360.0;
      headingDeltaDeg = diff > 180.0 ? 360.0 - diff : diff;
    } else {
      headingDeltaDeg = 0.0;
    }

    final window = <double>[..._recentAccuracies, accuracyM];
    if (window.length > 3) {
      window.removeAt(0);
    }
    final accRollingMean3 =
        window.reduce((a, b) => a + b) / window.length;

    final distOverAccRatio = distM / math.max(accuracyM, 1.0);

    final features = <double>[
      accuracyM,
      reportedSpeedMps,
      speedAccuracyMps,
      dtPrevS,
      impliedSpeedMps,
      speedDiscrepancyMps,
      impliedAccelMps2,
      headingDeltaDeg,
      accRollingMean3,
      distOverAccRatio,
    ];

    double qualityProb;
    bool isReliable;
    final bool usedMl = enableMl && model != null;

    if (reading.isMocked) {
      qualityProb = 0.0;
      isReliable = false;
    } else if (usedMl) {
      final pred = model.predict(features);
      qualityProb = pred.probability;
      isReliable = pred.isPositive;
    } else {
      // Deterministic fallback heuristic when ML is disabled or unavailable.
      isReliable = accuracyM <= deterministicMaxAccuracyMeters;
      qualityProb = (1.0 - (accuracyM / 120.0)).clamp(0.05, 0.98);
    }

    // Prevent a single isolated teleport glitch from poisoning the kinematic
    // reference for the very next clean fix; re-anchor after 2 consecutive
    // unreliable fixes so genuine fast relocation still recovers cleanly.
    if (isReliable) {
      _recentAccuracies.add(accuracyM);
      if (_recentAccuracies.length > 3) {
        _recentAccuracies.removeAt(0);
      }
      _anchorRawFix = rawFix;
      _prevImpliedSpeedMps = impliedSpeedMps;
      if (reading.headingDegrees != null) {
        _prevHeadingDeg = reading.headingDegrees;
      }
      _consecutiveUnreliableCount = 0;
    } else {
      _consecutiveUnreliableCount += 1;
      if (_anchorRawFix == null || _consecutiveUnreliableCount >= 2) {
        _anchorRawFix = rawFix;
        _prevImpliedSpeedMps = impliedSpeedMps;
        if (reading.headingDegrees != null) {
          _prevHeadingDeg = reading.headingDegrees;
        }
      }
    }

    // Lightweight accuracy- & quality-weighted coordinate smoothing (only when
    // ML is enabled and fix is reliable; never lags behind moving vehicles).
    RealLocationFix effectiveFix = rawFix;
    bool wasSmoothed = false;
    if (usedMl && isReliable) {
      final anchor = _smoothedAnchor;
      if (anchor == null) {
        _smoothedAnchor = rawFix;
      } else {
        final dtAnchorS = rawFix.capturedAt
                .difference(anchor.capturedAt)
                .inMilliseconds /
            1000.0;
        if (dtAnchorS > 120.0 || dtAnchorS < 0.0) {
          // Session gap: reset anchor cleanly instead of blending stale history.
          _smoothedAnchor = rawFix;
        } else {
          double alpha;
          if (accuracyM <= 12.0 && qualityProb >= 0.85) {
            alpha = 0.88;
          } else {
            alpha = (qualityProb * (15.0 / math.max(accuracyM, 15.0)))
                .clamp(0.32, 0.82);
          }
          if (impliedSpeedMps >= 6.0 || reportedSpeedMps >= 6.0) {
            alpha = math.max(alpha, 0.88);
          }
          final blendedLat =
              anchor.latitude + alpha * (rawFix.latitude - anchor.latitude);
          final blendedLng =
              anchor.longitude + alpha * (rawFix.longitude - anchor.longitude);
          effectiveFix = RealLocationFix(
            latitude: blendedLat,
            longitude: blendedLng,
            accuracyMeters: rawFix.accuracyMeters,
            capturedAt: rawFix.capturedAt,
          );
          _smoothedAnchor = effectiveFix;
          wasSmoothed = true;
        }
      }
    } else if (!usedMl) {
      _smoothedAnchor = null;
    }

    return GpsQualityAssessment(
      rawFix: rawFix,
      effectiveFix: effectiveFix,
      qualityProbability: qualityProb,
      isReliable: isReliable,
      isMocked: reading.isMocked,
      usedMlModel: usedMl,
      wasSmoothed: wasSmoothed,
      features: features,
    );
  }
}
