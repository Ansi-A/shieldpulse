import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

/// Local offline cache of the authenticated user's profile metadata.
///
/// Zero-knowledge note: never stores secret encryption keys (those live solely
/// in [SecureStorageService]) and never fabricates GPS coordinates.
class CachedUserProfiles extends Table {
  TextColumn get id => text()();
  TextColumn get email => text()();
  TextColumn get fullName => text()();
  TextColumn get phoneNumber => text().nullable()();
  TextColumn get emergencyNote => text().nullable()();
  BoolColumn get profileCompleted =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Local offline cache of Trusted Safety Circle summaries (metadata only;
/// symmetric AES-256-GCM keys are stored exclusively in [SecureStorageService]).
class CachedCircles extends Table {
  TextColumn get id => text()();
  TextColumn get ownerId => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get myRole => text()();
  TextColumn get myStatus => text()();
  IntColumn get keyVersion => integer().withDefault(const Constant(1))();
  TextColumn get inviteCode => text().nullable()();
  DateTimeColumn get inviteExpiresAt => dateTime().nullable()();
  IntColumn get activeMemberCount =>
      integer().withDefault(const Constant(1))();
  IntColumn get pendingMemberCount =>
      integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Local safety audit log table prepared for Phase 4 check-ins & SOS events.
class SafetyEventLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get eventType => text()();
  TextColumn get statusCode => text()();
  TextColumn get detail => text()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Phase 5 offline retry queue persisted in SQLite.
///
/// Zero-knowledge note: encrypted alerts are stored strictly as already-sealed
/// AES-256-GCM ciphertext JSON envelopes; never stores secret keys.
class PendingSyncActions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get actionType => text()();
  TextColumn get httpMethod => text()();
  TextColumn get endpointPath => text()();
  TextColumn get payloadJson => text()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
}

@DriftDatabase(
  tables: [
    CachedUserProfiles,
    CachedCircles,
    SafetyEventLogs,
    PendingSyncActions,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(cachedCircles);
          }
          if (from < 3) {
            await m.createTable(pendingSyncActions);
          }
        },
      );

  Future<void> upsertCachedProfile(CachedUserProfilesCompanion entry) {
    return into(cachedUserProfiles).insertOnConflictUpdate(entry);
  }

  Future<CachedUserProfile?> getLatestCachedProfile() {
    return (select(cachedUserProfiles)
          ..orderBy([(t) => OrderingTerm.desc(t.syncedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<void> clearCachedProfiles() {
    return delete(cachedUserProfiles).go();
  }

  Future<void> replaceCachedCircles(List<CachedCirclesCompanion> entries) async {
    await transaction(() async {
      await delete(cachedCircles).go();
      if (entries.isNotEmpty) {
        await batch((b) {
          b.insertAllOnConflictUpdate(cachedCircles, entries);
        });
      }
    });
  }

  Future<List<CachedCircle>> getCachedCircles() {
    return (select(cachedCircles)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  Future<void> clearCachedCircles() {
    return delete(cachedCircles).go();
  }

  Future<int> insertSafetyEventLog({
    required String eventType,
    required String statusCode,
    required String detail,
    DateTime? createdAt,
  }) {
    return into(safetyEventLogs).insert(
      SafetyEventLogsCompanion(
        eventType: Value(eventType),
        statusCode: Value(statusCode),
        detail: Value(detail),
        createdAt: Value((createdAt ?? DateTime.now()).toUtc()),
      ),
    );
  }

  Future<List<SafetyEventLog>> getRecentSafetyEventLogs({int limit = 50}) {
    return (select(safetyEventLogs)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(limit))
        .get();
  }

  Future<void> clearSafetyEventLogs() {
    return delete(safetyEventLogs).go();
  }

  Future<int> enqueuePendingSyncAction({
    required String actionType,
    required String httpMethod,
    required String endpointPath,
    required String payloadJson,
    DateTime? createdAt,
  }) {
    return into(pendingSyncActions).insert(
      PendingSyncActionsCompanion(
        actionType: Value(actionType),
        httpMethod: Value(httpMethod),
        endpointPath: Value(endpointPath),
        payloadJson: Value(payloadJson),
        createdAt: Value((createdAt ?? DateTime.now()).toUtc()),
      ),
    );
  }

  Future<List<PendingSyncAction>> getPendingSyncActions() {
    return (select(pendingSyncActions)
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
  }

  Future<void> incrementPendingSyncRetry(int id, int currentRetryCount) {
    return (update(pendingSyncActions)..where((t) => t.id.equals(id))).write(
      PendingSyncActionsCompanion(retryCount: Value(currentRetryCount + 1)),
    );
  }

  Future<void> deletePendingSyncAction(int id) {
    return (delete(pendingSyncActions)..where((t) => t.id.equals(id))).go();
  }

  Future<void> clearPendingSyncActions() {
    return delete(pendingSyncActions).go();
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbDir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbDir.path, 'shieldpulse_core.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});
