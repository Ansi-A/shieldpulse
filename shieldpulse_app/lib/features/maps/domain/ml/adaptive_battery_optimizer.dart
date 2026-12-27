import '../../data/device_gps_service.dart';
import 'lgbm_tree_model.dart';

/// Result of ShieldPulse's on-device Model #4 (`battery_optimizer_v1`) power
/// tier decision, combining degraded-battery drain estimation, Safe-Zone sleep,
/// motion speed, and hard emergency overrides.
class BatteryOptimizationDecision {
  const BatteryOptimizationDecision({
    required this.profile,
    required this.conservationScore,
    required this.usedMlModel,
    required this.drainRatePctPerHr,
    required this.estimatedHoursLeft,
    required this.isDegradedBatterySuspected,
    required this.shouldSendPreDeathFix,
  });

  final GpsTrackingProfile profile;
  final double conservationScore;
  final bool usedMlModel;
  final double drainRatePctPerHr;
  final double estimatedHoursLeft;
  final bool isDegradedBatterySuspected;
  final bool shouldSendPreDeathFix;
}

/// Pure-Dart on-device Adaptive Battery & Degraded-Battery Optimizer (Model #4).
///
/// - Tracks the device's real measured battery discharge rate (`%/hr`) using an
///   exponential moving average (EMA) to automatically detect degraded batteries.
/// - Scores 10 real-time features with `battery_optimizer_v1.json` (< 0.2 ms).
/// - Enforces hard safety overrides: SOS ALWAYS forces `GpsTrackingProfile.sos`.
class AdaptiveBatteryOptimizer {
  double _emaDrainRatePctPerHr = 4.5; // Healthy Android baseline (~4.5%/hr)
  int? _lastBatteryPct;
  DateTime? _lastSampleAt;

  double get drainRatePctPerHr => _emaDrainRatePctPerHr;

  /// Updates the online EMA discharge rate from real Android battery readings.
  void recordBatterySample({
    required int? batteryPercent,
    required bool isCharging,
    required DateTime nowUtc,
  }) {
    if (batteryPercent == null) return;
    if (isCharging) {
      // Reset anchor when plugged in so charging jumps never corrupt drain rate.
      _lastBatteryPct = batteryPercent;
      _lastSampleAt = nowUtc;
      return;
    }

    if (_lastBatteryPct != null && _lastSampleAt != null) {
      final dtHours =
          nowUtc.difference(_lastSampleAt!).inSeconds / 3600.0;
      final drop = _lastBatteryPct! - batteryPercent;
      if (dtHours >= (2.0 / 60.0) && drop > 0) {
        final instantRate = (drop / dtHours).clamp(0.5, 35.0);
        // Smooth EMA (alpha = 0.30) adapts rapidly to degraded voltage sag.
        _emaDrainRatePctPerHr =
            (0.30 * instantRate) + (0.70 * _emaDrainRatePctPerHr);
        _lastBatteryPct = batteryPercent;
        _lastSampleAt = nowUtc;
      } else if (drop < 0) {
        // Battery increased (user charged briefly) -> re-anchor.
        _lastBatteryPct = batteryPercent;
        _lastSampleAt = nowUtc;
      }
    } else {
      _lastBatteryPct = batteryPercent;
      _lastSampleAt = nowUtc;
    }
  }

  /// Evaluates optimal GPS tracking profile using Model #4 + hard safety rules.
  BatteryOptimizationDecision evaluate({
    required bool sosActive,
    required int? batteryPercent,
    required bool isCharging,
    required bool insideSafeZone,
    required double minutesStationary,
    required double speedMps,
    required double gpsAccuracyMeters,
    required bool journeyActive,
    required DateTime nowLocal,
    LgbmTreeModel? model,
    bool enableMl = true,
  }) {
    final pct = (batteryPercent ?? 65).toDouble().clamp(1.0, 100.0);
    final drain = _emaDrainRatePctPerHr.clamp(0.5, 35.0);
    final hoursLeft = (pct / drain).clamp(0.1, 72.0);
    final degraded = !isCharging && drain >= 11.0;
    final preDeath = !isCharging && (hoursLeft <= 1.2 || pct <= 8.0);

    // Hard safety override #1: Emergency SOS ALWAYS gets full high-accuracy 3s GPS.
    if (sosActive) {
      return BatteryOptimizationDecision(
        profile: GpsTrackingProfile.sos,
        conservationScore: 0.0,
        usedMlModel: false,
        drainRatePctPerHr: drain,
        estimatedHoursLeft: hoursLeft,
        isDegradedBatterySuspected: degraded,
        shouldSendPreDeathFix: preDeath,
      );
    }

    // Hard safety override #2: Plugged in while moving never throttles GPS.
    if (isCharging && speedMps >= 1.0) {
      return BatteryOptimizationDecision(
        profile: GpsTrackingProfile.moving,
        conservationScore: 0.0,
        usedMlModel: false,
        drainRatePctPerHr: drain,
        estimatedHoursLeft: hoursLeft,
        isDegradedBatterySuspected: false,
        shouldSendPreDeathFix: false,
      );
    }

    final features = <double>[
      pct,
      drain,
      hoursLeft,
      isCharging ? 1.0 : 0.0,
      insideSafeZone ? 1.0 : 0.0,
      minutesStationary.clamp(0.0, 600.0),
      speedMps.clamp(0.0, 60.0),
      nowLocal.hour.toDouble(),
      gpsAccuracyMeters.clamp(2.0, 200.0),
      journeyActive ? 1.0 : 0.0,
    ];

    double score;
    bool usedMl = false;
    if (enableMl && model != null) {
      score = model.predict(features).probability;
      usedMl = true;
    } else {
      score = _deterministicFallbackScore(
        pct: pct,
        hoursLeft: hoursLeft,
        isCharging: isCharging,
        insideSafeZone: insideSafeZone,
        minutesStationary: minutesStationary,
        speedMps: speedMps,
        journeyActive: journeyActive,
      );
    }

    final GpsTrackingProfile profile;
    if (score < 0.25) {
      profile = GpsTrackingProfile.moving;
    } else if (score < 0.55) {
      profile = GpsTrackingProfile.stationary;
    } else if (score < 0.80) {
      profile = GpsTrackingProfile.ultraEco;
    } else {
      // Deep sleep when safely stationary / night / severe degraded battery.
      profile = (insideSafeZone || minutesStationary >= 15.0 || preDeath)
          ? GpsTrackingProfile.deepSleep
          : GpsTrackingProfile.ultraEco;
    }

    return BatteryOptimizationDecision(
      profile: profile,
      conservationScore: score,
      usedMlModel: usedMl,
      drainRatePctPerHr: drain,
      estimatedHoursLeft: hoursLeft,
      isDegradedBatterySuspected: degraded,
      shouldSendPreDeathFix: preDeath,
    );
  }

  double _deterministicFallbackScore({
    required double pct,
    required double hoursLeft,
    required bool isCharging,
    required bool insideSafeZone,
    required double minutesStationary,
    required double speedMps,
    required bool journeyActive,
  }) {
    if (isCharging) return 0.05;
    if (pct <= 15.0 || hoursLeft <= 2.5) return 0.85;
    if (insideSafeZone && minutesStationary >= 12.0 && speedMps < 0.5) {
      return 0.88;
    }
    if (minutesStationary >= 20.0 && speedMps < 0.5 && !journeyActive) {
      return 0.65;
    }
    if (speedMps < 0.5 && minutesStationary >= 3.0) return 0.40;
    return 0.10;
  }
}
