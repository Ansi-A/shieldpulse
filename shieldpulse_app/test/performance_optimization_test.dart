import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shieldpulse_app/core/crypto/circle_key_exchange.dart';
import 'package:shieldpulse_app/core/storage/secure_storage_service.dart';
import 'package:shieldpulse_app/features/circles/domain/invite_qr_codec.dart';
import 'package:shieldpulse_app/features/maps/domain/ml/on_device_ml_bundle.dart';

class _CountingStorage extends SecureStorageService {
  final Map<String, String> _data = <String, String>{};
  int readCount = 0;
  int writeCount = 0;
  bool failNextRead = false;

  @override
  Future<String?> readIdentityPrivateKey(String userId) async {
    readCount++;
    if (failNextRead) {
      failNextRead = false;
      throw StateError('Simulated Android Keystore transient failure');
    }
    return _data[userId];
  }

  @override
  Future<void> writeIdentityPrivateKey(String userId, String val) async {
    writeCount++;
    _data[userId] = val;
  }
}

class _DiskAssetBundle extends CachingAssetBundle {
  _DiskAssetBundle({this.overrides = const {}});

  final Map<String, String> overrides;
  int loadCount = 0;

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    loadCount++;
    if (overrides.containsKey(key)) {
      return overrides[key]!;
    }
    return File(key).readAsString();
  }

  @override
  Future<ByteData> load(String key) async {
    final bytes = await File(key).readAsBytes();
    return ByteData.sublistView(bytes);
  }
}

void main() {
  group('Batch 1: Isolate-based ML bundle loading, integrity & fallback', () {
    test('loads all 4 models in a background isolate with SHA-256 & golden parity',
        () async {
      final assetBundle = _DiskAssetBundle();
      final sw = Stopwatch()..start();
      final bundle = await OnDeviceMlBundle.loadFromAssets(bundle: assetBundle);
      sw.stop();

      expect(bundle.isReady, isTrue);
      expect(bundle.integrityVerified, isTrue);
      expect(bundle.errorMessage, isNull);
      expect(bundle.gpsQualityModel, isNotNull);
      expect(bundle.geofenceFilterModel, isNotNull);
      expect(bundle.impactDetectorModel, isNotNull);
      expect(bundle.batteryOptimizerModel, isNotNull);

      for (final model in [
        bundle.gpsQualityModel!,
        bundle.geofenceFilterModel!,
        bundle.impactDetectorModel!,
        bundle.batteryOptimizerModel!,
      ]) {
        expect(model.goldenVectors, isNotEmpty);
        for (final gv in model.goldenVectors) {
          final pred = model.predict(gv.features);
          expect((pred.rawScore - gv.rawScore).abs(), lessThan(1e-6));
          expect((pred.probability - gv.calibratedProb).abs(), lessThan(1e-6));
        }
      }
      // ignore: avoid_print
      print('Batch 1 isolate loadFromAssets wall time: ${sw.elapsedMilliseconds}ms');
    });

    test('rejects tampered model JSON via SHA-256 inside isolate', () async {
      final original =
          await File(ShieldPulseMlArtifacts.gpsQualityAssetPath).readAsString();
      final tampered = _DiskAssetBundle(
        overrides: {
          ShieldPulseMlArtifacts.gpsQualityAssetPath: '$original ',
        },
      );

      final bundle = await OnDeviceMlBundle.loadFromAssets(bundle: tampered);
      expect(bundle.isReady, isFalse);
      expect(bundle.integrityVerified, isFalse);
      expect(bundle.gpsQualityModel, isNull);
      expect(bundle.errorMessage, contains('integrity'));
    });

    test('falls back cleanly on malformed JSON without throwing', () async {
      final malformed = _DiskAssetBundle(
        overrides: {
          ShieldPulseMlArtifacts.impactDetectorAssetPath: '{corrupted_json',
        },
      );

      final bundle = await OnDeviceMlBundle.loadFromAssets(bundle: malformed);
      expect(bundle.isReady, isFalse);
      expect(bundle.integrityVerified, isFalse);
      expect(bundle.impactDetectorModel, isNull);
    });
  });

  group('Batch 4: Per-user identity-key cache, isolation, invalidation & retry',
      () {
    test('caches identity per user, deduplicates in-flight, and isolates accounts',
        () async {
      final storage = _CountingStorage();
      final service = CircleKeyExchangeService(secureStorage: storage);

      // Concurrent first lookups for user-a should deduplicate to 1 storage read
      final results = await Future.wait([
        service.ensureIdentityKeyPair('user-a'),
        service.ensureIdentityKeyPair('user-a'),
        service.ensureIdentityKeyPair('user-a'),
      ]);
      expect(storage.readCount, 1);
      expect(storage.writeCount, 1);
      expect(results[0].fingerprint, results[1].fingerprint);
      expect(results[1].fingerprint, results[2].fingerprint);

      // 50 cached lookups hit memory only (0 extra storage reads)
      final sw = Stopwatch()..start();
      for (int i = 0; i < 50; i++) {
        final hit = await service.ensureIdentityKeyPair('user-a');
        expect(hit.fingerprint, results[0].fingerprint);
      }
      sw.stop();
      expect(storage.readCount, 1);
      // ignore: avoid_print
      print(
        'Batch 4 ensureIdentityKeyPair (50 cached calls): '
        'total=${(sw.elapsedMicroseconds / 1000).toStringAsFixed(3)}ms, '
        'avg=${(sw.elapsedMicroseconds / 1000 / 50).toStringAsFixed(4)}ms/call',
      );

      // Different user gets a distinct isolated identity keypair
      final userB = await service.ensureIdentityKeyPair('user-b');
      expect(storage.readCount, 2);
      expect(userB.fingerprint, isNot(equals(results[0].fingerprint)));

      // Clearing cache forces a fresh storage read on next call (logout/switch)
      service.clearCachedIdentity();
      final reloadedA = await service.ensureIdentityKeyPair('user-a');
      expect(storage.readCount, 3);
      expect(reloadedA.fingerprint, results[0].fingerprint);
    });

    test('never caches failed initialization and retries cleanly', () async {
      final storage = _CountingStorage()..failNextRead = true;
      final service = CircleKeyExchangeService(secureStorage: storage);

      await expectLater(
        service.ensureIdentityKeyPair('user-retry'),
        throwsA(isA<StateError>()),
      );
      expect(storage.readCount, 1);

      // Retry succeeds and then caches
      final recovered = await service.ensureIdentityKeyPair('user-retry');
      expect(recovered.fingerprint, isNotEmpty);
      expect(storage.readCount, 2);

      final cached = await service.ensureIdentityKeyPair('user-retry');
      expect(cached.fingerprint, recovered.fingerprint);
      expect(storage.readCount, 2);
    });
  });

  group('Offline QR Pairing Codec', () {
    test('round-trips 32-byte Circle Key bundle and stays backward compatible',
        () {
      final rawKey = List<int>.generate(32, (i) => (i * 7 + 3) & 0xff);
      final encoded = InviteQrCodec.encodeOfflinePairingUri(
        inviteCode: 'sp-8f4k-2m9q',
        circleId: 'circle-abc',
        circleName: 'Family Vault',
        keyVersion: 2,
        circleKeyBytes: rawKey,
        ownerName: 'Muhammad',
      );

      final parsed = InviteQrCodec.parsePayload(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.inviteCode, 'SP-8F4K-2M9Q');
      expect(parsed.circleId, 'circle-abc');
      expect(parsed.circleName, 'Family Vault');
      expect(parsed.keyVersion, 2);
      expect(parsed.ownerName, 'Muhammad');
      expect(parsed.hasOfflineKeyBundle, isTrue);
      expect(parsed.decodeCircleKeyBytes(), rawKey);

      // Legacy plain code still parses cleanly without offline key bundle
      final legacy = InviteQrCodec.parsePayload('SP-1234-ABCD');
      expect(legacy, isNotNull);
      expect(legacy!.inviteCode, 'SP-1234-ABCD');
      expect(legacy.hasOfflineKeyBundle, isFalse);
      expect(legacy.decodeCircleKeyBytes(), isNull);
    });

    test('rejects malformed or wrong-length offline key bundle', () {
      final bad = InviteQrCodec.parsePayload(
        'shieldpulse://join?code=SP-8F4K-2M9Q&cid=c1&key=short',
      );
      expect(bad, isNotNull);
      expect(bad!.inviteCode, 'SP-8F4K-2M9Q');
      expect(bad.hasOfflineKeyBundle, isFalse);
      expect(bad.decodeCircleKeyBytes(), isNull);
    });

    test('signs and round-trips face-to-face direct approval HMAC proof',
        () async {
      final rawKey = List<int>.generate(32, (i) => (i * 11 + 5) & 0xff);
      final proof = await InviteQrCodec.computeDirectApprovalProof(
        ownerKeyEnvelope: '{"sample":"owner-envelope"}',
        circleId: 'circle-f2f',
        inviteCode: 'SP-9A8B-7C6D',
        keyVersion: 1,
        expUnixSeconds: 1800000300,
      );
      expect(proof.length, greaterThanOrEqualTo(43));

      final uri = InviteQrCodec.encodeOfflinePairingUri(
        inviteCode: 'SP-9A8B-7C6D',
        circleId: 'circle-f2f',
        circleName: 'Home Vault',
        keyVersion: 1,
        circleKeyBytes: rawKey,
        directApprovalExp: 1800000300,
        directApprovalProof: proof,
      );
      final parsed = InviteQrCodec.parsePayload(uri);
      expect(parsed, isNotNull);
      expect(parsed!.hasOfflineKeyBundle, isTrue);
      expect(parsed.hasDirectApprovalProof, isTrue);
      expect(parsed.directApprovalExp, 1800000300);
      expect(parsed.directApprovalProof, proof);
    });
  });
}
