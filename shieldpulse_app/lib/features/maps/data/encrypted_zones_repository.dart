import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/crypto/aes_gcm_crypto.dart';
import '../../../core/crypto/circle_key_exchange.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/offline_sync_queue.dart';
import '../domain/safe_zone_models.dart';

/// Zero-knowledge repository for Encrypted Safe Zones (boundaries) and
/// Encrypted Circle Alerts (decrypt-then-trigger notifications + offline queue).
class EncryptedZonesRepository {
  EncryptedZonesRepository({
    required ApiClient apiClient,
    required AesGcmCryptoService aesGcm,
    required CircleKeyExchangeService keyExchange,
    required OfflineSyncQueueService offlineQueue,
  })  : _apiClient = apiClient,
        _aesGcm = aesGcm,
        _keyExchange = keyExchange,
        _offlineQueue = offlineQueue;

  final ApiClient _apiClient;
  final AesGcmCryptoService _aesGcm;
  final CircleKeyExchangeService _keyExchange;
  final OfflineSyncQueueService _offlineQueue;

  List<int> _zoneAad(String circleId, int keyVersion) =>
      utf8.encode('zone:$circleId:v$keyVersion');

  List<int> _alertAad(String circleId, String senderUserId, int keyVersion) =>
      utf8.encode('alert:$circleId:$senderUserId:v$keyVersion');

  Future<List<SafeZoneDefinition>> fetchDecryptedZones({
    required String currentUserId,
    required String circleId,
  }) async {
    final defaultCircleKey = await _keyExchange.loadCircleKey(
      userId: currentUserId,
      circleId: circleId,
    );
    if (defaultCircleKey == null) return const [];

    final rawList = await _apiClient.getJsonList(
      '${AppConfig.apiV1Path}/circles/$circleId/zones',
    );
    final decrypted = <SafeZoneDefinition>[];

    for (final item in rawList) {
      try {
        final keyVersion = (item['key_version'] as num?)?.toInt() ?? 1;
        final circleKey = await _keyExchange.loadCircleKey(
              userId: currentUserId,
              circleId: circleId,
              keyVersion: keyVersion,
            ) ??
            defaultCircleKey;
        final encrypted = EncryptedPayload.fromJson(item);
        final clearJson = await _aesGcm.decryptUtf8(
          payload: encrypted,
          secretKey: circleKey,
          aad: _zoneAad(circleId, keyVersion),
        );
        final payload = jsonDecode(clearJson) as Map<String, dynamic>;
        decrypted.add(
          SafeZoneDefinition.fromDecryptedPayload(
            id: item['id'] as String,
            circleId: circleId,
            createdByUserId: item['created_by_user_id'] as String,
            createdByName: (item['created_by_name'] as String?) ?? 'Member',
            keyVersion: keyVersion,
            createdAt: DateTime.tryParse((item['created_at'] as String?) ?? '') ??
                DateTime.now().toUtc(),
            payload: payload,
          ),
        );
      } catch (_) {
        // Ignore zones encrypted with an unrecognized key version.
      }
    }
    return decrypted;
  }

  Future<SafeZoneDefinition> createEncryptedZone({
    required String currentUserId,
    required String circleId,
    required int keyVersion,
    required SafeZoneDefinition draftZone,
  }) async {
    final circleKey = await _keyExchange.loadCircleKey(
      userId: currentUserId,
      circleId: circleId,
      keyVersion: keyVersion,
    );
    if (circleKey == null) {
      throw const ApiException(
        message: 'Circle encryption key is unavailable on this device.',
      );
    }

    final encrypted = await _aesGcm.encryptUtf8(
      plaintext: jsonEncode(draftZone.toEncryptedPayloadJson()),
      secretKey: circleKey,
      aad: _zoneAad(circleId, keyVersion),
    );

    final res = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/$circleId/zones',
      body: {
        'key_version': keyVersion,
        'algorithm': encrypted.algorithm,
        'nonce': encrypted.nonceBase64,
        'ciphertext': encrypted.ciphertextBase64,
        'mac': encrypted.macBase64,
      },
    );

    return SafeZoneDefinition.fromDecryptedPayload(
      id: res['id'] as String,
      circleId: circleId,
      createdByUserId: res['created_by_user_id'] as String,
      createdByName: (res['created_by_name'] as String?) ?? 'You',
      keyVersion: keyVersion,
      createdAt: DateTime.tryParse((res['created_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
      payload: draftZone.toEncryptedPayloadJson(),
    );
  }

  Future<void> deleteZone({
    required String circleId,
    required String zoneId,
  }) {
    return _apiClient.deleteVoid(
      '${AppConfig.apiV1Path}/circles/$circleId/zones/$zoneId',
    );
  }

  static final Random _secureRandom = Random.secure();

  String _generateAlertEventId() {
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final randHex = List<String>.generate(
      6,
      (_) => _secureRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'alt-$ts-$randHex';
  }

  /// Encrypts a notification alert on-device and sends ONLY ciphertext to backend.
  /// Returns `true` if accepted live by the server, `false` if queued offline or skipped.
  Future<bool> publishEncryptedAlert({
    required String senderUserId,
    required String circleId,
    required int keyVersion,
    required String eventType,
    required String title,
    required String body,
    String? zoneName,
    TravelMode? travelMode,
    double? speedKmh,
  }) async {
    final circleKey = await _keyExchange.loadCircleKey(
      userId: senderUserId,
      circleId: circleId,
      keyVersion: keyVersion,
    );
    if (circleKey == null) return false;

    final draft = DecryptedCircleAlert(
      id: '',
      circleId: circleId,
      senderUserId: senderUserId,
      senderFullName: '',
      eventType: eventType,
      title: title,
      body: body,
      zoneName: zoneName,
      travelMode: travelMode,
      speedKmh: speedKmh,
      createdAt: DateTime.now().toUtc(),
    );

    final encrypted = await _aesGcm.encryptUtf8(
      plaintext: jsonEncode(draft.toEncryptedPayloadJson()),
      secretKey: circleKey,
      aad: _alertAad(circleId, senderUserId, keyVersion),
    );

    final path = '${AppConfig.apiV1Path}/circles/$circleId/alerts';
    final requestBody = {
      'client_event_id': _generateAlertEventId(),
      'key_version': keyVersion,
      'algorithm': encrypted.algorithm,
      'nonce': encrypted.nonceBase64,
      'ciphertext': encrypted.ciphertextBase64,
      'mac': encrypted.macBase64,
    };

    try {
      await _apiClient.postJson(path, body: requestBody);
      return true;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        // Queue already-encrypted AES-256-GCM ciphertext for delivery on reconnect.
        await _offlineQueue.enqueue(
          actionType: 'encrypted_alert',
          httpMethod: 'POST',
          endpointPath: path,
          body: requestBody,
        );
        return false;
      }
      rethrow;
    }
  }

  /// Decrypts a single incoming WebSocket `alert.encrypted` packet locally.
  Future<DecryptedCircleAlert?> decryptAlertPacket({
    required String currentUserId,
    required String circleId,
    required Map<String, dynamic> alertJson,
  }) async {
    try {
      final senderUserId = alertJson['sender_user_id'] as String;
      final keyVersion = (alertJson['key_version'] as num?)?.toInt() ?? 1;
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
      final encrypted = EncryptedPayload.fromJson(alertJson);

      final clear = await _aesGcm.decryptUtf8(
        payload: encrypted,
        secretKey: circleKey,
        aad: _alertAad(circleId, senderUserId, keyVersion),
      );
      final payload = jsonDecode(clear) as Map<String, dynamic>;
      return DecryptedCircleAlert.fromDecryptedPayload(
        id: alertJson['id'] as String,
        circleId: circleId,
        senderUserId: senderUserId,
        senderFullName: (alertJson['sender_full_name'] as String?) ?? 'Member',
        createdAt:
            DateTime.tryParse((alertJson['created_at'] as String?) ?? '') ??
                DateTime.now().toUtc(),
        payload: payload,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<DecryptedCircleAlert>> fetchDecryptedAlerts({
    required String currentUserId,
    required String circleId,
    int limit = 25,
  }) async {
    final rawList = await _apiClient.getJsonList(
      '${AppConfig.apiV1Path}/circles/$circleId/alerts?limit=$limit',
    );
    final decrypted = <DecryptedCircleAlert>[];
    for (final item in rawList) {
      final alert = await decryptAlertPacket(
        currentUserId: currentUserId,
        circleId: circleId,
        alertJson: item,
      );
      if (alert != null) {
        decrypted.add(alert);
      }
    }
    return decrypted;
  }
}

final encryptedZonesRepositoryProvider = Provider<EncryptedZonesRepository>(
  (ref) => EncryptedZonesRepository(
    apiClient: ref.read(apiClientProvider),
    aesGcm: ref.read(aesGcmCryptoProvider),
    keyExchange: ref.read(circleKeyExchangeProvider),
    offlineQueue: ref.read(offlineSyncQueueProvider),
  ),
);
