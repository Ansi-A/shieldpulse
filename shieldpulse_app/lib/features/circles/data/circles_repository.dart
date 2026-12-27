import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/crypto/circle_key_exchange.dart';
import '../../../core/database/app_database.dart';
import '../../../core/network/api_client.dart';
import '../domain/circle_models.dart';

/// Coordinates Trusted Safety Circle APIs, client-side zero-knowledge
/// X25519 + AES-256-GCM key exchange, and local Drift metadata caching.
class CirclesRepository {
  CirclesRepository({
    required ApiClient apiClient,
    required CircleKeyExchangeService keyExchange,
    required AppDatabase database,
  })  : _apiClient = apiClient,
        _keyExchange = keyExchange,
        _database = database;

  final ApiClient _apiClient;
  final CircleKeyExchangeService _keyExchange;
  final AppDatabase _database;

  /// Ensures this device has an X25519 identity keypair and uploads its
  /// public key to the backend (private key NEVER leaves device).
  Future<DeviceIdentityKeyPair> ensureIdentityPublicKeySynced({
    required String userId,
    String? knownServerPublicKey,
  }) async {
    final identity = await _keyExchange.ensureIdentityKeyPair(userId);
    if (knownServerPublicKey != identity.publicKeyBase64) {
      await _apiClient.putJson(
        '${AppConfig.apiV1Path}/users/me/public-key',
        body: {'public_key_b64': identity.publicKeyBase64},
      );
    }
    return identity;
  }

  /// Fetches circles, automatically unseals newly delivered encrypted circle
  /// keys on-device, and falls back to Drift cache when offline.
  Future<List<SafetyCircleSummary>> fetchCircles({
    required String userId,
    String? knownServerPublicKey,
  }) async {
    try {
      await ensureIdentityPublicKeySynced(
        userId: userId,
        knownServerPublicKey: knownServerPublicKey,
      );
      final list = await _apiClient.getJsonList('${AppConfig.apiV1Path}/circles');
      final resolved = <SafetyCircleSummary>[];
      for (final item in list) {
        final summary = SafetyCircleSummary.fromJson(item);
        resolved.add(await _resolveLocalKeyState(userId, summary));
      }

      await _cacheCircleSummaries(resolved);
      return resolved;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        final cached = await _database.getCachedCircles();
        if (cached.isNotEmpty) {
          final hydrated = <SafetyCircleSummary>[];
          for (final row in cached) {
            final base = SafetyCircleSummary(
              id: row.id,
              name: row.name,
              description: row.description,
              ownerId: row.ownerId,
              myRole: row.myRole,
              myStatus: row.myStatus,
              keyVersion: row.keyVersion,
              inviteCode: row.inviteCode,
              inviteExpiresAt: row.inviteExpiresAt,
              activeMemberCount: row.activeMemberCount,
              pendingMemberCount: row.pendingMemberCount,
              createdAt: row.createdAt,
            );
            hydrated.add(await _resolveLocalKeyState(userId, base));
          }
          return hydrated;
        }
      }
      rethrow;
    }
  }

  Future<SafetyCircleDetail> fetchCircleDetail({
    required String userId,
    required String circleId,
  }) async {
    final json = await _apiClient.getJson(
      '${AppConfig.apiV1Path}/circles/$circleId',
    );
    final raw = SafetyCircleDetail.fromJson(json);
    return _hydrateDetail(userId, raw);
  }

  /// Creates a new circle with a freshly generated 256-bit AES-256-GCM key.
  /// Only the X25519-sealed ciphertext envelope is transmitted to the backend.
  Future<SafetyCircleDetail> createCircle({
    required String userId,
    required String name,
    String? description,
    String? knownServerPublicKey,
  }) async {
    final identity = await ensureIdentityPublicKeySynced(
      userId: userId,
      knownServerPublicKey: knownServerPublicKey,
    );

    final circleKey = await _keyExchange.generateCircleKey();
    final ownerEnvelope = await _keyExchange.sealCircleKeyForRecipient(
      circleKey: circleKey,
      recipientPublicKeyBase64: identity.publicKeyBase64,
      senderIdentity: identity,
      keyVersion: 1,
    );

    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles',
      body: {
        'name': name.trim(),
        'description': description?.trim().isEmpty ?? true
            ? null
            : description!.trim(),
        'encrypted_key_envelope': ownerEnvelope,
      },
    );

    final detail = SafetyCircleDetail.fromJson(json);
    await _keyExchange.saveCircleKey(
      userId: userId,
      circleId: detail.id,
      circleKey: circleKey,
      keyVersion: detail.keyVersion,
    );
    return _hydrateDetail(userId, detail);
  }

  Future<SafetyCircleSummary> joinCircle({
    required String userId,
    required String inviteCode,
    String? knownServerPublicKey,
  }) async {
    await ensureIdentityPublicKeySynced(
      userId: userId,
      knownServerPublicKey: knownServerPublicKey,
    );

    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/join',
      body: {'invite_code': inviteCode.trim().toUpperCase()},
    );
    final summary = SafetyCircleSummary.fromJson(json);
    return _resolveLocalKeyState(userId, summary);
  }

  /// Owner approves a pending member by sealing the local AES-256-GCM circle
  /// key to the member's X25519 public key on-device.
  Future<SafetyCircleDetail> approveMember({
    required String userId,
    required SafetyCircleDetail circle,
    required CircleMemberInfo member,
  }) async {
    final recipientPubKey = member.publicKeyBase64;
    if (recipientPubKey == null || recipientPubKey.isEmpty) {
      throw const ApiException(
        message:
            'This member has not published a device public key yet. Ask them to reopen ShieldPulse and retry.',
      );
    }

    final ownerIdentity = await _keyExchange.ensureIdentityKeyPair(userId);
    var circleKey = await _keyExchange.loadCircleKey(
      userId: userId,
      circleId: circle.id,
      keyVersion: circle.keyVersion,
    );
    if (circleKey == null && circle.myEncryptedKeyEnvelope != null) {
      circleKey = await _keyExchange.unsealCircleKey(
        envelopeJson: circle.myEncryptedKeyEnvelope!,
        userId: userId,
        expectedSenderPublicKeyBase64: circle.ownerPublicKeyBase64,
        expectedCircleId: circle.id,
        expectedKeyVersion: circle.keyVersion,
        requireAuthenticatedSender: true,
      );
      await _keyExchange.saveCircleKey(
        userId: userId,
        circleId: circle.id,
        circleKey: circleKey,
        keyVersion: circle.keyVersion,
      );
    }

    if (circleKey == null) {
      throw const ApiException(
        message:
            'Your local circle encryption key is unavailable on this device, so you cannot seal the key for new members.',
      );
    }

    final memberEnvelope = await _keyExchange.sealCircleKeyForRecipient(
      circleKey: circleKey,
      recipientPublicKeyBase64: recipientPubKey,
      senderIdentity: ownerIdentity,
      circleId: circle.id,
      keyVersion: circle.keyVersion,
    );

    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/${circle.id}/members/${member.id}/approve',
      body: {'encrypted_key_envelope': memberEnvelope},
    );
    return _hydrateDetail(userId, SafetyCircleDetail.fromJson(json));
  }

  Future<SafetyCircleDetail> rejectMember({
    required String userId,
    required String circleId,
    required String memberId,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/$circleId/members/$memberId/reject',
    );
    return _hydrateDetail(userId, SafetyCircleDetail.fromJson(json));
  }

  Future<SafetyCircleDetail> removeMember({
    required String userId,
    required String circleId,
    required String memberId,
  }) async {
    final json = await _apiClient.deleteJson(
      '${AppConfig.apiV1Path}/circles/$circleId/members/$memberId',
    );
    final afterRemoval = SafetyCircleDetail.fromJson(json);
    // SP-003: Automatically rotate the circle AES-256-GCM key for all remaining
    // active members so the removed user cannot decrypt future traffic.
    return rotateCircleKey(
      userId: userId,
      circle: afterRemoval,
    );
  }

  /// Generates a fresh 256-bit circle key (`v(N+1)`), seals authenticated v2
  /// envelopes for every remaining active member, and commits rotation atomically.
  Future<SafetyCircleDetail> rotateCircleKey({
    required String userId,
    required SafetyCircleDetail circle,
  }) async {
    final ownerIdentity = await _keyExchange.ensureIdentityKeyPair(userId);
    final activeMembers = circle.activeMembers;
    final missingKeyMembers = activeMembers
        .where((m) => m.publicKeyBase64 == null || m.publicKeyBase64!.isEmpty)
        .map((m) => m.fullName)
        .toList(growable: false);
    if (missingKeyMembers.isNotEmpty) {
      throw ApiException(
        message:
            'Member removed, but circle key rotation is blocked because ${missingKeyMembers.join(', ')} has no published device public key.',
      );
    }

    final nextKeyVersion = circle.keyVersion + 1;
    final newCircleKey = await _keyExchange.generateCircleKey();
    final envelopes = <String, String>{};
    for (final member in activeMembers) {
      envelopes[member.userId] = await _keyExchange.sealCircleKeyForRecipient(
        circleKey: newCircleKey,
        recipientPublicKeyBase64: member.publicKeyBase64!,
        senderIdentity: ownerIdentity,
        circleId: circle.id,
        keyVersion: nextKeyVersion,
      );
    }

    final rotatedJson = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/${circle.id}/rotate-key',
      body: {'member_envelopes': envelopes},
    );
    final rotatedDetail = SafetyCircleDetail.fromJson(rotatedJson);
    await _keyExchange.saveCircleKey(
      userId: userId,
      circleId: rotatedDetail.id,
      circleKey: newCircleKey,
      keyVersion: rotatedDetail.keyVersion,
    );
    return _hydrateDetail(userId, rotatedDetail);
  }

  Future<SafetyCircleDetail> rotateInviteCode({
    required String userId,
    required String circleId,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/circles/$circleId/invite/rotate',
    );
    return _hydrateDetail(userId, SafetyCircleDetail.fromJson(json));
  }

  Future<void> leaveCircle({
    required String userId,
    required String circleId,
  }) async {
    await _apiClient.postVoid(
      '${AppConfig.apiV1Path}/circles/$circleId/leave',
    );
    await _keyExchange.deleteCircleKey(userId: userId, circleId: circleId);
  }

  Future<void> deleteCircle({
    required String userId,
    required String circleId,
  }) async {
    await _apiClient.deleteVoid('${AppConfig.apiV1Path}/circles/$circleId');
    await _keyExchange.deleteCircleKey(userId: userId, circleId: circleId);
  }

  Future<SafetyCircleSummary> _resolveLocalKeyState(
    String userId,
    SafetyCircleSummary summary,
  ) async {
    if (summary.isPending) {
      return summary.copyWith(keyStatus: CircleKeyStatus.pendingApproval);
    }

    var localKey = await _keyExchange.loadCircleKey(
      userId: userId,
      circleId: summary.id,
      keyVersion: summary.keyVersion,
    );

    if (localKey == null && summary.myEncryptedKeyEnvelope != null) {
      try {
        localKey = await _keyExchange.unsealCircleKey(
          envelopeJson: summary.myEncryptedKeyEnvelope!,
          userId: userId,
          expectedSenderPublicKeyBase64: summary.ownerPublicKeyBase64,
          expectedCircleId: summary.id,
          expectedKeyVersion: summary.keyVersion,
          requireAuthenticatedSender: true,
        );
        await _keyExchange.saveCircleKey(
          userId: userId,
          circleId: summary.id,
          circleKey: localKey,
          keyVersion: summary.keyVersion,
        );
      } catch (_) {
        return summary.copyWith(keyStatus: CircleKeyStatus.unavailable);
      }
    }

    if (localKey == null) {
      return summary.copyWith(keyStatus: CircleKeyStatus.unavailable);
    }

    final fingerprint = await _keyExchange.computeSecretKeyFingerprint(localKey);
    return summary.copyWith(
      keyStatus: CircleKeyStatus.synced,
      localKeyFingerprint: fingerprint,
    );
  }

  Future<SafetyCircleDetail> _hydrateDetail(
    String userId,
    SafetyCircleDetail detail,
  ) async {
    final resolvedSummary = await _resolveLocalKeyState(userId, detail);
    final hydratedMembers = <CircleMemberInfo>[];
    for (final member in detail.members) {
      if (member.publicKeyBase64 != null && member.publicKeyBase64!.isNotEmpty) {
        try {
          final fp = await _keyExchange
              .computePublicKeyFingerprint(member.publicKeyBase64!);
          hydratedMembers.add(member.copyWith(publicKeyFingerprint: fp));
          continue;
        } catch (_) {
          // Ignore malformed external key when computing display fingerprint.
        }
      }
      hydratedMembers.add(member);
    }

    return detail.copyWith(
      keyStatus: resolvedSummary.keyStatus,
      localKeyFingerprint: resolvedSummary.localKeyFingerprint,
      members: hydratedMembers,
    );
  }

  Future<void> _cacheCircleSummaries(List<SafetyCircleSummary> circles) async {
    final now = DateTime.now().toUtc();
    final companions = circles
        .map(
          (c) => CachedCirclesCompanion(
            id: Value(c.id),
            ownerId: Value(c.ownerId),
            name: Value(c.name),
            description: Value(c.description),
            myRole: Value(c.myRole),
            myStatus: Value(c.myStatus),
            keyVersion: Value(c.keyVersion),
            inviteCode: Value(c.inviteCode),
            inviteExpiresAt: Value(c.inviteExpiresAt),
            activeMemberCount: Value(c.activeMemberCount),
            pendingMemberCount: Value(c.pendingMemberCount),
            createdAt: Value(c.createdAt),
            syncedAt: Value(now),
          ),
        )
        .toList(growable: false);
    await _database.replaceCachedCircles(companions);
  }
}

final circlesRepositoryProvider = Provider<CirclesRepository>((ref) {
  return CirclesRepository(
    apiClient: ref.read(apiClientProvider),
    keyExchange: ref.read(circleKeyExchangeProvider),
    database: ref.read(appDatabaseProvider),
  );
});
