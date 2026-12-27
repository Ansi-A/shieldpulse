import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shieldpulse_app/features/maps/data/device_gps_service.dart';
import 'package:shieldpulse_app/features/maps/domain/geofence_and_motion_engine.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/adaptive_battery_optimizer.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/geofence_ml_filter.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/gps_quality_pipeline.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/lgbm_tree_model.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/on_device_ml_bundle.dart';
import 'package:shieldpulse_app/features/maps/domain/safe_zone_models.dart';
import 'package:shieldpulse_app/features/safety/domain/impact_detector_pipeline.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_decision_engine.dart';

void main() {
  late String gpsRawJson;
  late String geoRawJson;
  late String impactRawJson;
  late String batteryRawJson;
  late LgbmTreeModel gpsModel;
  late LgbmTreeModel geoModel;
  late LgbmTreeModel impactModel;
  late LgbmTreeModel batteryModel;

  setUpAll(() {
    gpsRawJson =
        File(ShieldPulseMlArtifacts.gpsQualityAssetPath).readAsStringSync();
    geoRawJson =
        File(ShieldPulseMlArtifacts.geofenceFilterAssetPath).readAsStringSync();
    impactRawJson =
        File(ShieldPulseMlArtifacts.impactDetectorAssetPath).readAsStringSync();
    batteryRawJson = File(ShieldPulseMlArtifacts.batteryOptimizerAssetPath)
        .readAsStringSync();

    gpsModel = LgbmTreeModel.fromJsonString(
      gpsRawJson,
      expectedFeatureNames: ShieldPulseMlArtifacts.gpsQualityFeatures,
    );
    geoModel = LgbmTreeModel.fromJsonString(
      geoRawJson,
      expectedFeatureNames: ShieldPulseMlArtifacts.geofenceFilterFeatures,
    );
    impactModel = LgbmTreeModel.fromJsonString(
      impactRawJson,
      expectedFeatureNames: ShieldPulseMlArtifacts.impactDetectorFeatures,
    );
    batteryModel = LgbmTreeModel.fromJsonString(
      batteryRawJson,
      expectedFeatureNames: ShieldPulseMlArtifacts.batteryOptimizerFeatures,
    );
  });

  group('On-device LightGBM integrity & Colab parity', () {
    test('bundled model assets match pinned SHA-256 checksums', () async {
      expect(
        await LgbmTreeModel.verifySha256(
          gpsRawJson,
          ShieldPulseMlArtifacts.gpsQualitySha256,
        ),
        isTrue,
      );
      expect(
        await LgbmTreeModel.verifySha256(
          geoRawJson,
          ShieldPulseMlArtifacts.geofenceFilterSha256,
        ),
        isTrue,
      );
      expect(
        await LgbmTreeModel.verifySha256(
          impactRawJson,
          ShieldPulseMlArtifacts.impactDetectorSha256,
        ),
        isTrue,
      );
      expect(
        await LgbmTreeModel.verifySha256(
          batteryRawJson,
          ShieldPulseMlArtifacts.batteryOptimizerSha256,
        ),
        isTrue,
      );
      expect(
        await LgbmTreeModel.verifySha256(
          '$gpsRawJson ',
          ShieldPulseMlArtifacts.gpsQualitySha256,
        ),
        isFalse,
      );
    });

    test('Model 1 (gps_quality_v1) matches all Colab golden vectors to 1e-6',
        () {
      expect(gpsModel.modelId, 'shieldpulse.gps_quality.lgbm.v1');
      expect(gpsModel.treeCount, 50);
      expect(gpsModel.goldenVectors.length, greaterThanOrEqualTo(5));

      for (final gv in gpsModel.goldenVectors) {
        final pred = gpsModel.predict(gv.features);
        expect(
          (pred.rawScore - gv.rawScore).abs(),
          lessThan(1e-6),
          reason: 'raw_score mismatch for features ${gv.features}',
        );
        expect(
          (pred.probability - gv.calibratedProb).abs(),
          lessThan(1e-6),
          reason: 'calibrated_prob mismatch for features ${gv.features}',
        );
      }
    });

    test('Model 2 (geofence_filter_v1) matches all Colab golden vectors to 1e-6',
        () {
      expect(geoModel.modelId, 'shieldpulse.geofence_filter.lgbm.v1');
      expect(geoModel.treeCount, 90);
      expect(geoModel.goldenVectors.length, greaterThanOrEqualTo(5));

      for (final gv in geoModel.goldenVectors) {
        final pred = geoModel.predict(gv.features);
        expect(
          (pred.rawScore - gv.rawScore).abs(),
          lessThan(1e-6),
          reason: 'raw_score mismatch for features ${gv.features}',
        );
        expect(
          (pred.probability - gv.calibratedProb).abs(),
          lessThan(1e-6),
          reason: 'calibrated_prob mismatch for features ${gv.features}',
        );
      }
    });
  });

  group('Model 1: GpsQualityPipeline & smoother', () {
    test('scores clean walking, highway driving, and missing speed as reliable',
        () {
      final pipeline = GpsQualityPipeline();
      final t0 = DateTime.utc(2026, 12, 18, 12, 0, 0);

      // Clean initial walking fix
      final a1 = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.6844,
            longitude: 73.0479,
            accuracyMeters: 6.0,
            capturedAt: t0,
          ),
          speedMetersPerSecond: 1.4,
          speedAccuracyMetersPerSecond: 0.3,
          headingDegrees: 90,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(a1.usedMlModel, isTrue);
      expect(a1.isReliable, isTrue);
      expect(a1.qualityProbability, greaterThan(0.85));

      // Highway driving at ~20 m/s (~200m east in 10s), missing speed sensor
      final a2 = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.6844,
            longitude: 73.05005, // ~200m east at 33.68°N
            accuracyMeters: 8.0,
            capturedAt: t0.add(const Duration(seconds: 10)),
          ),
          speedMetersPerSecond: null,
          speedAccuracyMetersPerSecond: null,
          headingDegrees: 92,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(a2.isReliable, isTrue);
      expect(a2.qualityProbability, greaterThan(0.85));
      expect(a2.wasSmoothed, isTrue);
    });

    test('flags teleport glitch & mocked GPS as unreliable without poisoning next clean fix',
        () {
      final pipeline = GpsQualityPipeline();
      final t0 = DateTime.utc(2026, 12, 18, 12, 0, 0);

      final good1 = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.6844,
            longitude: 73.0479,
            accuracyMeters: 7.0,
            capturedAt: t0,
          ),
          speedMetersPerSecond: 0.5,
          speedAccuracyMetersPerSecond: 0.4,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(good1.isReliable, isTrue);

      // Sudden 250m teleport jump while speed sensor reports stationary + 90m acc
      final glitch = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.68665,
            longitude: 73.0479,
            accuracyMeters: 90.0,
            capturedAt: t0.add(const Duration(seconds: 10)),
          ),
          speedMetersPerSecond: 0.1,
          speedAccuracyMetersPerSecond: 1.0,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(glitch.isReliable, isFalse);
      expect(glitch.qualityProbability, lessThan(0.24));

      // Very next clean fix right near good1 must STILL be reliable!
      final good2 = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.68445,
            longitude: 73.04792,
            accuracyMeters: 7.5,
            capturedAt: t0.add(const Duration(seconds: 20)),
          ),
          speedMetersPerSecond: 0.3,
          speedAccuracyMetersPerSecond: 0.3,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(good2.isReliable, isTrue);

      // Mocked Android location is ALWAYS rejected regardless of accuracy
      final mocked = pipeline.evaluate(
        GpsFixReading(
          fix: RealLocationFix(
            latitude: 33.68446,
            longitude: 73.04793,
            accuracyMeters: 4.0,
            capturedAt: t0.add(const Duration(seconds: 30)),
          ),
          speedMetersPerSecond: 0.1,
          isMocked: true,
        ),
        model: gpsModel,
        enableMl: true,
      );
      expect(mocked.isMocked, isTrue);
      expect(mocked.isReliable, isFalse);
      expect(mocked.qualityProbability, 0.0);
    });
  });

  group('GeofenceEvaluator geometry & Model 2 GeofenceTransitionTracker', () {
    const geo = GeofenceEvaluator();

    final campusCircle = SafeZoneDefinition(
      id: 'zone-campus',
      circleId: 'c1',
      createdByUserId: 'u1',
      createdByName: 'Parent',
      name: 'NUTECH Campus',
      shapeType: ZoneShapeType.circle,
      centerLatitude: 33.6844,
      centerLongitude: 73.0479,
      radiusMeters: 150.0,
      notifyOnEnter: true,
      notifyOnExit: true,
      keyVersion: 1,
      createdAt: DateTime.utc(2026, 12, 18),
    );

    final campusPolygon = SafeZoneDefinition(
      id: 'zone-poly',
      circleId: 'c1',
      createdByUserId: 'u1',
      createdByName: 'Parent',
      name: 'Institute Block',
      shapeType: ZoneShapeType.polygon,
      polygonPoints: const [
        SafeZonePoint(latitude: 33.6835, longitude: 73.0470),
        SafeZonePoint(latitude: 33.6835, longitude: 73.0490),
        SafeZonePoint(latitude: 33.6853, longitude: 73.0490),
        SafeZonePoint(latitude: 33.6853, longitude: 73.0470),
      ],
      notifyOnEnter: true,
      notifyOnExit: true,
      keyVersion: 1,
      createdAt: DateTime.utc(2026, 12, 18),
    );

    test('computes signed edge distance and area accurately for circles and polygons',
        () {
      // Center of 150m circle -> +150m inside
      expect(
        geo.signedDistanceToZoneEdgeMeters(campusCircle, 33.6844, 73.0479),
        closeTo(150.0, 0.5),
      );
      // ~200m north of center -> ~-50m outside
      final outsideDist = geo.signedDistanceToZoneEdgeMeters(
        campusCircle,
        33.6862,
        73.0479,
      );
      expect(outsideDist, lessThan(-40.0));
      expect(geo.zoneAreaSquareMeters(campusCircle), closeTo(70685.8, 50.0));

      // Center of ~200m x ~185m polygon -> positive inside, negative outside
      expect(
        geo.signedDistanceToZoneEdgeMeters(campusPolygon, 33.6844, 73.0480),
        greaterThan(70.0),
      );
      expect(
        geo.signedDistanceToZoneEdgeMeters(campusPolygon, 33.6860, 73.0480),
        lessThan(-60.0),
      );
      expect(
        geo.zoneAreaSquareMeters(campusPolygon),
        inInclusiveRange(30000.0, 45000.0),
      );
    });

    test('Model 2 suppresses noisy indoor drift false exits', () {
      final tracker = GeofenceTransitionTracker(evaluator: geo);
      final t0 = DateTime.utc(2026, 12, 18, 12, 0, 0);

      // Seed firmly inside campus
      tracker.seedBaseline(
        campusCircle,
        RealLocationFix(
          latitude: 33.6844,
          longitude: 73.0479,
          accuracyMeters: 8.0,
          capturedAt: t0,
        ),
      );

      // 2 noisy indoor Wi-Fi drift fixes barely outside the 150m+12m edge (~170m)
      // with 80m accuracy, gps_quality_prob = 0.05, nearly stationary
      final drift1 = tracker.evaluateFix(
        campusCircle,
        RealLocationFix(
          latitude: 33.68595, // ~172m north -> signedDist ≈ -22m
          longitude: 73.0479,
          accuracyMeters: 80.0,
          capturedAt: t0.add(const Duration(seconds: 10)),
        ),
        gpsQualityProb: 0.05,
        speedMps: 0.2,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(drift1, GeofenceTransition.none);

      final drift2 = tracker.evaluateFix(
        campusCircle,
        RealLocationFix(
          latitude: 33.68597, // ~174m north -> signedDist ≈ -24m
          longitude: 73.0479,
          accuracyMeters: 82.0,
          capturedAt: t0.add(const Duration(seconds: 20)),
        ),
        gpsQualityProb: 0.04,
        speedMps: 0.2,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(drift2, GeofenceTransition.none);
      expect(
        tracker.lastDecisionForZone(campusCircle.id)?.shouldTrigger,
        isFalse,
      );
    });

    test('Model 2 confirms genuine urban exit and polygon arrival', () {
      final tracker = GeofenceTransitionTracker(evaluator: geo);
      final t0 = DateTime.utc(2026, 12, 18, 12, 0, 0);

      // 1. Real urban exit (accuracy = 26m, gps_quality = 0.60, moving outward)
      tracker.seedBaseline(
        campusCircle,
        RealLocationFix(
          latitude: 33.6844,
          longitude: 73.0479,
          accuracyMeters: 10.0,
          capturedAt: t0,
        ),
      );

      final exitFix1 = tracker.evaluateFix(
        campusCircle,
        RealLocationFix(
          latitude: 33.6861, // ~189m north -> -39m outside
          longitude: 73.0479,
          accuracyMeters: 26.0,
          capturedAt: t0.add(const Duration(seconds: 10)),
        ),
        gpsQualityProb: 0.60,
        speedMps: 3.0,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(exitFix1, GeofenceTransition.none);

      final exitFix2 = tracker.evaluateFix(
        campusCircle,
        RealLocationFix(
          latitude: 33.68645, // ~228m north -> -78m outside, rad_vel ≈ +3.9 m/s
          longitude: 73.0479,
          accuracyMeters: 26.0,
          capturedAt: t0.add(const Duration(seconds: 20)),
        ),
        gpsQualityProb: 0.60,
        speedMps: 3.5,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(exitFix2, GeofenceTransition.exited);
      expect(
        tracker.lastDecisionForZone(campusCircle.id)?.probability,
        greaterThan(geoModel.threshold),
      );

      // 2. Real polygon arrival (outside -> moving inside +60m)
      tracker.seedBaseline(
        campusPolygon,
        RealLocationFix(
          latitude: 33.6865, // well outside north of polygon
          longitude: 73.0480,
          accuracyMeters: 10.0,
          capturedAt: t0,
        ),
      );

      final arr1 = tracker.evaluateFix(
        campusPolygon,
        RealLocationFix(
          latitude: 33.6850, // ~33m inside polygon
          longitude: 73.0480,
          accuracyMeters: 10.0,
          capturedAt: t0.add(const Duration(seconds: 10)),
        ),
        gpsQualityProb: 0.92,
        speedMps: 3.0,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(arr1, GeofenceTransition.none);

      final arr2 = tracker.evaluateFix(
        campusPolygon,
        RealLocationFix(
          latitude: 33.6845, // ~88m inside polygon
          longitude: 73.0480,
          accuracyMeters: 10.0,
          capturedAt: t0.add(const Duration(seconds: 22)),
        ),
        gpsQualityProb: 0.94,
        speedMps: 4.0,
        geofenceFilterModel: geoModel,
        enableMlFilter: true,
      );
      expect(arr2, GeofenceTransition.entered);
    });

    test('mandatory deterministic safety override fires on deep sustained exit regardless of ML score',
        () {
      const filter = GeofenceMlFilter(evaluator: geo);
      final decision = filter.evaluateCandidate(
        zone: campusCircle,
        signedDistToEdgeMeters: -260.0, // > max(150, 3*40=120)
        accuracyMeters: 40.0,
        gpsQualityProb: 0.01, // even if Model 1 scored poorly
        consecutiveOppositeCount: 3,
        timeOnOppositeSeconds: 30.0,
        radialVelocityMps: 0.1,
        speedMps: 0.2,
        model: geoModel,
        enableMl: true,
      );
      expect(decision.shouldTrigger, isTrue);
      expect(decision.hardSafetyOverrideApplied, isTrue);
    });

    test('precision-gated short-range override fires on clean 15m walking exit but blocks shallow/noisy jitter',
        () {
      const filter = GeofenceMlFilter(evaluator: geo);

      // 1. Clean 15m walking exit (acc=12m, q=0.90, 2 consecutive fixes) -> MUST trigger
      final cleanWalkExit = filter.evaluateCandidate(
        zone: campusPolygon,
        signedDistToEdgeMeters: -15.0,
        accuracyMeters: 12.0,
        gpsQualityProb: 0.90,
        consecutiveOppositeCount: 2,
        timeOnOppositeSeconds: 12.0,
        radialVelocityMps: 1.2,
        speedMps: 1.4,
        model: geoModel,
        enableMl: true,
      );
      expect(cleanWalkExit.shouldTrigger, isTrue);
      expect(cleanWalkExit.hardSafetyOverrideApplied, isTrue);

      // 2. Single outside fix (count=1) -> MUST NOT trigger short-range override
      final singleFix = filter.evaluateCandidate(
        zone: campusPolygon,
        signedDistToEdgeMeters: -18.0,
        accuracyMeters: 10.0,
        gpsQualityProb: 0.92,
        consecutiveOppositeCount: 1,
        timeOnOppositeSeconds: 0.0,
        radialVelocityMps: 0.0,
        speedMps: 0.5,
        model: geoModel,
        enableMl: true,
      );
      expect(singleFix.hardSafetyOverrideApplied, isFalse);

      // 3. Shallow 7m indoor edge wobble (acc=14m -> needs >= 12m) -> MUST NOT trigger override
      final shallowWobble = filter.evaluateCandidate(
        zone: campusPolygon,
        signedDistToEdgeMeters: -7.0,
        accuracyMeters: 14.0,
        gpsQualityProb: 0.85,
        consecutiveOppositeCount: 2,
        timeOnOppositeSeconds: 15.0,
        radialVelocityMps: 0.1,
        speedMps: 0.2,
        model: geoModel,
        enableMl: true,
      );
      expect(shallowWobble.hardSafetyOverrideApplied, isFalse);

      // 4. Noisy indoor GPS (acc=45m, q=0.35) -> MUST NOT trigger
      final noisyIndoor = filter.evaluateCandidate(
        zone: campusPolygon,
        signedDistToEdgeMeters: -25.0,
        accuracyMeters: 45.0,
        gpsQualityProb: 0.35,
        consecutiveOppositeCount: 2,
        timeOnOppositeSeconds: 15.0,
        radialVelocityMps: 0.2,
        speedMps: 0.2,
        model: geoModel,
        enableMl: true,
      );
      expect(noisyIndoor.shouldTrigger, isFalse);
      expect(noisyIndoor.hardSafetyOverrideApplied, isFalse);
    });
  });

  group('Model 3: ImpactDetectorPipeline (Fall / Crash)', () {
    test('Model 3 (impact_detector_v1) matches all 10 Colab golden vectors to 1e-6',
        () {
      expect(impactModel.modelId, 'impact_detector_v1');
      expect(impactModel.threshold, closeTo(0.636, 1e-9));
      expect(impactModel.goldenVectors.length, 10);

      for (final gv in impactModel.goldenVectors) {
        final pred = impactModel.predict(gv.features);
        expect(
          (pred.rawScore - gv.rawScore).abs(),
          lessThan(1e-6),
          reason: 'raw_score mismatch for features ${gv.features}',
        );
        expect(
          (pred.probability - gv.calibratedProb).abs(),
          lessThan(1e-6),
          reason: 'calibrated_prob mismatch for features ${gv.features}',
        );
      }
    });

    test('detects true severe fall and rejects hard-negative high-G spike', () {
      const pipeline = ImpactDetectorPipeline();

      // True fall golden vector (freefall + orientation flip + post-impact stillness)
      final fallResult = pipeline.evaluateFeatures(
        impactModel.goldenVectors.first.features,
        model: impactModel,
      );
      expect(fallResult.usedMlModel, isTrue);
      expect(fallResult.isImpactDetected, isTrue);
      expect(fallResult.probability, greaterThan(0.95));

      // Hard-negative golden vector (high peak G without fall/orientation/stillness signature)
      final hardNegativeResult = pipeline.evaluateFeatures(
        impactModel.goldenVectors.last.features,
        model: impactModel,
      );
      expect(hardNegativeResult.usedMlModel, isTrue);
      expect(hardNegativeResult.isImpactDetected, isFalse);
      expect(hardNegativeResult.probability, lessThan(0.05));
    });
  });

  group('Model 4: AdaptiveBatteryOptimizer (Degraded Battery & Safe-Zone Sleep)',
      () {
    test(
        'Model 4 (battery_optimizer_v1) matches all 10 Colab golden vectors to 1e-6',
        () {
      expect(batteryModel.modelId, 'battery_optimizer_v1');
      expect(batteryModel.treeCount, 60);
      expect(batteryModel.threshold, closeTo(0.55, 1e-9));
      expect(batteryModel.goldenVectors.length, 10);

      for (final gv in batteryModel.goldenVectors) {
        final pred = batteryModel.predict(gv.features);
        expect(
          (pred.rawScore - gv.rawScore).abs(),
          lessThan(1e-6),
          reason: 'raw_score mismatch for features ${gv.features}',
        );
        expect(
          (pred.probability - gv.calibratedProb).abs(),
          lessThan(1e-6),
          reason: 'calibrated_prob mismatch for features ${gv.features}',
        );
      }
    });

    test(
        'detects degraded battery, sleeps in Safe Zone, never throttles SOS or charging',
        () {
      final optimizer = AdaptiveBatteryOptimizer();
      final t0 = DateTime.utc(2026, 12, 27, 14, 0);
      // Simulate fast degraded drain: 35% -> 29% in 20 minutes (~18%/hr)
      optimizer.recordBatterySample(
        batteryPercent: 35,
        isCharging: false,
        nowUtc: t0,
      );
      optimizer.recordBatterySample(
        batteryPercent: 29,
        isCharging: false,
        nowUtc: t0.add(const Duration(minutes: 20)),
      );
      optimizer.recordBatterySample(
        batteryPercent: 22,
        isCharging: false,
        nowUtc: t0.add(const Duration(minutes: 40)),
      );
      expect(optimizer.drainRatePctPerHr, greaterThan(11.0));

      // Degraded battery idle -> Deep Sleep or Ultra Eco
      final degradedDecision = optimizer.evaluate(
        sosActive: false,
        batteryPercent: 22,
        isCharging: false,
        insideSafeZone: true,
        minutesStationary: 20.0,
        speedMps: 0.1,
        gpsAccuracyMeters: 25.0,
        journeyActive: false,
        nowLocal: DateTime(2026, 12, 27, 15, 0),
        model: batteryModel,
      );
      expect(degradedDecision.usedMlModel, isTrue);
      expect(degradedDecision.isDegradedBatterySuspected, isTrue);
      expect(degradedDecision.profile, GpsTrackingProfile.deepSleep);

      // Hard SOS override: ALWAYS forces GpsTrackingProfile.sos
      final sosDecision = optimizer.evaluate(
        sosActive: true,
        batteryPercent: 10,
        isCharging: false,
        insideSafeZone: true,
        minutesStationary: 60.0,
        speedMps: 0.0,
        gpsAccuracyMeters: 40.0,
        journeyActive: false,
        nowLocal: DateTime(2026, 12, 27, 2, 0),
        model: batteryModel,
      );
      expect(sosDecision.profile, GpsTrackingProfile.sos);

      // Plugged in & moving -> NEVER throttles
      final chargingDecision = optimizer.evaluate(
        sosActive: false,
        batteryPercent: 18,
        isCharging: true,
        insideSafeZone: false,
        minutesStationary: 0.0,
        speedMps: 12.0,
        gpsAccuracyMeters: 10.0,
        journeyActive: false,
        nowLocal: DateTime(2026, 12, 27, 16, 0),
        model: batteryModel,
      );
      expect(chargingDecision.profile, GpsTrackingProfile.moving);
    });
  });
}
