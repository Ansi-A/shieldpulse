import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/aes_gcm_crypto.dart';
import '../../safety/domain/safety_decision_engine.dart';
import '../domain/encrypted_location_models.dart';
import '../domain/safe_zone_models.dart';

/// Encrypts and decrypts real GPS coordinates using AES-256-GCM bound to
/// `(circleId, userId, keyVersion)` via Additional Authenticated Data (AAD).
class LocationPacketCrypto {
  LocationPacketCrypto({required AesGcmCryptoService aesGcm})
      : _aesGcm = aesGcm;

  final AesGcmCryptoService _aesGcm;

  List<int> _buildAad({
    required String circleId,
    required String userId,
    required int keyVersion,
  }) {
    return utf8.encode('$circleId:$userId:v$keyVersion');
  }

  Future<EncryptedPayload> encryptFix({
    required String circleId,
    required String userId,
    required int keyVersion,
    required RealLocationFix fix,
    required SecretKey circleKey,
    double? speedMetersPerSecond,
    double? headingDegrees,
    TravelMode travelMode = TravelMode.unknown,
    double? speedKmh,
    int? batteryPercent,
  }) {
    final payload = DecryptedLocationPayload(
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracyMeters: fix.accuracyMeters,
      capturedAt: fix.capturedAt,
      speedMetersPerSecond: speedMetersPerSecond,
      headingDegrees: headingDegrees,
      travelMode: travelMode,
      speedKmh: speedKmh,
      batteryPercent: batteryPercent,
    );
    return _aesGcm.encryptUtf8(
      plaintext: jsonEncode(payload.toJson()),
      secretKey: circleKey,
      aad: _buildAad(
        circleId: circleId,
        userId: userId,
        keyVersion: keyVersion,
      ),
    );
  }

  Future<DecryptedLocationPayload> decryptFix({
    required String circleId,
    required String userId,
    required int keyVersion,
    required EncryptedPayload encrypted,
    required SecretKey circleKey,
  }) async {
    final plaintext = await _aesGcm.decryptUtf8(
      payload: encrypted,
      secretKey: circleKey,
      aad: _buildAad(
        circleId: circleId,
        userId: userId,
        keyVersion: keyVersion,
      ),
    );
    final decoded = jsonDecode(plaintext) as Map<String, dynamic>;
    return DecryptedLocationPayload.fromJson(decoded);
  }
}

final locationPacketCryptoProvider = Provider<LocationPacketCrypto>((ref) {
  return LocationPacketCrypto(aesGcm: ref.read(aesGcmCryptoProvider));
});
