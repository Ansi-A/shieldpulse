import 'dart:math' as math;

import '../geofence_and_motion_engine.dart';
import '../safe_zone_models.dart';
import 'lgbm_tree_model.dart';

/// Decision returned by [GeofenceMlFilter] for a candidate zone boundary crossing.
class GeofenceMlDecision {
  const GeofenceMlDecision({
    required this.shouldTrigger,
    required this.usedMlModel,
    required this.hardSafetyOverrideApplied,
    required this.features,
    this.probability,
  });

  final bool shouldTrigger;
  final bool usedMlModel;
  final bool hardSafetyOverrideApplied;
  final List<double> features;
  final double? probability;
}

/// Model 2 (`geofence_filter_v1.json`) uncertainty-aware boundary-crossing
/// verifier with a mandatory deterministic safety override.
///
/// Safety charter:
/// - Never touches Emergency SOS.
/// - Even if Model 2 scores low, a sustained deep crossing (`>= 3` consecutive
///   fixes AND `|signed_dist| > max(150m, 3 * accuracy)`) ALWAYS triggers so a
///   genuinely departed user is never silently suppressed.
class GeofenceMlFilter {
  const GeofenceMlFilter({
    GeofenceEvaluator? evaluator,
  }) : _geo = evaluator ?? const GeofenceEvaluator();

  final GeofenceEvaluator _geo;

  GeofenceMlDecision evaluateCandidate({
    required SafeZoneDefinition zone,
    required double signedDistToEdgeMeters,
    required double accuracyMeters,
    required double gpsQualityProb,
    required int consecutiveOppositeCount,
    required double timeOnOppositeSeconds,
    required double radialVelocityMps,
    required double speedMps,
    LgbmTreeModel? model,
    bool enableMl = true,
  }) {
    final safeAcc = math.max(accuracyMeters, 1.0);
    final signedDistOverAcc = signedDistToEdgeMeters / safeAcc;
    final areaM2 = math.max(_geo.zoneAreaSquareMeters(zone), 100.0);
    final areaLog10 = math.log(areaM2) / math.ln10;

    final features = <double>[
      signedDistToEdgeMeters,
      signedDistOverAcc,
      accuracyMeters,
      gpsQualityProb.clamp(0.0, 1.0),
      consecutiveOppositeCount.clamp(1, 6).toDouble(),
      timeOnOppositeSeconds.clamp(0.0, 80.0),
      radialVelocityMps.clamp(-2.0, 15.0),
      speedMps.clamp(0.0, 30.0),
      zone.shapeType == ZoneShapeType.polygon ? 1.0 : 0.0,
      areaLog10,
    ];

    // Mandatory deterministic safety override: never suppress a deep sustained
    // crossing even under unusual sensor readings.
    final hardSafetyOverride = consecutiveOppositeCount >= 3 &&
        signedDistToEdgeMeters.abs() > math.max(150.0, 3.0 * accuracyMeters);
    if (hardSafetyOverride) {
      return GeofenceMlDecision(
        shouldTrigger: true,
        usedMlModel: enableMl && model != null,
        hardSafetyOverrideApplied: true,
        features: features,
      );
    }

    // Precision-gated short-range override: reliably catches genuine walking
    // exits/entries (~12-30m outside small hostel/campus polygons) while
    // blocking indoor GPS jitter by requiring ALL four conditions:
    //   1. >= 2 consecutive fixes on the opposite side of the boundary
    //   2. Clean GNSS lock (accuracy <= 22m)
    //   3. High GPS quality score (>= 0.70)
    //   4. Clearly past the edge (>= max(12m, 0.85 * accuracy))
    final cleanShortRangeOverride = consecutiveOppositeCount >= 2 &&
        accuracyMeters <= 22.0 &&
        gpsQualityProb >= 0.70 &&
        signedDistToEdgeMeters.abs() >= math.max(12.0, 0.85 * accuracyMeters);
    if (cleanShortRangeOverride) {
      final mlProb = (enableMl && model != null)
          ? model.predict(features).probability
          : null;
      return GeofenceMlDecision(
        shouldTrigger: true,
        usedMlModel: enableMl && model != null,
        hardSafetyOverrideApplied: true,
        features: features,
        probability: mlProb,
      );
    }

    if (!enableMl || model == null) {
      return GeofenceMlDecision(
        shouldTrigger: true,
        usedMlModel: false,
        hardSafetyOverrideApplied: false,
        features: features,
      );
    }

    final prediction = model.predict(features);
    return GeofenceMlDecision(
      shouldTrigger: prediction.isPositive,
      usedMlModel: true,
      hardSafetyOverrideApplied: false,
      features: features,
      probability: prediction.probability,
    );
  }
}
