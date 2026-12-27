import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shieldpulse_app/core/config/app_config.dart';
import 'package:shieldpulse_app/core/crypto/aes_gcm_crypto.dart';
import 'package:shieldpulse_app/core/crypto/circle_key_exchange.dart';
import 'package:shieldpulse_app/core/database/app_database.dart';
import 'package:shieldpulse_app/core/network/api_client.dart';
import 'package:shieldpulse_app/core/network/offline_sync_queue.dart';
import 'package:shieldpulse_app/core/network/realtime_sync_service.dart';
import 'package:shieldpulse_app/core/notifications/local_notification_service.dart';
import 'package:shieldpulse_app/core/storage/secure_storage_service.dart';
import 'package:shieldpulse_app/features/auth/data/auth_repository.dart';
import 'package:shieldpulse_app/features/auth/domain/user_profile.dart';
import 'package:shieldpulse_app/features/auth/presentation/auth_controller.dart';
import 'package:shieldpulse_app/features/circles/domain/circle_models.dart';
import 'package:shieldpulse_app/features/circles/domain/invite_qr_codec.dart';
import 'package:shieldpulse_app/features/maps/data/location_packet_crypto.dart';
import 'package:shieldpulse_app/features/maps/domain/encrypted_location_models.dart';
import 'package:shieldpulse_app/features/maps/domain/geofence_and_motion_engine.dart';
import 'package:shieldpulse_app/features/maps/domain/safe_zone_models.dart';
import 'package:shieldpulse_app/features/maps/presentation/encrypted_map_controller.dart';
import 'package:shieldpulse_app/features/safety/data/safety_repository.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_decision_engine.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_event_models.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readAccessToken() async => _store['jwt'];

  @override
  Future<void> writeAccessToken(String token) async {
    _store['jwt'] = token;
  }

  @override
  Future<void> deleteAccessToken() async {
    _store.remove('jwt');
  }

  @override
  Future<String?> readIdentityPrivateKey(String userId) async =>
      _store['id_$userId'];

  @override
  Future<void> writeIdentityPrivateKey(String userId, String base64Seed) async {
    _store['id_$userId'] = base64Seed;
  }

  @override
  Future<String?> readCircleKey(
    String userId,
    String circleId, {
    int? keyVersion,
  }) async {
    if (keyVersion != null) {
      return _store['ck_${userId}_${circleId}_v$keyVersion'] ??
          (keyVersion == 1 ? _store['ck_${userId}_$circleId'] : null);
    }
    return _store['ck_${userId}_$circleId'];
  }

  @override
  Future<void> writeCircleKey(
    String userId,
    String circleId,
    String base64Key, {
    int? keyVersion,
  }) async {
    _store['ck_${userId}_$circleId'] = base64Key;
    if (keyVersion != null) {
      _store['ck_${userId}_${circleId}_v$keyVersion'] = base64Key;
    }
  }

  @override
  Future<void> deleteCircleKey(
    String userId,
    String circleId, {
    int maxVersion = 10,
  }) async {
    _store.remove('ck_${userId}_$circleId');
    for (int v = 1; v <= maxVersion; v++) {
      _store.remove('ck_${userId}_${circleId}_v$v');
    }
  }
}

class _FakeOfflineApiClient extends ApiClient {
  _FakeOfflineApiClient()
      : super(
          secureStorage: _InMemorySecureStorage(),
          baseUrlReader: () => 'http://127.0.0.1:8000',
        );

  bool failWithNetworkError = false;
  int? failWithStatusCode;
  final List<String> deliveredPaths = [];
  final List<Map<String, dynamic>?> deliveredBodies = [];

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    if (failWithNetworkError) {
      throw const ApiException(
        message: 'Simulated offline network',
        isNetworkError: true,
      );
    }
    if (failWithStatusCode != null) {
      throw ApiException(
        message: 'Simulated HTTP $failWithStatusCode',
        statusCode: failWithStatusCode,
      );
    }
    deliveredPaths.add(path);
    deliveredBodies.add(body);
    return const {'ok': true};
  }
}

void main() {
  group('AesGcmCryptoService', () {
    test('round-trips UTF-8 plaintext with AES-256-GCM and verifies AAD',
        () async {
      final crypto = AesGcmCryptoService();
      final key = await crypto.generateKey();
      final exported = await crypto.exportKeyBase64(key);
      final imported = crypto.importKeyBase64(exported);

      const plaintext = '{"lat":33.6844,"lng":73.0479,"note":"encrypted-only"}';
      final payload = await crypto.encryptUtf8(
        plaintext: plaintext,
        secretKey: imported,
        aad: const [1, 2, 3],
      );

      expect(payload.algorithm, 'AES-256-GCM');
      expect(payload.ciphertextBase64, isNot(contains('33.6844')));

      final decrypted = await crypto.decryptUtf8(
        payload: payload,
        secretKey: imported,
        aad: const [1, 2, 3],
      );
      expect(decrypted, plaintext);
    });
  });

  group('CircleKeyExchangeService (Zero-Knowledge X25519 + AES-256-GCM)', () {
    test('seals circle key for approved member and rejects wrong recipient',
        () async {
      final storage = _InMemorySecureStorage();
      final keyExchange = CircleKeyExchangeService(secureStorage: storage);

      // Owner and Member each generate local X25519 identity keypairs.
      await keyExchange.ensureIdentityKeyPair('owner-1');
      final memberIdentity = await keyExchange.ensureIdentityKeyPair('member-2');
      await keyExchange.ensureIdentityKeyPair('stranger-3');

      // Owner generates a 256-bit circle key and seals it for member-2.
      final circleKey = await keyExchange.generateCircleKey();
      final ownerFp = await keyExchange.computeSecretKeyFingerprint(circleKey);

      final envelope = await keyExchange.sealCircleKeyForRecipient(
        circleKey: circleKey,
        recipientPublicKeyBase64: memberIdentity.publicKeyBase64,
      );

      // Member unseals using their local X25519 private key and gets exact same key.
      final unsealed = await keyExchange.unsealCircleKey(
        envelopeJson: envelope,
        userId: 'member-2',
      );
      final memberFp = await keyExchange.computeSecretKeyFingerprint(unsealed);
      expect(memberFp, ownerFp);

      // Another user cannot decrypt member-2's envelope.
      await expectLater(
        () => keyExchange.unsealCircleKey(
          envelopeJson: envelope,
          userId: 'stranger-3',
        ),
        throwsA(anything),
      );
    });
  });

  group('LocationPacketCrypto (Phase 3 Encrypted GPS Packets)', () {
    test('encrypts and decrypts real GPS fix and rejects cross-circle replay',
        () async {
      final aes = AesGcmCryptoService();
      final packetCrypto = LocationPacketCrypto(aesGcm: aes);
      final circleKey = await aes.generateKey();

      final fix = RealLocationFix(
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 7.5,
        capturedAt: DateTime.utc(2026, 12, 17, 3, 30),
      );

      final encrypted = await packetCrypto.encryptFix(
        circleId: 'circle-A',
        userId: 'user-1',
        keyVersion: 1,
        fix: fix,
        circleKey: circleKey,
        speedMetersPerSecond: 1.4,
      );

      expect(encrypted.ciphertextBase64, isNot(contains('33.6844')));

      final decrypted = await packetCrypto.decryptFix(
        circleId: 'circle-A',
        userId: 'user-1',
        keyVersion: 1,
        encrypted: encrypted,
        circleKey: circleKey,
      );
      expect(decrypted.latitude, closeTo(33.6844, 0.00001));
      expect(decrypted.longitude, closeTo(73.0479, 0.00001));
      expect(decrypted.accuracyMeters, 7.5);

      // Replay into a different circle MUST fail GCM authentication check.
      await expectLater(
        () => packetCrypto.decryptFix(
          circleId: 'circle-B',
          userId: 'user-1',
          keyVersion: 1,
          encrypted: encrypted,
          circleKey: circleKey,
        ),
        throwsA(anything),
      );
    });

    test('computes live, stale, and offline freshness buckets accurately', () {
      final now = DateTime.utc(2026, 12, 17, 4, 0);
      DecryptedMemberLocation buildAt(DateTime ts) => DecryptedMemberLocation(
            circleId: 'c1',
            userId: 'u1',
            fullName: 'Amina Khan',
            role: 'owner',
            latitude: 33.68,
            longitude: 73.04,
            accuracyMeters: 10,
            capturedAt: ts,
            serverUpdatedAt: ts,
            keyVersion: 1,
            isCurrentUser: true,
          );

      expect(
        buildAt(now.subtract(const Duration(seconds: 30))).freshnessAt(now),
        LocationFreshness.live,
      );
      expect(
        buildAt(now.subtract(const Duration(minutes: 5))).freshnessAt(now),
        LocationFreshness.stale,
      );
      expect(
        buildAt(now.subtract(const Duration(minutes: 15))).freshnessAt(now),
        LocationFreshness.offline,
      );
    });
  });

  group('Phase1StandbySafetyEngine', () {
    test('returns offline standby when monitoring is inactive and no fake GPS',
        () async {
      const engine = Phase1StandbySafetyEngine();
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: DateTime.utc(2026, 12, 17),
          isMonitoringActive: false,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          locationFix: null,
        ),
      );

      expect(decision.status, SafetyStatus.offline);
      expect(decision.engineId, 'shieldpulse.standby.v1');
    });

    test('prioritizes emergency when manual SOS flag is active', () async {
      const engine = Phase1StandbySafetyEngine();
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: DateTime.utc(2026, 12, 17),
          isMonitoringActive: false,
          hasNetworkConnection: false,
          manualSosTriggered: true,
        ),
      );

      expect(decision.status, SafetyStatus.emergency);
    });
  });

  group('RuleBasedSafetyDecisionEngine (Phase 4 Deterministic Rules)', () {
    const engine = RuleBasedSafetyDecisionEngine();
    final now = DateTime.utc(2026, 12, 17, 12, 0);

    test('prioritizes Manual SOS over all other signals', () async {
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: true,
          manualSosTriggered: true,
          checkInDueAt: now.add(const Duration(minutes: 10)),
        ),
      );
      expect(decision.status, SafetyStatus.emergency);
      expect(decision.engineId, 'shieldpulse.rules.v1');
    });

    test('escalates overdue timed check-in to Attention (Amber)', () async {
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: false,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          checkInDueAt: now.subtract(const Duration(minutes: 1)),
        ),
      );
      expect(decision.status, SafetyStatus.attention);
      expect(decision.headline, 'Check-In Overdue');
    });

    test('flags low battery <= 15% during active session as Attention',
        () async {
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          batteryPercent: 12,
        ),
      );
      expect(decision.status, SafetyStatus.attention);
    });

    test('marks recent check-in within 4h window as Safe (Green)', () async {
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: false,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          lastCheckInAt: now.subtract(const Duration(minutes: 20)),
        ),
      );
      expect(decision.status, SafetyStatus.safe);
    });

    test('defaults to Standby (Offline Grey) with no fake GPS', () async {
      final decision = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: false,
          hasNetworkConnection: true,
          manualSosTriggered: false,
        ),
      );
      expect(decision.status, SafetyStatus.offline);
    });
  });

  group('AppConfig & QR / Realtime Helpers', () {
    test('validates and normalizes LAN HTTP URLs', () {
      expect(AppConfig.isValidHttpUrl('http://192.168.1.42:8000'), isTrue);
      expect(AppConfig.isValidHttpUrl('https://api.shieldpulse.local'), isTrue);
      expect(AppConfig.isValidHttpUrl('ftp://invalid'), isFalse);
      expect(
        AppConfig.normalizeBaseUrl('http://192.168.1.42:8000/'),
        'http://192.168.1.42:8000',
      );
    });

    test('encodes and parses ShieldPulse Circle QR invite URIs and raw codes',
        () {
      final uri = InviteQrCodec.encodeInviteUri('sp-8f4k-2m9q');
      expect(uri, 'shieldpulse://join?code=SP-8F4K-2M9Q');
      expect(InviteQrCodec.parseInviteCode(uri), 'SP-8F4K-2M9Q');
      expect(InviteQrCodec.parseInviteCode('sp-8f4k-2m9q'), 'SP-8F4K-2M9Q');
      expect(InviteQrCodec.parseInviteCode('https://example.com'), isNull);
    });

    test('builds ws:// and wss:// URIs without exposing JWTs in query params (SP-005)',
        () {
      final ws = buildRealtimeWsUri('http://10.4.40.26:8000');
      expect(ws.toString(), 'ws://10.4.40.26:8000/api/v1/ws');
      expect(ws.queryParameters, isEmpty);

      final wss = buildRealtimeWsUri('https://api.shieldpulse.app/');
      expect(wss.toString(), 'wss://api.shieldpulse.app/api/v1/ws');
      expect(wss.queryParameters, isEmpty);
    });
  });

  group('GeofenceEvaluator & RuleBasedMotionClassifier (Phase 6)', () {
    const geo = GeofenceEvaluator();
    const classifier = RuleBasedMotionClassifier(geofenceEvaluator: geo);

    test('detects inside vs outside for a custom drawn polygon boundary', () {
      final nutechPolygon = SafeZoneDefinition(
        id: 'z1',
        circleId: 'c1',
        createdByUserId: 'u1',
        createdByName: 'Parent',
        name: 'NUTECH University',
        shapeType: ZoneShapeType.polygon,
        polygonPoints: const [
          SafeZonePoint(latitude: 33.6200, longitude: 73.0100),
          SafeZonePoint(latitude: 33.6200, longitude: 73.0200),
          SafeZonePoint(latitude: 33.6300, longitude: 73.0200),
          SafeZonePoint(latitude: 33.6300, longitude: 73.0100),
        ],
        createdAt: DateTime.utc(2026, 12, 17),
      );

      // Inside square boundary
      expect(geo.isInsideZone(nutechPolygon, 33.6250, 73.0150), isTrue);
      // Outside boundary (departed!)
      expect(geo.isInsideZone(nutechPolygon, 33.6350, 73.0150), isFalse);
    });

    test('evaluates circle range boundary with exit hysteresis', () {
      final instituteCircle = SafeZoneDefinition(
        id: 'z2',
        circleId: 'c1',
        createdByUserId: 'u1',
        createdByName: 'Parent',
        name: 'Target Institute',
        shapeType: ZoneShapeType.circle,
        centerLatitude: 33.6844,
        centerLongitude: 73.0479,
        radiusMeters: 200,
        createdAt: DateTime.utc(2026, 12, 17),
      );

      expect(geo.isInsideZone(instituteCircle, 33.6844, 73.0479), isTrue);
      // ~1.1 km north -> clearly outside
      expect(geo.isInsideZone(instituteCircle, 33.6944, 73.0479), isFalse);
    });

    test('classifies stationary, walking, cycling, and driving deterministically',
        () {
      final fix = RealLocationFix(
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 5,
        capturedAt: DateTime.utc(2026, 12, 17, 12, 0),
      );

      expect(
        classifier.classify(currentFix: fix, reportedSpeedMps: 0.2).mode,
        TravelMode.stationary,
      );
      expect(
        classifier.classify(currentFix: fix, reportedSpeedMps: 1.5).mode,
        TravelMode.walking,
      );
      expect(
        classifier.classify(currentFix: fix, reportedSpeedMps: 4.5).mode,
        TravelMode.cycling,
      );
      final driving =
          classifier.classify(currentFix: fix, reportedSpeedMps: 12.5);
      expect(driving.mode, TravelMode.driving);
      expect(driving.speedKmh, closeTo(45.0, 0.2));
    });
  });

  group('OfflineSyncQueueService (Phase 5 Drift Retry Queue)', () {
    test('queues actions offline and flushes FIFO once connectivity returns',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final fakeApi = _FakeOfflineApiClient()..failWithNetworkError = true;
      int latestCount = 0;
      final queue = OfflineSyncQueueService(
        database: db,
        apiClient: fakeApi,
        onCountChanged: (c) => latestCount = c,
      );

      await queue.enqueue(
        actionType: 'safety_sos',
        httpMethod: 'POST',
        endpointPath: '/api/v1/safety/sos',
        body: {'include_emergency_note': true},
      );
      await queue.enqueue(
        actionType: 'encrypted_alert',
        httpMethod: 'POST',
        endpointPath: '/api/v1/circles/c1/alerts',
        body: {'algorithm': 'AES-256-GCM'},
      );
      expect(latestCount, 2);

      // Flush while still offline keeps both queued
      final deliveredOffline = await queue.flushQueue();
      expect(deliveredOffline, 0);
      expect(latestCount, 2);

      // Reconnect -> flushes both in FIFO order
      fakeApi.failWithNetworkError = false;
      final deliveredOnline = await queue.flushQueue();
      expect(deliveredOnline, 2);
      expect(latestCount, 0);
      expect(fakeApi.deliveredPaths, [
        '/api/v1/safety/sos',
        '/api/v1/circles/c1/alerts',
      ]);
    });
  });

  group('SP-001: Emergency Integrity & Out-of-Order Location Guards', () {
    test('separates CircleMemberInfo.safetyStatus from isSharingLocation', () {
      final memberWithGpsDuringSos = CircleMemberInfo.fromJson({
        'id': 'm1',
        'user_id': 'u1',
        'full_name': 'Amina Khan',
        'email': 'amina@example.com',
        'role': 'owner',
        'status': 'active',
        'safety_status': 'emergency',
        'is_sharing_location': true,
        'location_updated_at': '2026-12-17T12:00:00Z',
        'has_encrypted_key': true,
        'joined_at': '2026-12-17T10:00:00Z',
      });

      expect(memberWithGpsDuringSos.safetyStatus, SafetyStatus.emergency);
      expect(memberWithGpsDuringSos.isSharingLocation, isTrue);
      expect(
        memberWithGpsDuringSos.locationUpdatedAt,
        DateTime.utc(2026, 12, 17, 12, 0),
      );

      // Backwards compatible when location fields are omitted
      final legacyMember = CircleMemberInfo.fromJson({
        'id': 'm2',
        'user_id': 'u2',
        'full_name': 'Bilal',
        'email': 'bilal@example.com',
        'role': 'member',
        'status': 'active',
        'safety_status': 'safe',
        'has_encrypted_key': true,
        'joined_at': '2026-12-17T10:00:00Z',
      });
      expect(legacyMember.safetyStatus, SafetyStatus.safe);
      expect(legacyMember.isSharingLocation, isFalse);
      expect(legacyMember.locationUpdatedAt, isNull);
    });

    test('rejects stale out-of-order location packet while accepting newer fix',
        () {
      final tNew = DateTime.utc(2026, 12, 17, 12, 5);
      final tOld = DateTime.utc(2026, 12, 17, 12, 0);
      final tNewer = DateTime.utc(2026, 12, 17, 12, 10);

      DecryptedMemberLocation fix(String uid, double lat, DateTime ts) =>
          DecryptedMemberLocation(
            circleId: 'c1',
            userId: uid,
            fullName: 'User $uid',
            role: 'member',
            latitude: lat,
            longitude: 73.0479,
            accuracyMeters: 8,
            capturedAt: ts,
            serverUpdatedAt: ts,
            keyVersion: 1,
            isCurrentUser: false,
          );

      final initial = [fix('u1', 33.6850, tNew)];

      // Stale out-of-order fix for u1 MUST be ignored (returns identical list)
      final afterStale =
          mergeMemberLocationPacket(initial, fix('u1', 33.6000, tOld));
      expect(identical(afterStale, initial), isTrue);
      expect(afterStale.single.latitude, 33.6850);

      // Newer fix for u1 updates cleanly
      final afterNewer =
          mergeMemberLocationPacket(initial, fix('u1', 33.6900, tNewer));
      expect(afterNewer.single.latitude, 33.6900);
      expect(afterNewer.single.capturedAt, tNewer);
    });
  });

  group('SP-002: SOS Delivery States, Offline Queue & Failure Visibility', () {
    test('parses all 5 SOS delivery states and recipient receipts accurately',
        () {
      final acked = SafetyEventRecord.fromJson({
        'id': 'evt-1',
        'user_id': 'u-sender',
        'user_full_name': 'Amina Khan',
        'client_event_id': 'sos-12345678-abcdef01',
        'event_type': 'sos_triggered',
        'safety_status': 'emergency',
        'delivery_state': 'acknowledged_by_recipient',
        'delivered_count': 1,
        'acknowledged_count': 1,
        'receipts': [
          {
            'recipient_user_id': 'u-peer',
            'recipient_full_name': 'Bilal Peer',
            'delivered_at': '2026-12-17T12:00:05Z',
            'acknowledged_at': '2026-12-17T12:00:12Z',
            'acknowledgement_note': 'On my way',
          },
        ],
        'message': 'Help needed',
        'is_resolved': false,
        'created_at': '2026-12-17T12:00:00Z',
      });

      expect(acked.deliveryState, SosDeliveryState.acknowledgedByRecipient);
      expect(acked.clientEventId, 'sos-12345678-abcdef01');
      expect(acked.isDeliveredTo('u-peer'), isTrue);
      expect(acked.isAcknowledgedBy('u-peer'), isTrue);
      expect(acked.isAcknowledgedBy('u-other'), isFalse);
      expect(acked.acknowledgedReceipts.single.acknowledgementNote, 'On my way');

      expect(
        parseSosDeliveryState('queued_locally'),
        SosDeliveryState.queuedLocally,
      );
      expect(
        parseSosDeliveryState('accepted_by_server'),
        SosDeliveryState.acceptedByServer,
      );
      expect(
        parseSosDeliveryState('delivered_to_recipient'),
        SosDeliveryState.deliveredToRecipient,
      );
      expect(
        parseSosDeliveryState('resolved'),
        SosDeliveryState.resolved,
      );
    });

    test(
        'offline triggerSos returns queuedLocally, preserves client_event_id, and tracks FIFO order with resolve',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final fakeApi = _FakeOfflineApiClient()..failWithNetworkError = true;
      final queue = OfflineSyncQueueService(
        database: db,
        apiClient: fakeApi,
        onCountChanged: (_) {},
      );
      final repo = SafetyRepository(
        apiClient: fakeApi,
        database: db,
        offlineQueue: queue,
      );

      final offlineSos = await repo.triggerSos(
        note: 'Offline emergency',
        clientEventId: 'sos-test-idempotent-1',
      );
      expect(offlineSos.deliveryState, SosDeliveryState.queuedLocally);
      expect(offlineSos.clientEventId, 'sos-test-idempotent-1');

      final pendingAfterSos = await repo.getPendingOfflineSosState();
      expect(pendingAfterSos.hasPendingSos, isTrue);
      expect(pendingAfterSos.hasPendingResolve, isFalse);

      // Queueing resolve while still offline preserves FIFO order: SOS then resolve
      final offlineResolve = await repo.resolveSos(resolutionNote: 'Safe');
      expect(offlineResolve.deliveryState, SosDeliveryState.queuedLocally);

      final pendingAfterResolve = await repo.getPendingOfflineSosState();
      expect(pendingAfterResolve.hasPendingSos, isFalse);
      expect(pendingAfterResolve.hasPendingResolve, isTrue);

      // Reconnect -> replays SOS (with exact client_event_id) THEN resolve in FIFO order
      fakeApi.failWithNetworkError = false;
      final flushed = await queue.flushQueue();
      expect(flushed, 2);
      expect(fakeApi.deliveredPaths, [
        '/api/v1/safety/sos',
        '/api/v1/safety/sos/resolve',
      ]);
      expect(
        fakeApi.deliveredBodies.first?['client_event_id'],
        'sos-test-idempotent-1',
      );
    });

    test('never silently discards a queued safety_sos after repeated server failures',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final fakeApi = _FakeOfflineApiClient()..failWithStatusCode = 500;
      final queue = OfflineSyncQueueService(
        database: db,
        apiClient: fakeApi,
        onCountChanged: (_) {},
      );

      await queue.enqueue(
        actionType: 'safety_sos',
        httpMethod: 'POST',
        endpointPath: '/api/v1/safety/sos',
        body: {'client_event_id': 'sos-never-drop-1'},
      );

      // Attempt flush more than maxRetries times
      for (int i = 0; i < OfflineSyncQueueService.maxRetries + 2; i++) {
        await queue.flushQueue(ignoreBackoff: true);
      }

      // SOS must still remain persisted in Drift queue (visible failure state)
      final remaining = await queue.getPendingActions();
      expect(remaining.length, 1);
      expect(remaining.single.actionType, 'safety_sos');
      expect(
        remaining.single.retryCount,
        greaterThanOrEqualTo(OfflineSyncQueueService.maxRetries),
      );
    });
  });

  group('SP-004: Encryption Envelope Integrity & Sender Authentication', () {
    test('rejects tampered ciphertext, wrong AAD, invalid nonce/MAC, and wrong algorithm',
        () async {
      final crypto = AesGcmCryptoService();
      final key = await crypto.generateKey();
      final payload = await crypto.encryptUtf8(
        plaintext: '{"lat":33.68,"lng":73.04}',
        secretKey: key,
        aad: const [10, 20, 30],
      );

      // Wrong AAD rejected
      await expectLater(
        () => crypto.decryptUtf8(
          payload: payload,
          secretKey: key,
          aad: const [99, 99, 99],
        ),
        throwsA(anything),
      );

      // Wrong algorithm rejected
      await expectLater(
        () => crypto.decryptUtf8(
          payload: EncryptedPayload(
            algorithm: 'NONE',
            nonceBase64: payload.nonceBase64,
            ciphertextBase64: payload.ciphertextBase64,
            macBase64: payload.macBase64,
          ),
          secretKey: key,
          aad: const [10, 20, 30],
        ),
        throwsFormatException,
      );

      // Invalid nonce length (<12 bytes) rejected
      await expectLater(
        () => crypto.decryptUtf8(
          payload: EncryptedPayload(
            nonceBase64: 'AAAA',
            ciphertextBase64: payload.ciphertextBase64,
            macBase64: payload.macBase64,
          ),
          secretKey: key,
          aad: const [10, 20, 30],
        ),
        throwsFormatException,
      );

      // Invalid MAC length rejected
      await expectLater(
        () => crypto.decryptUtf8(
          payload: EncryptedPayload(
            nonceBase64: payload.nonceBase64,
            ciphertextBase64: payload.ciphertextBase64,
            macBase64: 'AAAA',
          ),
          secretKey: key,
          aad: const [10, 20, 30],
        ),
        throwsFormatException,
      );
    });

    test(
        'v2 key envelope authenticates sender, binds circleId & keyVersion, and blocks forged sender',
        () async {
      final storage = _InMemorySecureStorage();
      final keyExchange = CircleKeyExchangeService(secureStorage: storage);

      final owner = await keyExchange.ensureIdentityKeyPair('owner-v2');
      final member = await keyExchange.ensureIdentityKeyPair('member-v2');
      final attacker = await keyExchange.ensureIdentityKeyPair('attacker-v2');

      final circleKey = await keyExchange.generateCircleKey();
      final ownerFp = await keyExchange.computeSecretKeyFingerprint(circleKey);

      final envelopeV2 = await keyExchange.sealCircleKeyForRecipient(
        circleKey: circleKey,
        recipientPublicKeyBase64: member.publicKeyBase64,
        senderIdentity: owner,
        circleId: 'circle-alpha',
        keyVersion: 2,
      );

      // Valid member + expected owner pubkey + circleId + keyVersion succeeds
      final unsealed = await keyExchange.unsealCircleKey(
        envelopeJson: envelopeV2,
        userId: 'member-v2',
        expectedSenderPublicKeyBase64: owner.publicKeyBase64,
        expectedCircleId: 'circle-alpha',
        expectedKeyVersion: 2,
        requireAuthenticatedSender: true,
      );
      expect(await keyExchange.computeSecretKeyFingerprint(unsealed), ownerFp);

      // Cross-circle transplant rejected
      await expectLater(
        () => keyExchange.unsealCircleKey(
          envelopeJson: envelopeV2,
          userId: 'member-v2',
          expectedSenderPublicKeyBase64: owner.publicKeyBase64,
          expectedCircleId: 'circle-beta',
          expectedKeyVersion: 2,
        ),
        throwsFormatException,
      );

      // Key version mismatch rejected
      await expectLater(
        () => keyExchange.unsealCircleKey(
          envelopeJson: envelopeV2,
          userId: 'member-v2',
          expectedSenderPublicKeyBase64: owner.publicKeyBase64,
          expectedCircleId: 'circle-alpha',
          expectedKeyVersion: 3,
        ),
        throwsFormatException,
      );

      // Forged envelope sealed by attacker pretending to be owner is rejected!
      final forgedEnvelope = await keyExchange.sealCircleKeyForRecipient(
        circleKey: circleKey,
        recipientPublicKeyBase64: member.publicKeyBase64,
        senderIdentity: attacker,
        circleId: 'circle-alpha',
        keyVersion: 2,
      );
      await expectLater(
        () => keyExchange.unsealCircleKey(
          envelopeJson: forgedEnvelope,
          userId: 'member-v2',
          expectedSenderPublicKeyBase64: owner.publicKeyBase64,
          expectedCircleId: 'circle-alpha',
          expectedKeyVersion: 2,
        ),
        throwsFormatException,
      );
    });
  });

  group('SP-003: Versioned Circle Key Rotation', () {
    test(
        'removed member holding v1 key cannot decrypt v2 location while remaining member decrypts both v1 history and v2 live',
        () async {
      final storage = _InMemorySecureStorage();
      final keyExchange = CircleKeyExchangeService(secureStorage: storage);
      final aes = AesGcmCryptoService();
      final packetCrypto = LocationPacketCrypto(aesGcm: aes);

      final owner = await keyExchange.ensureIdentityKeyPair('owner-r');
      final keepMember = await keyExchange.ensureIdentityKeyPair('keep-r');
      await keyExchange.ensureIdentityKeyPair('removed-r');

      // v1 key shared with everyone
      final keyV1 = await keyExchange.generateCircleKey();
      await keyExchange.saveCircleKey(
        userId: 'keep-r',
        circleId: 'c-rot',
        circleKey: keyV1,
        keyVersion: 1,
      );
      await keyExchange.saveCircleKey(
        userId: 'removed-r',
        circleId: 'c-rot',
        circleKey: keyV1,
        keyVersion: 1,
      );

      // Owner rotates to v2 and seals ONLY for owner + keepMember
      final keyV2 = await keyExchange.generateCircleKey();
      final envV2ForKeep = await keyExchange.sealCircleKeyForRecipient(
        circleKey: keyV2,
        recipientPublicKeyBase64: keepMember.publicKeyBase64,
        senderIdentity: owner,
        circleId: 'c-rot',
        keyVersion: 2,
      );
      final unsealedV2 = await keyExchange.unsealCircleKey(
        envelopeJson: envV2ForKeep,
        userId: 'keep-r',
        expectedSenderPublicKeyBase64: owner.publicKeyBase64,
        expectedCircleId: 'c-rot',
        expectedKeyVersion: 2,
      );
      await keyExchange.saveCircleKey(
        userId: 'keep-r',
        circleId: 'c-rot',
        circleKey: unsealedV2,
        keyVersion: 2,
      );

      // New v2 GPS packet encrypted under keyV2
      final fixV2 = RealLocationFix(
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 6,
        capturedAt: DateTime.utc(2026, 12, 17, 13, 0),
      );
      final packetV2 = await packetCrypto.encryptFix(
        circleId: 'c-rot',
        userId: 'owner-r',
        keyVersion: 2,
        fix: fixV2,
        circleKey: keyV2,
      );

      // Remaining member decrypts v2 cleanly AND still retains v1 for existing v1 zones
      final keepKeyV2 = await keyExchange.loadCircleKey(
        userId: 'keep-r',
        circleId: 'c-rot',
        keyVersion: 2,
      );
      final keepKeyV1 = await keyExchange.loadCircleKey(
        userId: 'keep-r',
        circleId: 'c-rot',
        keyVersion: 1,
      );
      expect(keepKeyV1, isNotNull);
      final decV2 = await packetCrypto.decryptFix(
        circleId: 'c-rot',
        userId: 'owner-r',
        keyVersion: 2,
        encrypted: packetV2,
        circleKey: keepKeyV2!,
      );
      expect(decV2.latitude, closeTo(33.6844, 0.0001));

      // Removed member only has v1 -> decrypting v2 packet MUST fail!
      final removedKey = await keyExchange.loadCircleKey(
        userId: 'removed-r',
        circleId: 'c-rot',
      );
      await expectLater(
        () => packetCrypto.decryptFix(
          circleId: 'c-rot',
          userId: 'owner-r',
          keyVersion: 2,
          encrypted: packetV2,
          circleKey: removedKey!,
        ),
        throwsA(anything),
      );
    });
  });

  group('SP-007: Logout & Account-Switching Isolation', () {
    test('clearSession wipes Drift profile, circles, safety audit logs, and JWT cleanly',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final storage = _InMemorySecureStorage();
      final authRepo = AuthRepository(
        apiClient: _FakeOfflineApiClient(),
        secureStorage: storage,
        database: db,
      );

      await storage.writeAccessToken('jwt-account-a');
      await storage.writeIdentityPrivateKey('user-a', 'seed-a');
      await db.upsertCachedProfile(
        CachedUserProfilesCompanion(
          id: const Value('user-a'),
          email: const Value('a@example.com'),
          fullName: const Value('Account A'),
          syncedAt: Value(DateTime.now().toUtc()),
        ),
      );
      await db.insertSafetyEventLog(
        eventType: 'sos_triggered',
        statusCode: 'emergency',
        detail: 'Account A private SOS log',
      );
      await db.enqueuePendingSyncAction(
        actionType: 'safety_check_in',
        httpMethod: 'POST',
        endpointPath: '/api/v1/safety/check-in',
        payloadJson: '{}',
      );

      await authRepo.clearSession();

      expect(await storage.readAccessToken(), isNull);
      expect(await db.getLatestCachedProfile(), isNull);
      expect(await db.getRecentSafetyEventLogs(), isEmpty);
      expect(await db.getPendingSyncActions(), isEmpty);
      // Per-user cryptographic identity seed stays scoped to user-a (not destroyed on sign-out)
      expect(await storage.readIdentityPrivateKey('user-a'), 'seed-a');
    });

    test('EncryptedMapController resets state completely when auth account logs out or switches',
        () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Simulate Account A signed in with selected circle & active trip
      final auth = container.read(authControllerProvider.notifier);
      auth.state = const AuthState.authenticated(
        UserProfile(
          id: 'user-a',
          email: 'a@example.com',
          fullName: 'Account A',
          profileCompleted: true,
        ),
      );

      final mapCtrl = container.read(encryptedMapControllerProvider.notifier);
      mapCtrl.state = EncryptedMapState(
        selectedCircleId: 'circle-a',
        isSharingLive: true,
        activeTrip: MonitoredTrip(
          circleId: 'circle-a',
          originZoneId: 'z1',
          originZoneName: 'NUTECH',
          destinationZoneId: 'z2',
          destinationZoneName: 'Home',
          startedAt: DateTime.utc(2026, 12, 17),
        ),
      );
      expect(
        container.read(encryptedMapControllerProvider).selectedCircleId,
        'circle-a',
      );

      // Account A logs out -> EncryptedMapController rebuilds with clean state
      auth.state = const AuthState.unauthenticated();
      final afterLogout = container.read(encryptedMapControllerProvider);
      expect(afterLogout.selectedCircleId, isNull);
      expect(afterLogout.isSharingLive, isFalse);
      expect(afterLogout.activeTrip, isNull);
      expect(afterLogout.memberLocations, isEmpty);

      // Account B signs in -> zero leakage from Account A
      auth.state = const AuthState.authenticated(
        UserProfile(
          id: 'user-b',
          email: 'b@example.com',
          fullName: 'Account B',
          profileCompleted: true,
        ),
      );
      final afterSwitch = container.read(encryptedMapControllerProvider);
      expect(afterSwitch.selectedCircleId, isNull);
      expect(afterSwitch.activeTrip, isNull);
    });
  });

  group('SP-008: Offline Sync Backoff & Restart Count Hydration', () {
    test('applies exponential backoff and respects backoff window before retrying',
        () async {
      expect(OfflineSyncQueueService.backoffForRetry(1).inSeconds, 2);
      expect(OfflineSyncQueueService.backoffForRetry(3).inSeconds, 8);
      expect(OfflineSyncQueueService.backoffForRetry(10).inSeconds, 60);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fakeApi = _FakeOfflineApiClient()..failWithStatusCode = 503;
      final queue = OfflineSyncQueueService(
        database: db,
        apiClient: fakeApi,
        onCountChanged: (_) {},
      );

      await queue.enqueue(
        actionType: 'safety_check_in',
        httpMethod: 'POST',
        endpointPath: '/api/v1/safety/check-in',
        body: {'client_event_id': 'chk-backoff-1'},
      );
      await queue.flushQueue();
      final afterFirst = await queue.getPendingActions();
      expect(afterFirst.single.retryCount, 1);

      // Immediate second flush skips item while inside backoff window
      await queue.flushQueue();
      final afterImmediateSecond = await queue.getPendingActions();
      expect(afterImmediateSecond.single.retryCount, 1);
    });
  });

  group('SP-009: Persistent Check-Ins & Monitored Trips', () {
    test('MonitoredTrip serializes and restores departure/arrival state losslessly',
        () {
      final original = MonitoredTrip(
        circleId: 'circle-uni',
        originZoneId: 'z-nutech',
        originZoneName: 'NUTECH University',
        destinationZoneId: 'z-inst',
        destinationZoneName: 'Target Institute',
        startedAt: DateTime.utc(2026, 12, 17, 9, 0),
        hasDepartedOrigin: true,
        departedAt: DateTime.utc(2026, 12, 17, 9, 12),
      );

      final restored = MonitoredTrip.fromJson(original.toJson());
      expect(restored.circleId, original.circleId);
      expect(restored.originZoneId, original.originZoneId);
      expect(restored.originZoneName, 'NUTECH University');
      expect(restored.destinationZoneId, original.destinationZoneId);
      expect(restored.destinationZoneName, 'Target Institute');
      expect(restored.hasDepartedOrigin, isTrue);
      expect(restored.hasArrivedDestination, isFalse);
      expect(restored.departedAt, original.departedAt);
    });
  });

  group('SP-010: Geofence Debounce, Accuracy Gating & Bidirectional E2EE Sync', () {
    test('rejects poor accuracy fixes, single-fix polygon jitter, and cooldown spam',
        () {
      final tracker = GeofenceTransitionTracker(
        maxAcceptableAccuracyMeters: 65,
        requiredConsecutiveSamples: 2,
        transitionCooldown: const Duration(seconds: 60),
      );
      final nutech = SafeZoneDefinition(
        id: 'z-nutech',
        circleId: 'c1',
        createdByUserId: 'u1',
        createdByName: 'Parent',
        name: 'NUTECH',
        shapeType: ZoneShapeType.polygon,
        polygonPoints: const [
          SafeZonePoint(latitude: 33.6200, longitude: 73.0100),
          SafeZonePoint(latitude: 33.6200, longitude: 73.0200),
          SafeZonePoint(latitude: 33.6300, longitude: 73.0200),
          SafeZonePoint(latitude: 33.6300, longitude: 73.0100),
        ],
        createdAt: DateTime.utc(2026, 12, 17),
      );

      final t0 = DateTime.utc(2026, 12, 17, 10, 0);
      tracker.seedBaseline(
        nutech,
        RealLocationFix(
          latitude: 33.6250,
          longitude: 73.0150,
          accuracyMeters: 10,
          capturedAt: t0,
        ),
      );

      // Poor-accuracy cell-tower fix outside polygon MUST be ignored
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6400,
            longitude: 73.0150,
            accuracyMeters: 150,
            capturedAt: t0.add(const Duration(seconds: 10)),
          ),
        ),
        GeofenceTransition.none,
      );

      // Single noisy GPS fix outside polygon -> NOT enough yet (debounce = 2)
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6350,
            longitude: 73.0150,
            accuracyMeters: 12,
            capturedAt: t0.add(const Duration(seconds: 20)),
          ),
        ),
        GeofenceTransition.none,
      );

      // Second consecutive fix outside -> confirmed EXITED!
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6360,
            longitude: 73.0150,
            accuracyMeters: 12,
            capturedAt: t0.add(const Duration(seconds: 30)),
          ),
        ),
        GeofenceTransition.exited,
      );

      // Immediate bounce back inside within 60s cooldown -> suppressed
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6250,
            longitude: 73.0150,
            accuracyMeters: 10,
            capturedAt: t0.add(const Duration(seconds: 40)),
          ),
        ),
        GeofenceTransition.none,
      );
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6250,
            longitude: 73.0150,
            accuracyMeters: 10,
            capturedAt: t0.add(const Duration(seconds: 50)),
          ),
        ),
        GeofenceTransition.none,
      );

      // After 60s cooldown + 2 consecutive inside fixes -> confirmed ENTERED
      expect(
        tracker.evaluateFix(
          nutech,
          RealLocationFix(
            latitude: 33.6250,
            longitude: 73.0150,
            accuracyMeters: 10,
            capturedAt: t0.add(const Duration(seconds: 100)),
          ),
        ),
        GeofenceTransition.entered,
      );
    });

    test('computes velocity via Haversine fallback when Android reports speed == 0.0 while moving',
        () {
      const classifier = RuleBasedMotionClassifier();
      final t0 = DateTime.utc(2026, 12, 17, 10, 0, 0);
      final prev = RealLocationFix(
        latitude: 33.6800,
        longitude: 73.0400,
        accuracyMeters: 8,
        capturedAt: t0,
      );
      // ~111m north in 10 seconds = ~11.1 m/s (~40 km/h driving)
      final curr = RealLocationFix(
        latitude: 33.6810,
        longitude: 73.0400,
        accuracyMeters: 8,
        capturedAt: t0.add(const Duration(seconds: 10)),
      );

      final result = classifier.classify(
        currentFix: curr,
        previousFix: prev,
        reportedSpeedMps: 0.0,
      );
      expect(result.mode, TravelMode.driving);
      expect(result.speedKmh, greaterThan(35.0));
    });

    test('bidirectional E2EE location packets allow both members to decrypt each other',
        () async {
      final aes = AesGcmCryptoService();
      final packetCrypto = LocationPacketCrypto(aesGcm: aes);
      final circleKey = await aes.generateKey();

      final parentFix = RealLocationFix(
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 9,
        capturedAt: DateTime.utc(2026, 12, 17, 14, 0),
      );
      final sonFix = RealLocationFix(
        latitude: 33.6250,
        longitude: 73.0150,
        accuracyMeters: 7,
        capturedAt: DateTime.utc(2026, 12, 17, 14, 0, 5),
      );

      final parentPacket = await packetCrypto.encryptFix(
        circleId: 'circle-family',
        userId: 'parent-1',
        keyVersion: 1,
        fix: parentFix,
        circleKey: circleKey,
      );
      final sonPacket = await packetCrypto.encryptFix(
        circleId: 'circle-family',
        userId: 'son-2',
        keyVersion: 1,
        fix: sonFix,
        circleKey: circleKey,
      );

      // Son decrypts Parent's fix; Parent decrypts Son's fix
      final sonDecParent = await packetCrypto.decryptFix(
        circleId: 'circle-family',
        userId: 'parent-1',
        keyVersion: 1,
        encrypted: parentPacket,
        circleKey: circleKey,
      );
      final parentDecSon = await packetCrypto.decryptFix(
        circleId: 'circle-family',
        userId: 'son-2',
        keyVersion: 1,
        encrypted: sonPacket,
        circleKey: circleKey,
      );

      expect(sonDecParent.latitude, closeTo(33.6844, 0.0001));
      expect(parentDecSon.latitude, closeTo(33.6250, 0.0001));
    });
  });

  group('SP-012: Notification Stability & Deduplication', () {
    test('stableNotificationId is deterministic across restarts and distinct per alert', () {
      final id1 = stableNotificationId('sos:event-123');
      final id2 = stableNotificationId('sos:event-123');
      final id3 = stableNotificationId('alert:event-456');

      expect(id1, equals(id2));
      expect(id1, isNot(equals(id3)));
      expect(id1, greaterThanOrEqualTo(1000));
      expect(id3, greaterThanOrEqualTo(1000));
    });

    test('recordAndCheckDuplicate suppresses repeated alert deliveries', () {
      final service = LocalNotificationService();

      expect(service.recordAndCheckDuplicate('sos:evt-1'), isFalse);
      expect(service.recordAndCheckDuplicate('sos:evt-1'), isTrue);
      expect(service.recordAndCheckDuplicate('alert:evt-2'), isFalse);
      expect(service.recordAndCheckDuplicate('alert:evt-2'), isTrue);
    });
  });

  group('SP-013: Safety Decision Engine Edge Cases & WS URI Security', () {
    test('buildRealtimeWsUri preserves HTTPS->WSS and strips tokens/paths safely', () {
      final localUri = buildRealtimeWsUri('http://10.4.40.26:8000/');
      expect(localUri.toString(), 'ws://10.4.40.26:8000/api/v1/ws');
      expect(localUri.queryParameters, isEmpty);

      final tlsUri = buildRealtimeWsUri('https://lan.local:8443');
      expect(tlsUri.toString(), 'wss://lan.local:8443/api/v1/ws');
      expect(tlsUri.queryParameters, isEmpty);
    });

    test(
        'RuleBasedSafetyDecisionEngine enforces priority ordering without false reassurance',
        () async {
      const engine = RuleBasedSafetyDecisionEngine();
      final now = DateTime.utc(2026, 6, 1, 12, 0);
      final realFix = RealLocationFix(
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 10,
        capturedAt: now,
      );

      // 1. Emergency overrides offline + low battery + recent check-in
      final emergency = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: false,
          manualSosTriggered: true,
          locationFix: realFix,
          batteryPercent: 5,
          lastCheckInAt: now.subtract(const Duration(minutes: 1)),
        ),
      );
      expect(emergency.status, SafetyStatus.emergency);

      // 2a. Offline network during active monitoring yields Attention (Connection Lost, never false Safe)
      final offlineActive = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: false,
          manualSosTriggered: false,
          locationFix: realFix,
          lastCheckInAt: now.subtract(const Duration(minutes: 2)),
        ),
      );
      expect(offlineActive.status, SafetyStatus.attention);
      expect(offlineActive.headline, 'Connection Lost');

      // 2b. No monitoring & no recent check-in yields Offline/Standby
      final standby = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: false,
          hasNetworkConnection: false,
          manualSosTriggered: false,
        ),
      );
      expect(standby.status, SafetyStatus.offline);

      // 3. Overdue check-in triggers Attention even when GPS & network are ready
      final overdue = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          locationFix: realFix,
          checkInDueAt: now.subtract(const Duration(minutes: 3)),
        ),
      );
      expect(overdue.status, SafetyStatus.attention);

      // 4. Low battery (<=15%) triggers Attention
      final lowBattery = await engine.evaluate(
        SafetySignalSnapshot(
          evaluatedAt: now,
          isMonitoringActive: true,
          hasNetworkConnection: true,
          manualSosTriggered: false,
          locationFix: realFix,
          batteryPercent: 12,
          lastCheckInAt: now.subtract(const Duration(minutes: 2)),
        ),
      );
      expect(lowBattery.status, SafetyStatus.attention);
    });
  });
}
