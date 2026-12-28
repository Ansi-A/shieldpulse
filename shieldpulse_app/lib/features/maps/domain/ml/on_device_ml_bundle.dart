import 'dart:isolate';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lgbm_tree_model.dart';

/// Expected schema and integrity pins for bundled on-device LightGBM artifacts.
abstract final class ShieldPulseMlArtifacts {
  static const String gpsQualityAssetPath = 'assets/models/gps_quality_v1.json';
  static const String gpsQualitySha256 =
      '30b75f87469a78bb7ff63bf8008d86247002568f050e97b9875129139c57ccce';
  static const List<String> gpsQualityFeatures = [
    'accuracy_m',
    'reported_speed_mps',
    'speed_accuracy_mps',
    'dt_prev_s',
    'implied_speed_mps',
    'speed_discrepancy_mps',
    'implied_accel_mps2',
    'heading_delta_deg',
    'acc_rolling_mean_3',
    'dist_over_acc_ratio',
  ];

  static const String geofenceFilterAssetPath =
      'assets/models/geofence_filter_v1.json';
  static const String geofenceFilterSha256 =
      'ace341a64a22865aa14ec741b3a6ecd85aafeecee807a56f054ff56537b20285';
  static const List<String> geofenceFilterFeatures = [
    'signed_dist_to_edge_m',
    'signed_dist_over_acc',
    'accuracy_m',
    'gps_quality_prob',
    'consecutive_opposite_count',
    'time_on_opposite_s',
    'radial_velocity_mps',
    'speed_mps',
    'zone_is_polygon',
    'zone_area_log10_m2',
  ];

  static const String impactDetectorAssetPath =
      'assets/models/impact_detector_v1.json';
  static const String impactDetectorSha256 =
      '620d25c7e7d59ad12cecbaf8a6d312deadb824ab11d6c6c75a71595def6b0885';
  static const List<String> impactDetectorFeatures = [
    'peak_acc_g',
    'min_acc_g',
    'mean_acc_g',
    'std_acc_g',
    'max_jerk_g_per_s',
    'impact_energy_g2',
    'freefall_duration_ms',
    'post_impact_std_g',
    'post_impact_mean_g',
    'peak_gyro_rad_s',
    'mean_gyro_rad_s',
    'orientation_change_deg',
    'spike_count_above_2_5g',
    'gps_speed_drop_kmh',
  ];

  static const String batteryOptimizerAssetPath =
      'assets/models/battery_optimizer_v1.json';
  static const String batteryOptimizerSha256 =
      '88d297594585ce058f0939eb53e20394f406e3914eec3b7ef6343d055c2f2a53';
  static const List<String> batteryOptimizerFeatures = [
    'battery_pct',
    'drain_rate_pct_per_hr',
    'estimated_hours_left',
    'is_charging',
    'inside_safe_zone',
    'minutes_stationary',
    'speed_mps',
    'hour_of_day',
    'gps_accuracy_m',
    'journey_active',
  ];
}

/// Verified in-memory bundle of ShieldPulse's on-device LightGBM models.
///
/// Any model may be null if loading fails or in headless tests without
/// asset bundles; all callers fall back cleanly to deterministic rules.
class OnDeviceMlBundle {
  const OnDeviceMlBundle({
    this.gpsQualityModel,
    this.geofenceFilterModel,
    this.impactDetectorModel,
    this.batteryOptimizerModel,
    this.integrityVerified = false,
    this.errorMessage,
  });

  final LgbmTreeModel? gpsQualityModel;
  final LgbmTreeModel? geofenceFilterModel;
  final LgbmTreeModel? impactDetectorModel;
  final LgbmTreeModel? batteryOptimizerModel;
  final bool integrityVerified;
  final String? errorMessage;

  bool get isReady =>
      gpsQualityModel != null &&
      geofenceFilterModel != null &&
      impactDetectorModel != null &&
      batteryOptimizerModel != null &&
      integrityVerified;

  static OnDeviceMlBundle? _cachedDefaultBundle;
  static Future<OnDeviceMlBundle>? _inFlightDefaultLoad;

  @visibleForTesting
  static void clearCacheForTesting() {
    _cachedDefaultBundle = null;
    _inFlightDefaultLoad = null;
  }

  static Future<OnDeviceMlBundle> loadFromAssets({
    AssetBundle? bundle,
    bool bypassCache = false,
  }) async {
    final useDefaultCache = bundle == null && !bypassCache;
    if (useDefaultCache) {
      final cached = _cachedDefaultBundle;
      if (cached != null && cached.isReady) {
        return cached;
      }
      final inFlight = _inFlightDefaultLoad;
      if (inFlight != null) {
        return inFlight;
      }
    }

    final future = _loadFromAssetsInternal(bundle ?? rootBundle);
    if (useDefaultCache) {
      _inFlightDefaultLoad = future;
      try {
        final result = await future;
        if (result.isReady) {
          _cachedDefaultBundle = result;
        }
        return result;
      } finally {
        if (identical(_inFlightDefaultLoad, future)) {
          _inFlightDefaultLoad = null;
        }
      }
    }
    return future;
  }

  static Future<OnDeviceMlBundle> _loadFromAssetsInternal(
    AssetBundle assetBundle,
  ) async {
    try {
      final rawResults = await Future.wait([
        assetBundle.loadString(ShieldPulseMlArtifacts.gpsQualityAssetPath),
        assetBundle.loadString(ShieldPulseMlArtifacts.geofenceFilterAssetPath),
        assetBundle.loadString(ShieldPulseMlArtifacts.impactDetectorAssetPath),
        assetBundle.loadString(
          ShieldPulseMlArtifacts.batteryOptimizerAssetPath,
        ),
      ]);
      final payload = _MlRawPayload(
        gpsRaw: rawResults[0],
        geoRaw: rawResults[1],
        impactRaw: rawResults[2],
        batteryRaw: rawResults[3],
      );

      // Offload all SHA-256 hashing + 2.5 MB JSON decoding + 7,934-node tree
      // construction to a background Dart isolate so the UI thread stays free.
      if (kIsWeb) {
        return await _verifyAndParseBundle(payload);
      }
      return await Isolate.run(() => _verifyAndParseBundle(payload));
    } catch (_) {
      return const OnDeviceMlBundle(
        integrityVerified: false,
        errorMessage:
            'On-device ML models unavailable; using deterministic rules.',
      );
    }
  }
}

class _MlRawPayload {
  const _MlRawPayload({
    required this.gpsRaw,
    required this.geoRaw,
    required this.impactRaw,
    required this.batteryRaw,
  });

  final String gpsRaw;
  final String geoRaw;
  final String impactRaw;
  final String batteryRaw;
}

Future<OnDeviceMlBundle> _verifyAndParseBundle(_MlRawPayload payload) async {
  try {
    final hashChecks = await Future.wait([
      LgbmTreeModel.verifySha256(
        payload.gpsRaw,
        ShieldPulseMlArtifacts.gpsQualitySha256,
      ),
      LgbmTreeModel.verifySha256(
        payload.geoRaw,
        ShieldPulseMlArtifacts.geofenceFilterSha256,
      ),
      LgbmTreeModel.verifySha256(
        payload.impactRaw,
        ShieldPulseMlArtifacts.impactDetectorSha256,
      ),
      LgbmTreeModel.verifySha256(
        payload.batteryRaw,
        ShieldPulseMlArtifacts.batteryOptimizerSha256,
      ),
    ]);
    if (!hashChecks[0] ||
        !hashChecks[1] ||
        !hashChecks[2] ||
        !hashChecks[3]) {
      return const OnDeviceMlBundle(
        integrityVerified: false,
        errorMessage:
            'On-device model integrity check failed; using deterministic rules.',
      );
    }

    final gpsModel = LgbmTreeModel.fromJsonString(
      payload.gpsRaw,
      expectedFeatureNames: ShieldPulseMlArtifacts.gpsQualityFeatures,
    );
    final geoModel = LgbmTreeModel.fromJsonString(
      payload.geoRaw,
      expectedFeatureNames: ShieldPulseMlArtifacts.geofenceFilterFeatures,
    );
    final impactModel = LgbmTreeModel.fromJsonString(
      payload.impactRaw,
      expectedFeatureNames: ShieldPulseMlArtifacts.impactDetectorFeatures,
    );
    final batteryModel = LgbmTreeModel.fromJsonString(
      payload.batteryRaw,
      expectedFeatureNames: ShieldPulseMlArtifacts.batteryOptimizerFeatures,
    );

    return OnDeviceMlBundle(
      gpsQualityModel: gpsModel,
      geofenceFilterModel: geoModel,
      impactDetectorModel: impactModel,
      batteryOptimizerModel: batteryModel,
      integrityVerified: true,
    );
  } catch (_) {
    return const OnDeviceMlBundle(
      integrityVerified: false,
      errorMessage:
          'On-device ML models unavailable; using deterministic rules.',
    );
  }
}

/// Loads and caches the verified on-device LightGBM bundle once per app session.
final onDeviceMlBundleProvider = FutureProvider<OnDeviceMlBundle>((ref) async {
  return OnDeviceMlBundle.loadFromAssets();
});
