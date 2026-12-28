import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import 'api_client.dart';

/// Persists failed network safety actions & encrypted alerts in Drift SQLite
/// and automatically replays them in FIFO order upon reconnect.
class OfflineSyncQueueService {
  OfflineSyncQueueService({
    required AppDatabase database,
    required ApiClient apiClient,
    required void Function(int count) onCountChanged,
  })  : _database = database,
        _apiClient = apiClient,
        _onCountChanged = onCountChanged;

  static const int maxRetries = 8;

  final AppDatabase _database;
  final ApiClient _apiClient;
  final void Function(int count) _onCountChanged;
  final Map<int, DateTime> _nextRetryAfterById = {};
  Timer? _retryTimer;
  bool _isFlushing = false;

  /// Computes deterministic exponential backoff delay for retry attempts.
  static Duration backoffForRetry(int retryCount) {
    final seconds = (1 << retryCount.clamp(0, 6)).clamp(1, 60);
    return Duration(seconds: seconds);
  }

  Future<int> refreshCount() async {
    final rows = await _database.getPendingSyncActions();
    _onCountChanged(rows.length);
    return rows.length;
  }

  /// Returns queued pending action types in strict FIFO order (oldest first).
  Future<List<PendingSyncAction>> getPendingActions() {
    return _database.getPendingSyncActions();
  }

  /// Removes a queued action matching [actionType] and `client_event_id` so a
  /// locally cancelled offline SOS never broadcasts upon reconnect.
  Future<bool> removePendingByClientEventId(
    String actionType,
    String clientEventId,
  ) async {
    final rows = await _database.getPendingSyncActions();
    var removed = false;
    for (final row in rows) {
      if (row.actionType != actionType) continue;
      try {
        final body = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        if (body['client_event_id'] == clientEventId) {
          _nextRetryAfterById.remove(row.id);
          await _database.deletePendingSyncAction(row.id);
          removed = true;
        }
      } catch (_) {}
    }
    if (removed) {
      await refreshCount();
    }
    return removed;
  }

  Future<void> enqueue({
    required String actionType,
    required String httpMethod,
    required String endpointPath,
    required Map<String, dynamic> body,
    bool deduplicateIdentical = false,
  }) async {
    final payloadJson = jsonEncode(body);
    if (deduplicateIdentical) {
      final existing = await _database.getPendingSyncActions();
      final alreadyQueued = existing.any(
        (row) =>
            row.actionType == actionType &&
            row.endpointPath == endpointPath &&
            row.payloadJson == payloadJson,
      );
      if (alreadyQueued) {
        return;
      }
    }
    await _database.enqueuePendingSyncAction(
      actionType: actionType,
      httpMethod: httpMethod.toUpperCase(),
      endpointPath: endpointPath,
      payloadJson: payloadJson,
    );
    await refreshCount();
  }

  /// Replays queued offline actions in FIFO order; stops early if offline again.
  Future<int> flushQueue({bool ignoreBackoff = false}) async {
    if (_isFlushing) return 0;
    _isFlushing = true;
    int delivered = 0;

    try {
      final now = DateTime.now().toUtc();
      final pending = await _database.getPendingSyncActions();
      for (final item in pending) {
        final nextAllowed = _nextRetryAfterById[item.id];
        if (!ignoreBackoff && nextAllowed != null && now.isBefore(nextAllowed)) {
          continue;
        }
        try {
          final body = jsonDecode(item.payloadJson) as Map<String, dynamic>;
          if (item.httpMethod == 'PUT') {
            await _apiClient.putJson(item.endpointPath, body: body);
          } else {
            await _apiClient.postJson(item.endpointPath, body: body);
          }
          _nextRetryAfterById.remove(item.id);
          await _database.deletePendingSyncAction(item.id);
          delivered++;
        } on ApiException catch (error) {
          if (error.isNetworkError || error.isUnauthorized) {
            // Stop flushing until connectivity/auth is restored.
            break;
          }
          final isCriticalEmergencyAction = item.actionType == 'safety_sos' ||
              item.actionType == 'safety_sos_resolve';
          if (error.statusCode != null &&
              error.statusCode! >= 400 &&
              error.statusCode! < 500 &&
              error.statusCode != 408 &&
              error.statusCode != 429) {
            if (isCriticalEmergencyAction) {
              // SP-002 / QP-ADV-007: Never silently discard queued SOS or SOS
              // resolve; continue so a blocked SOS never deadlocks a resolve.
              await _database.incrementPendingSyncRetry(item.id, item.retryCount);
              _nextRetryAfterById[item.id] =
                  now.add(backoffForRetry(item.retryCount + 1));
              continue;
            }
            // Drop permanently invalid non-SOS 4xx payload so it doesn't block newer items.
            _nextRetryAfterById.remove(item.id);
            await _database.deletePendingSyncAction(item.id);
          } else if (item.retryCount + 1 >= maxRetries) {
            if (isCriticalEmergencyAction) {
              // SP-002 / QP-ADV-007: Preserve queued SOS & resolve across retries.
              await _database.incrementPendingSyncRetry(item.id, item.retryCount);
              _nextRetryAfterById[item.id] =
                  now.add(backoffForRetry(item.retryCount + 1));
              continue;
            }
            _nextRetryAfterById.remove(item.id);
            await _database.deletePendingSyncAction(item.id);
          } else {
            await _database.incrementPendingSyncRetry(item.id, item.retryCount);
            _nextRetryAfterById[item.id] =
                now.add(backoffForRetry(item.retryCount + 1));
          }
        } catch (_) {
          break;
        }
      }
      await refreshCount();
      _scheduleNextBackoffFlush();
      return delivered;
    } finally {
      _isFlushing = false;
    }
  }

  void _scheduleNextBackoffFlush() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_nextRetryAfterById.isEmpty) return;
    final earliest = _nextRetryAfterById.values.reduce(
      (a, b) => a.isBefore(b) ? a : b,
    );
    final delay = earliest.difference(DateTime.now().toUtc());
    final wait = delay.isNegative ? const Duration(seconds: 1) : delay;
    _retryTimer = Timer(wait, () => unawaited(flushQueue()));
  }

  Future<void> clearAll() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _nextRetryAfterById.clear();
    await _database.clearPendingSyncActions();
    _onCountChanged(0);
  }
}

class PendingSyncCountNotifier extends Notifier<int> {
  @override
  int build() {
    // SP-008: Hydrate persisted offline queue count on app restart.
    Future.microtask(
      () => ref.read(offlineSyncQueueProvider).refreshCount(),
    );
    return 0;
  }

  void setCount(int count) {
    state = count;
  }
}

final pendingSyncCountProvider =
    NotifierProvider<PendingSyncCountNotifier, int>(
  PendingSyncCountNotifier.new,
);

final offlineSyncQueueProvider = Provider<OfflineSyncQueueService>((ref) {
  return OfflineSyncQueueService(
    database: ref.read(appDatabaseProvider),
    apiClient: ref.read(apiClientProvider),
    onCountChanged: (count) =>
        ref.read(pendingSyncCountProvider.notifier).setCount(count),
  );
});
