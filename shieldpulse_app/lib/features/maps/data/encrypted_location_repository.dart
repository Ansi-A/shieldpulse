import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/crypto/aes_gcm_crypto.dart';
import '../../../core/crypto/circle_key_exchange.dart';
import '../../../core/network/api_client.dart';
import '../../safety/domain/safety_decision_engine.dart';
import '../domain/encrypted_location_models.dart';
import '../domain/safe_zone_models.dart';
import 'location_packet_crypto.dart';

class DecryptedLocationsFetchResult {
  const DecryptedLocationsFetchResult({
    required this.locations,
    this.failedPacketCount = 0,
  });

  final List<DecryptedMemberLocation> locations;
  final int failedPacketCount;
}

/// Repository publishing and decrypting AES-256-GCM circle location packets.
class EncryptedLocationRepository {
  EncryptedLocationRepository({
    required ApiClient apiClient,
    required CircleKeyExchangeService keyExchange,
    required LocationPacketCrypto packetCrypto,
  })  : _apiClient = apiClient,
        _keyExchange = keyExchange,
        _packetCrypto = packetCrypto;

  final ApiClient _apiClient;
  final CircleKeyExchangeService _keyExchange;
  final LocationPacketCrypto _packetCrypto;

  Future<void> publishEncryptedLocation({
    required String userId,
    required String circleId,
    required int keyVersion,
    required RealLocationFix fix,
    double? speedMetersPerSecond,
    double? headingDegrees,
    TravelMode travelMode = TravelMode.unknown,
    double? speedKmh,
    int? batteryPercent,
  }) async {
    final circleKey = await _keyExchange.loadCircleKey(
      userId: userId,
      circleId: circleId,
      keyVersion: keyVersion,
    );
    if (circleKey == null) {
      throw const ApiException(
        message:
            'Circle encryption key is not synced on this device. Open Circles to sync your key first.',
      );
    }

    final encrypted = await _packetCrypto.encryptFix(
      circleId: circleId,
      userId: userId,
      keyVersion: keyVersion,
      fix: fix,
      circleKey: circleKey,
      speedMetersPerSecond: speedMetersPerSecond,
      headingDegrees: headingDegrees,
      travelMode: travelMode,
      speedKmh: speedKmh,
      batteryPercent: batteryPercent,
    );

    await _apiClient.putJson(
      '${AppConfig.apiV1Path}/circles/$circleId/location',
      body: {
        'key_version': keyVersion,
        'algorithm': encrypted.algorithm,
        'nonce': encrypted.nonceBase64,
        'ciphertext': encrypted.ciphertextBase64,
        'mac': encrypted.macBase64,
      },
    );
  }

  Future<DecryptedLocationsFetchResult> fetchDecryptedLocationsDetailed({
    required String currentUserId,
    required String circleId,
  }) async {
    final defaultCircleKey = await _keyExchange.loadCircleKey(
      userId: currentUserId,
      circleId: circleId,
    );
    if (defaultCircleKey == null) {
      throw const ApiException(
        message:
            'Circle encryption key is missing on this device; cannot decrypt member locations.',
      );
    }

    final rawList = await _apiClient.getJsonList(
      '${AppConfig.apiV1Path}/circles/$circleId/locations',
    );

    final decrypted = <DecryptedMemberLocation>[];
    int failedCount = 0;
    for (final item in rawList) {
      try {
        final senderUserId = item['user_id'] as String;
        final keyVersion = (item['key_version'] as num?)?.toInt() ?? 1;
        final circleKey = await _keyExchange.loadCircleKey(
              userId: currentUserId,
              circleId: circleId,
              keyVersion: keyVersion,
            ) ??
            defaultCircleKey;
        final encrypted = EncryptedPayload.fromJson(item);

        final clear = await _packetCrypto.decryptFix(
          circleId: circleId,
          userId: senderUserId,
          keyVersion: keyVersion,
          encrypted: encrypted,
          circleKey: circleKey,
        );

        final updatedAt = DateTime.tryParse(
              (item['updated_at'] as String?) ?? '',
            ) ??
            clear.capturedAt;

        decrypted.add(
          DecryptedMemberLocation(
            circleId: circleId,
            userId: senderUserId,
            fullName: item['full_name'] as String,
            role: item['role'] as String,
            latitude: clear.latitude,
            longitude: clear.longitude,
            accuracyMeters: clear.accuracyMeters,
            capturedAt: clear.capturedAt,
            serverUpdatedAt: updatedAt.toUtc(),
            keyVersion: keyVersion,
            isCurrentUser: senderUserId == currentUserId,
            speedMetersPerSecond: clear.speedMetersPerSecond,
            headingDegrees: clear.headingDegrees,
            travelMode: clear.travelMode,
            speedKmh: clear.speedKmh,
            batteryPercent: clear.batteryPercent,
          ),
        );
      } catch (_) {
        failedCount++;
      }
    }

    return DecryptedLocationsFetchResult(
      locations: decrypted,
      failedPacketCount: failedCount,
    );
  }

  Future<List<DecryptedMemberLocation>> fetchDecryptedLocations({
    required String currentUserId,
    required String circleId,
  }) async {
    final result = await fetchDecryptedLocationsDetailed(
      currentUserId: currentUserId,
      circleId: circleId,
    );
    return result.locations;
  }

  Future<DecryptedMemberLocation?> decryptSinglePacket({
    required String currentUserId,
    required String circleId,
    required Map<String, dynamic> packetJson,
  }) async {
    try {
      final senderUserId = packetJson['user_id'] as String;
      final keyVersion = (packetJson['key_version'] as num?)?.toInt() ?? 1;
      final circleKey = await _keyExchange.loadCircleKey(
            userId: currentUserId,
            circleId: circleId,
            keyVersion: keyVersion,
          ) ??
          await _keyExchange.loadCircleKey(
            userId: currentUserId,
            circleId: circleId,
          );
      if (circleKey == null) return null;
      final encrypted = EncryptedPayload.fromJson(packetJson);

      final clear = await _packetCrypto.decryptFix(
        circleId: circleId,
        userId: senderUserId,
        keyVersion: keyVersion,
        encrypted: encrypted,
        circleKey: circleKey,
      );

      final updatedAt = DateTime.tryParse(
            (packetJson['updated_at'] as String?) ?? '',
          ) ??
          clear.capturedAt;

      return DecryptedMemberLocation(
        circleId: circleId,
        userId: senderUserId,
        fullName: packetJson['full_name'] as String,
        role: packetJson['role'] as String,
        latitude: clear.latitude,
        longitude: clear.longitude,
        accuracyMeters: clear.accuracyMeters,
        capturedAt: clear.capturedAt,
        serverUpdatedAt: updatedAt.toUtc(),
        keyVersion: keyVersion,
        isCurrentUser: senderUserId == currentUserId,
        speedMetersPerSecond: clear.speedMetersPerSecond,
        headingDegrees: clear.headingDegrees,
        travelMode: clear.travelMode,
        speedKmh: clear.speedKmh,
        batteryPercent: clear.batteryPercent,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> stopSharingLocation({required String circleId}) {
    return _apiClient.deleteVoid(
      '${AppConfig.apiV1Path}/circles/$circleId/location',
    );
  }

  /// Requests an immediate on-demand encrypted GPS refresh from a single
  /// active circle member (bypasses their 45s stationary interval when online).
  Future<LiveLocationPingResult> requestMemberLiveLocation({
    required String circleId,
    required String targetUserId,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/$circleId/members/$targetUserId/request-location',
      body: const <String, dynamic>{},
    );
    return LiveLocationPingResult(
      targetOnline: json['target_online'] as bool? ?? true,
      targetSharing: json['target_sharing'] as bool? ?? true,
    );
  }
}

class LiveLocationPingResult {
  const LiveLocationPingResult({
    required this.targetOnline,
    required this.targetSharing,
    this.errorMessage,
  });

  final bool targetOnline;
  final bool targetSharing;
  final String? errorMessage;

  bool get isOk => errorMessage == null;
}

final encryptedLocationRepositoryProvider =
    Provider<EncryptedLocationRepository>((ref) {
  return EncryptedLocationRepository(
    apiClient: ref.read(apiClientProvider),
    keyExchange: ref.read(circleKeyExchangeProvider),
    packetCrypto: ref.read(locationPacketCryptoProvider),
  );
});
