import '../../maps/domain/ml/lgbm_tree_model.dart';

/// Result of scoring a 2.5-second 50 Hz IMU candidate impact window on-device.
class ImpactEvaluationResult {
  const ImpactEvaluationResult({
    required this.probability,
    required this.threshold,
    required this.isImpactDetected,
    required this.peakAccG,
    required this.freefallDurationMs,
    required this.orientationChangeDeg,
    required this.gpsSpeedDropKmh,
    required this.reasonLabel,
    required this.usedMlModel,
  });

  final double probability;
  final double threshold;
  final bool isImpactDetected;
  final double peakAccG;
  final double freefallDurationMs;
  final double orientationChangeDeg;
  final double gpsSpeedDropKmh;
  final String reasonLabel;
  final bool usedMlModel;

  int get confidencePercent => (probability * 100.0).round().clamp(0, 100);
}

/// Pure-Dart on-device Fall / Crash / Severe-Impact classifier.
///
/// Evaluates the 14 orientation-invariant IMU features extracted by
/// `ImpactSensorMonitor.kt` using the bundled, SHA-256-verified LightGBM model
/// (`impact_detector_v1.json`).
///
/// Safety rule: this classifier NEVER triggers SOS directly — it only signals
/// the UI to open the 15-second vibrating "Are you okay?" check-in modal so the
/// human always has the final decision.
class ImpactDetectorPipeline {
  const ImpactDetectorPipeline();

  static const int expectedFeatureCount = 14;

  /// Evaluates a 14-element feature vector in the exact schema order:
  /// `[peak_acc_g, min_acc_g, mean_acc_g, std_acc_g, max_jerk_g_per_s,
  ///   impact_energy_g2, freefall_duration_ms, post_impact_std_g,
  ///   post_impact_mean_g, peak_gyro_rad_s, mean_gyro_rad_s,
  ///   orientation_change_deg, spike_count_above_2_5g, gps_speed_drop_kmh]`
  ImpactEvaluationResult evaluateFeatures(
    List<double> rawFeatures, {
    required LgbmTreeModel? model,
    double? gpsSpeedDropKmhOverride,
  }) {
    if (rawFeatures.length != expectedFeatureCount) {
      return const ImpactEvaluationResult(
        probability: 0.0,
        threshold: 0.65,
        isImpactDetected: false,
        peakAccG: 1.0,
        freefallDurationMs: 0.0,
        orientationChangeDeg: 0.0,
        gpsSpeedDropKmh: 0.0,
        reasonLabel: 'Invalid sensor window',
        usedMlModel: false,
      );
    }

    // QP-ADV-028C: Sanitize NaN/Infinity sensor values before inference or UI.
    final features = List<double>.generate(
      rawFeatures.length,
      (i) => rawFeatures[i].isFinite ? rawFeatures[i] : 0.0,
      growable: false,
    );
    if (gpsSpeedDropKmhOverride != null && gpsSpeedDropKmhOverride.isFinite) {
      features[13] = gpsSpeedDropKmhOverride.clamp(0.0, 200.0);
    }

    final peakAccG = features[0];
    final freefallMs = features[6];
    final postImpactStdG = features[7];
    final orientationChangeDeg = features[11];
    final gpsSpeedDropKmh = features[13];

    final reasonLabel = _classifyReasonLabel(
      peakAccG: peakAccG,
      freefallMs: freefallMs,
      orientationChangeDeg: orientationChangeDeg,
      gpsSpeedDropKmh: gpsSpeedDropKmh,
    );

    // QP-ADV-015: Deterministic physics emergency detection is ALWAYS evaluated
    // independently — ML must NEVER veto a high-G deterministic fall/crash!
    final deterministicPhysicsPositive = (peakAccG >= 4.2 &&
            orientationChangeDeg >= 55.0 &&
            postImpactStdG <= 0.35) ||
        (peakAccG >= 5.5 && gpsSpeedDropKmh >= 20.0);

    if (model != null) {
      final prediction = model.predict(features);
      return ImpactEvaluationResult(
        probability: prediction.probability,
        threshold: model.threshold,
        isImpactDetected:
            prediction.isPositive || deterministicPhysicsPositive,
        peakAccG: peakAccG,
        freefallDurationMs: freefallMs,
        orientationChangeDeg: orientationChangeDeg,
        gpsSpeedDropKmh: gpsSpeedDropKmh,
        reasonLabel: reasonLabel,
        usedMlModel: true,
      );
    }

    return ImpactEvaluationResult(
      probability: deterministicPhysicsPositive ? 0.85 : 0.05,
      threshold: 0.65,
      isImpactDetected: deterministicPhysicsPositive,
      peakAccG: peakAccG,
      freefallDurationMs: freefallMs,
      orientationChangeDeg: orientationChangeDeg,
      gpsSpeedDropKmh: gpsSpeedDropKmh,
      reasonLabel: reasonLabel,
      usedMlModel: false,
    );
  }

  static String _classifyReasonLabel({
    required double peakAccG,
    required double freefallMs,
    required double orientationChangeDeg,
    required double gpsSpeedDropKmh,
  }) {
    if (gpsSpeedDropKmh >= 18.0 || peakAccG >= 6.5) {
      return 'Possible Crash / High-G Impact';
    }
    if (freefallMs >= 80.0 && orientationChangeDeg >= 45.0) {
      return 'Possible Hard Fall Detected';
    }
    return 'Severe Impact Detected';
  }
}
