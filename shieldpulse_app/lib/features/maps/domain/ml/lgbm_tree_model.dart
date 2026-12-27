import 'dart:convert';
import 'dart:math' as math;

import 'package:cryptography/cryptography.dart';

/// Golden-vector parity record exported alongside a LightGBM model artifact.
class LgbmGoldenVector {
  const LgbmGoldenVector({
    required this.features,
    required this.rawScore,
    required this.calibratedProb,
  });

  final List<double> features;
  final double rawScore;
  final double calibratedProb;

  factory LgbmGoldenVector.fromJson(Map<String, dynamic> json) {
    final rawFeatures = (json['features'] as List<dynamic>)
        .map((v) => (v as num).toDouble())
        .toList(growable: false);
    return LgbmGoldenVector(
      features: rawFeatures,
      rawScore: (json['raw_score'] as num).toDouble(),
      calibratedProb: (json['calibrated_prob'] as num).toDouble(),
    );
  }
}

/// Output of a pure-Dart [LgbmTreeModel] inference call.
class LgbmPrediction {
  const LgbmPrediction({
    required this.rawScore,
    required this.probability,
    required this.threshold,
    required this.modelId,
  });

  final double rawScore;
  final double probability;
  final double threshold;
  final String modelId;

  bool get isPositive => probability >= threshold;
}

class _LgbmNode {
  const _LgbmNode.leaf(this.leafValue)
      : isLeaf = true,
        splitFeature = -1,
        threshold = 0.0,
        defaultLeft = true,
        strictLessThan = false,
        left = null,
        right = null;

  const _LgbmNode.split({
    required this.splitFeature,
    required this.threshold,
    required this.defaultLeft,
    required this.strictLessThan,
    required this.left,
    required this.right,
  })  : isLeaf = false,
        leafValue = 0.0;

  final bool isLeaf;
  final double leafValue;
  final int splitFeature;
  final double threshold;
  final bool defaultLeft;
  final bool strictLessThan;
  final _LgbmNode? left;
  final _LgbmNode? right;

  static _LgbmNode fromJson(Map<String, dynamic> json) {
    if (json.containsKey('leaf_value')) {
      return _LgbmNode.leaf((json['leaf_value'] as num).toDouble());
    }
    final decisionType = (json['decision_type'] as String?) ?? '<=';
    return _LgbmNode.split(
      splitFeature: (json['split_feature'] as num).toInt(),
      threshold: (json['threshold'] as num).toDouble(),
      defaultLeft: (json['default_left'] as bool?) ?? true,
      strictLessThan: decisionType == '<',
      left: _LgbmNode.fromJson(json['left_child'] as Map<String, dynamic>),
      right: _LgbmNode.fromJson(json['right_child'] as Map<String, dynamic>),
    );
  }
}

/// Pure-Dart evaluator for LightGBM v4 binary classification models exported
/// via `booster.dump_model()` with Platt sigmoid calibration.
///
/// Runs 100% locally offline with zero native ML runtime dependencies and
/// zero network calls (preserving ShieldPulse's zero-knowledge architecture).
class LgbmTreeModel {
  LgbmTreeModel._({
    required this.modelId,
    required this.schemaVersion,
    required this.featureNames,
    required this.plattA,
    required this.plattB,
    required this.threshold,
    required this.goldenVectors,
    required List<_LgbmNode> trees,
  }) : _trees = trees;

  final String modelId;
  final int schemaVersion;
  final List<String> featureNames;
  final double plattA;
  final double plattB;
  final double threshold;
  final List<LgbmGoldenVector> goldenVectors;
  final List<_LgbmNode> _trees;

  int get treeCount => _trees.length;
  int get featureCount => featureNames.length;

  /// Computes lowercase hex SHA-256 of [rawJson] UTF-8 bytes and compares it
  /// against [expectedSha256] when provided.
  static Future<bool> verifySha256(
    String rawJson,
    String expectedSha256,
  ) async {
    final digest = await Sha256().hash(utf8.encode(rawJson));
    final actualHex = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return actualHex.toLowerCase() == expectedSha256.trim().toLowerCase();
  }

  /// Parses a bundled ShieldPulse LightGBM JSON envelope.
  ///
  /// Throws [FormatException] if required fields or trees are invalid.
  static LgbmTreeModel fromJsonString(
    String rawJson, {
    List<String>? expectedFeatureNames,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Model JSON root must be an object.');
    }

    final modelId = (decoded['model_id'] as String?)?.trim() ?? '';
    if (modelId.isEmpty) {
      throw const FormatException('Missing model_id.');
    }
    final schemaVersion = (decoded['schema_version'] as num?)?.toInt() ?? 0;
    if (schemaVersion != 1) {
      throw FormatException('Unsupported schema_version: $schemaVersion');
    }

    final featureNames = (decoded['feature_names'] as List<dynamic>)
        .map((e) => e.toString())
        .toList(growable: false);
    if (expectedFeatureNames != null) {
      if (featureNames.length != expectedFeatureNames.length) {
        throw FormatException(
          'Feature count mismatch for $modelId: expected ${expectedFeatureNames.length}, got ${featureNames.length}.',
        );
      }
      for (int i = 0; i < featureNames.length; i++) {
        if (featureNames[i] != expectedFeatureNames[i]) {
          throw FormatException(
            'Feature mismatch at index $i for $modelId: expected ${expectedFeatureNames[i]}, got ${featureNames[i]}.',
          );
        }
      }
    }

    final plattA = (decoded['platt_a'] as num).toDouble();
    final plattB = (decoded['platt_b'] as num).toDouble();
    final threshold = (decoded['threshold'] as num).toDouble();

    final goldenVectors = ((decoded['golden_vectors'] as List<dynamic>?) ??
            const <dynamic>[])
        .map((e) => LgbmGoldenVector.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);

    final List<_LgbmNode> trees;
    final lgbm = decoded['lgbm_model'];
    if (lgbm is Map<String, dynamic>) {
      final treeInfo = lgbm['tree_info'] as List<dynamic>;
      if (treeInfo.isEmpty) {
        throw FormatException('Model $modelId contains zero trees.');
      }
      trees = treeInfo
          .map(
            (t) => _LgbmNode.fromJson(
              (t as Map<String, dynamic>)['tree_structure']
                  as Map<String, dynamic>,
            ),
          )
          .toList(growable: false);
    } else if (decoded['trees'] is List<dynamic>) {
      final rawTrees = decoded['trees'] as List<dynamic>;
      if (rawTrees.isEmpty) {
        throw FormatException('Model $modelId contains zero trees.');
      }
      trees = rawTrees.map((t) {
        final map = t as Map<String, dynamic>;
        final root = map['tree_structure'] is Map<String, dynamic>
            ? map['tree_structure'] as Map<String, dynamic>
            : map;
        return _LgbmNode.fromJson(root);
      }).toList(growable: false);
    } else {
      throw FormatException(
        'Model $modelId missing both lgbm_model.tree_info and trees.',
      );
    }

    return LgbmTreeModel._(
      modelId: modelId,
      schemaVersion: schemaVersion,
      featureNames: featureNames,
      plattA: plattA,
      plattB: plattB,
      threshold: threshold,
      goldenVectors: goldenVectors,
      trees: trees,
    );
  }

  /// Evaluates the tree ensemble and applies Platt sigmoid calibration.
  LgbmPrediction predict(List<double> features) {
    if (features.length != featureNames.length) {
      throw ArgumentError(
        'Expected ${featureNames.length} features for $modelId, got ${features.length}.',
      );
    }

    double rawScore = 0.0;
    for (int i = 0; i < _trees.length; i++) {
      _LgbmNode node = _trees[i];
      while (!node.isLeaf) {
        final val = features[node.splitFeature];
        final bool goLeft;
        if (val.isNaN) {
          goLeft = node.defaultLeft;
        } else if (node.strictLessThan) {
          goLeft = val < node.threshold;
        } else {
          goLeft = val <= node.threshold;
        }
        node = goLeft ? node.left! : node.right!;
      }
      rawScore += node.leafValue;
    }

    final z = (plattA * rawScore + plattB).clamp(-60.0, 60.0);
    final prob = 1.0 / (1.0 + math.exp(-z));
    return LgbmPrediction(
      rawScore: rawScore,
      probability: prob,
      threshold: threshold,
      modelId: modelId,
    );
  }
}
