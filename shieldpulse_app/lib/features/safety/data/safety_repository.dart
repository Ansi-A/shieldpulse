import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/database/app_database.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/offline_sync_queue.dart';
import '../../circles/domain/circle_models.dart';
import '../domain/safety_event_models.dart';

/// Zero-knowledge AES-256-GCM encrypted 10-second black-box SOS audio clue.
class SosAudioClueRecord {
  const SosAudioClueRecord({
    required this.id,
    required this.safetyEventId,
    required this.circleId,
    required this.senderUserId,
    required this.senderFullName,
    required this.keyVersion,
    required this.algorithm,
    required this.nonceB64,
    required this.ciphertextB64,
    required this.macB64,
    required this.mimeType,
    required this.durationSeconds,
    required this.byteSize,
    required this.createdAt,
  });

  final String id;
  final String safetyEventId;
  final String circleId;
  final String senderUserId;
  final String senderFullName;
  final int keyVersion;
  final String algorithm;
  final String nonceB64;
  final String ciphertextB64;
  final String macB64;
  final String mimeType;
  final int durationSeconds;
  final int byteSize;
  final DateTime createdAt;

  factory SosAudioClueRecord.fromJson(Map<String, dynamic> json) {
    return SosAudioClueRecord(
      id: json['id'] as String,
      safetyEventId: json['safety_event_id'] as String,
      circleId: json['circle_id'] as String,
      senderUserId: json['sender_user_id'] as String,
      senderFullName: (json['sender_full_name'] as String?) ?? 'Circle member',
      keyVersion: (json['key_version'] as num?)?.toInt() ?? 1,
      algorithm: (json['algorithm'] as String?) ?? 'AES-256-GCM',
      nonceB64: json['nonce_b64'] as String,
      ciphertextB64: json['ciphertext_b64'] as String,
      macB64: json['mac_b64'] as String,
      mimeType: (json['mime_type'] as String?) ?? 'audio/mp4',
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 10,
      byteSize: (json['byte_size'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
    );
  }
}

/// Snapshot of unsent emergency SOS / resolution actions currently queued in Drift.
class PendingOfflineSosSnapshot {
  const PendingOfflineSosSnapshot({
    required this.hasPendingSos,
    required this.hasPendingResolve,
    this.failedSosRetryCount = 0,
  });

  final bool hasPendingSos;
  final bool hasPendingResolve;
  final int failedSosRetryCount;
}

/// Coordinates Phase 4/5 Safety Check-In & SOS API calls, Drift audit logging,
/// and offline retry queuing when connectivity is temporarily unavailable.
class SafetyRepository {
  SafetyRepository({
    required ApiClient apiClient,
    required AppDatabase database,
    required OfflineSyncQueueService offlineQueue,
  })  : _apiClient = apiClient,
        _database = database,
        _offlineQueue = offlineQueue;

  final ApiClient _apiClient;
  final AppDatabase _database;
  final OfflineSyncQueueService _offlineQueue;

  Future<SafetyEventRecord> recordCheckIn({
    String? circleId,
    String? note,
    int? nextCheckInMinutes,
  }) async {
    const path = '${AppConfig.apiV1Path}/safety/check-in';
    final now = DateTime.now().toUtc();
    final eventId = _generateClientEventId('chk');
    final body = <String, dynamic>{
      if (circleId != null) 'circle_id': circleId,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      if (nextCheckInMinutes != null)
        'next_check_in_minutes': nextCheckInMinutes,
      'client_event_id': eventId,
      'client_created_at': now.toIso8601String(),
    };

    try {
      final json = await _apiClient.postJson(path, body: body);
      final record = SafetyEventRecord.fromJson(json);
      await logLocalEvent(
        eventType: record.eventType,
        statusCode: 'safe',
        detail: record.message ?? record.displayTitle,
        createdAt: record.createdAt,
      );
      return record;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        await _offlineQueue.enqueue(
          actionType: 'safety_check_in',
          httpMethod: 'POST',
          endpointPath: path,
          body: body,
        );
        final now = DateTime.now().toUtc();
        await logLocalEvent(
          eventType: 'check_in_queued_offline',
          statusCode: 'safe',
          detail: 'Offline check-in queued for automatic sync on reconnect.',
          createdAt: now,
        );
        return SafetyEventRecord(
          id: 'offline-${now.millisecondsSinceEpoch}',
          userId: 'local',
          userFullName: 'You',
          circleId: circleId,
          eventType: nextCheckInMinutes != null
              ? 'check_in_started'
              : 'check_in_ok',
          safetyStatus: parseSafetyStatus('safe'),
          message: note ?? 'Checked in safe (queued offline).',
          checkInDueAt: nextCheckInMinutes != null
              ? now.add(Duration(minutes: nextCheckInMinutes))
              : null,
          isResolved: true,
          createdAt: now,
        );
      }
      rethrow;
    }
  }

  Future<SafetyEventRecord> reportCheckInOverdue({
    String? circleId,
    String? note,
  }) async {
    const path = '${AppConfig.apiV1Path}/safety/check-in/overdue';
    final now = DateTime.now().toUtc();
    final eventId = _generateClientEventId('ovd');
    final body = <String, dynamic>{
      if (circleId != null) 'circle_id': circleId,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'client_event_id': eventId,
      'client_created_at': now.toIso8601String(),
    };

    try {
      final json = await _apiClient.postJson(path, body: body);
      final record = SafetyEventRecord.fromJson(json);
      await logLocalEvent(
        eventType: record.eventType,
        statusCode: 'attention',
        detail: record.message ?? 'Scheduled safety check-in was missed.',
        createdAt: record.createdAt,
      );
      return record;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        await _offlineQueue.enqueue(
          actionType: 'safety_check_in_overdue',
          httpMethod: 'POST',
          endpointPath: path,
          body: body,
        );
        final now = DateTime.now().toUtc();
        await logLocalEvent(
          eventType: 'check_in_overdue_queued',
          statusCode: 'attention',
          detail: 'Missed check-in alert queued for sync on reconnect.',
          createdAt: now,
        );
        return SafetyEventRecord(
          id: 'offline-${now.millisecondsSinceEpoch}',
          userId: 'local',
          userFullName: 'You',
          circleId: circleId,
          eventType: 'check_in_overdue',
          safetyStatus: parseSafetyStatus('attention'),
          message: 'Scheduled safety check-in was missed (queued offline).',
          isResolved: false,
          createdAt: now,
        );
      }
      rethrow;
    }
  }

  static final Random _secureRandom = Random.secure();

  String _generateClientEventId(String prefix) {
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final randHex = List<String>.generate(
      8,
      (_) => _secureRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$prefix-$ts-$randHex';
  }

  Future<SafetyEventRecord> triggerSos({
    String? circleId,
    String? note,
    bool includeEmergencyNote = true,
    String? clientEventId,
  }) async {
    const path = '${AppConfig.apiV1Path}/safety/sos';
    final now = DateTime.now().toUtc();
    final eventId = clientEventId ?? _generateClientEventId('sos');
    final body = <String, dynamic>{
      if (circleId != null) 'circle_id': circleId,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'include_emergency_note': includeEmergencyNote,
      'client_event_id': eventId,
      'client_created_at': now.toIso8601String(),
    };

    try {
      final json = await _apiClient.postJson(path, body: body);
      final record = SafetyEventRecord.fromJson(json);
      await logLocalEvent(
        eventType: record.eventType,
        statusCode: 'emergency',
        detail:
            '${record.message ?? 'Manual SOS triggered.'} (${record.deliveryState.shortLabel})',
        createdAt: record.createdAt,
      );
      return record;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        await _offlineQueue.enqueue(
          actionType: 'safety_sos',
          httpMethod: 'POST',
          endpointPath: path,
          body: body,
        );
        final now = DateTime.now().toUtc();
        await logLocalEvent(
          eventType: 'sos_queued_offline',
          statusCode: 'emergency',
          detail:
              'SOS saved locally (NOT sent yet) — waiting for network reconnect.',
          createdAt: now,
        );
        return SafetyEventRecord(
          id: 'offline-$eventId',
          userId: 'local',
          userFullName: 'You',
          circleId: circleId,
          clientEventId: eventId,
          eventType: 'sos_triggered',
          safetyStatus: parseSafetyStatus('emergency'),
          deliveryState: SosDeliveryState.queuedLocally,
          message:
              'SOS queued locally — NOT sent to circles yet. Waiting for network reconnect.',
          isResolved: false,
          createdAt: now,
        );
      }
      rethrow;
    }
  }

  Future<SafetyEventRecord?> markSosDelivered(String eventId) async {
    try {
      final json = await _apiClient.postJson(
        '${AppConfig.apiV1Path}/safety/sos/$eventId/deliver',
      );
      return SafetyEventRecord.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<SafetyEventRecord> acknowledgeSos(
    String eventId, {
    String? note,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/safety/sos/$eventId/acknowledge',
      body: {
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    final record = SafetyEventRecord.fromJson(json);
    await logLocalEvent(
      eventType: 'sos_acknowledged',
      statusCode: 'emergency',
      detail: 'Acknowledged SOS from ${record.userFullName}.',
      createdAt: DateTime.now().toUtc(),
    );
    return record;
  }

  /// Inspects Drift pending sync actions in FIFO order to determine whether an
  /// offline SOS or offline SOS resolution is waiting to transmit.
  Future<PendingOfflineSosSnapshot> getPendingOfflineSosState() async {
    final actions = await _offlineQueue.getPendingActions();
    bool hasPendingSos = false;
    bool hasPendingResolve = false;
    int maxSosRetries = 0;

    for (final action in actions) {
      if (action.actionType == 'safety_sos') {
        hasPendingSos = true;
        hasPendingResolve = false;
        if (action.retryCount > maxSosRetries) {
          maxSosRetries = action.retryCount;
        }
      } else if (action.actionType == 'safety_sos_resolve') {
        hasPendingSos = false;
        hasPendingResolve = true;
      }
    }

    return PendingOfflineSosSnapshot(
      hasPendingSos: hasPendingSos,
      hasPendingResolve: hasPendingResolve,
      failedSosRetryCount: maxSosRetries,
    );
  }

  Future<SafetyEventRecord> resolveSos({
    String? sosEventId,
    String? resolutionNote,
  }) async {
    final isSingleRemote =
        sosEventId != null && !sosEventId.startsWith('offline-');
    final path = isSingleRemote
        ? '${AppConfig.apiV1Path}/safety/sos/$sosEventId/resolve'
        : '${AppConfig.apiV1Path}/safety/sos/resolve';
    final now = DateTime.now().toUtc();
    final eventId = _generateClientEventId('res');
    final body = <String, dynamic>{
      if (isSingleRemote) 'sos_event_id': sosEventId,
      if (resolutionNote != null && resolutionNote.trim().isNotEmpty)
        'resolution_note': resolutionNote.trim(),
      'client_event_id': eventId,
      'client_created_at': now.toIso8601String(),
    };

    // Offline-only single SOS: remove from Drift queue so it never broadcasts
    // on reconnect, without wiping sibling active SOS events.
    if (sosEventId != null && sosEventId.startsWith('offline-')) {
      final clientEventId = sosEventId.substring('offline-'.length);
      await _offlineQueue.removePendingByClientEventId(
        'safety_sos',
        clientEventId,
      );
      await logLocalEvent(
        eventType: 'sos_resolved_local',
        statusCode: 'safe',
        detail: 'Local offline SOS #$sosEventId cancelled/resolved.',
        createdAt: now,
      );
      return SafetyEventRecord(
        id: sosEventId,
        userId: 'local',
        userFullName: 'You',
        eventType: 'sos_resolved',
        safetyStatus: parseSafetyStatus('safe'),
        deliveryState: SosDeliveryState.resolved,
        message: resolutionNote ?? 'Offline SOS cancelled locally.',
        isResolved: true,
        createdAt: now,
      );
    }

    try {
      final json = await _apiClient.postJson(path, body: body);
      final record = SafetyEventRecord.fromJson(json);
      await logLocalEvent(
        eventType: record.eventType,
        statusCode: record.safetyStatus.name,
        detail: record.message ??
            (isSingleRemote
                ? 'SOS #${sosEventId.substring(0, sosEventId.length.clamp(0, 8))} resolved.'
                : 'SOS resolved — marked safe.'),
        createdAt: record.createdAt,
      );
      return record;
    } on ApiException catch (error) {
      if (error.isNetworkError) {
        await _offlineQueue.enqueue(
          actionType: 'safety_sos_resolve',
          httpMethod: 'POST',
          endpointPath: path,
          body: body,
        );
        final now = DateTime.now().toUtc();
        await logLocalEvent(
          eventType: 'sos_resolve_queued',
          statusCode: 'safe',
          detail: 'SOS resolution queued for sync on reconnect.',
          createdAt: now,
        );
        return SafetyEventRecord(
          id: 'offline-${now.millisecondsSinceEpoch}',
          userId: 'local',
          userFullName: 'You',
          eventType: 'sos_resolved',
          safetyStatus: parseSafetyStatus('safe'),
          deliveryState: SosDeliveryState.queuedLocally,
          message: resolutionNote ??
              'SOS resolved (queued offline — not synced yet).',
          isResolved: true,
          createdAt: now,
        );
      }
      rethrow;
    }
  }

  Future<List<SafetyEventRecord>> fetchCircleSafetyEvents({
    int limit = 40,
  }) async {
    final raw = await _apiClient.getJsonList(
      '${AppConfig.apiV1Path}/safety/events?limit=$limit',
    );
    return raw.map(SafetyEventRecord.fromJson).toList(growable: false);
  }

  Future<SosAudioClueRecord> uploadEncryptedAudioClue({
    required String safetyEventId,
    required String circleId,
    required int keyVersion,
    required String nonceB64,
    required String ciphertextB64,
    required String macB64,
    required int durationSeconds,
    required int byteSize,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/safety/sos/$safetyEventId/audio-clues',
      body: {
        'circle_id': circleId,
        'key_version': keyVersion,
        'algorithm': 'AES-256-GCM',
        'nonce_b64': nonceB64,
        'ciphertext_b64': ciphertextB64,
        'mac_b64': macB64,
        'mime_type': 'audio/mp4',
        'duration_seconds': durationSeconds,
        'byte_size': byteSize,
      },
    );
    return SosAudioClueRecord.fromJson(json);
  }

  Future<List<SosAudioClueRecord>> fetchAudioClues(String safetyEventId) async {
    final raw = await _apiClient.getJsonList(
      '${AppConfig.apiV1Path}/safety/sos/$safetyEventId/audio-clues',
    );
    return raw.map(SosAudioClueRecord.fromJson).toList(growable: false);
  }

  Future<void> logLocalEvent({
    required String eventType,
    required String statusCode,
    required String detail,
    DateTime? createdAt,
  }) async {
    await _database.insertSafetyEventLog(
      eventType: eventType,
      statusCode: statusCode,
      detail: detail,
      createdAt: createdAt,
    );
  }

  Future<List<LocalSafetyAuditEntry>> loadLocalAuditLog({
    int limit = 50,
  }) async {
    final rows = await _database.getRecentSafetyEventLogs(limit: limit);
    return rows
        .map(
          (row) => LocalSafetyAuditEntry(
            id: row.id,
            eventType: row.eventType,
            status: parseSafetyStatus(row.statusCode),
            detail: row.detail,
            createdAt: row.createdAt,
          ),
        )
        .toList(growable: false);
  }

  Future<void> clearLocalAuditLog() => _database.clearSafetyEventLogs();
}

final safetyRepositoryProvider = Provider<SafetyRepository>((ref) {
  return SafetyRepository(
    apiClient: ref.read(apiClientProvider),
    database: ref.read(appDatabaseProvider),
    offlineQueue: ref.read(offlineSyncQueueProvider),
  );
});
