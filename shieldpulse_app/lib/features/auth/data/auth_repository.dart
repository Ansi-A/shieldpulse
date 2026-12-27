import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/database/app_database.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../domain/user_profile.dart';

/// Repository coordinating authentication API calls, secure JWT persistence,
/// and local Drift profile caching.
class AuthRepository {
  AuthRepository({
    required ApiClient apiClient,
    required SecureStorageService secureStorage,
    required AppDatabase database,
  })  : _apiClient = apiClient,
        _secureStorage = secureStorage,
        _database = database;

  final ApiClient _apiClient;
  final SecureStorageService _secureStorage;
  final AppDatabase _database;

  Future<UserProfile> register({
    required String fullName,
    required String email,
    required String password,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/auth/register',
      body: {
        'full_name': fullName.trim(),
        'email': email.trim(),
        'password': password,
      },
    );
    final session = AuthSessionResult.fromJson(json);
    await _persistSession(session.accessToken, session.user);
    return session.user;
  }

  Future<UserProfile> login({
    required String email,
    required String password,
  }) async {
    final json = await _apiClient.postJson(
      '${AppConfig.apiV1Path}/auth/login',
      body: {
        'email': email.trim(),
        'password': password,
      },
    );
    final session = AuthSessionResult.fromJson(json);
    await _persistSession(session.accessToken, session.user);
    return session.user;
  }

  /// Checks secure storage for an existing JWT and verifies it with `/users/me`.
  ///
  /// - If no token exists, returns `null`.
  /// - If the backend rejects the token with 401, clears local session and returns `null`.
  /// - If offline/network error occurs while a cached Drift profile exists,
  ///   returns the cached profile so the user isn't locked out offline.
  Future<UserProfile?> restoreSession() async {
    final token = await _secureStorage.readAccessToken();
    if (token == null || token.isEmpty) {
      return null;
    }

    try {
      final json = await _apiClient.getJson('${AppConfig.apiV1Path}/users/me');
      final user = UserProfile.fromJson(json);
      await _cacheUserProfile(user);
      return user;
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await clearSession();
        return null;
      }
      if (error.isNetworkError) {
        final cached = await _database.getLatestCachedProfile();
        if (cached != null) {
          return UserProfile(
            id: cached.id,
            email: cached.email,
            fullName: cached.fullName,
            phoneNumber: cached.phoneNumber,
            emergencyNote: cached.emergencyNote,
            profileCompleted: cached.profileCompleted,
          );
        }
      }
      rethrow;
    }
  }

  Future<UserProfile> fetchCurrentUser() async {
    final json = await _apiClient.getJson('${AppConfig.apiV1Path}/users/me');
    final user = UserProfile.fromJson(json);
    await _cacheUserProfile(user);
    return user;
  }

  Future<UserProfile> updateProfile({
    required String fullName,
    String? phoneNumber,
    String? emergencyNote,
  }) async {
    final json = await _apiClient.putJson(
      '${AppConfig.apiV1Path}/users/me',
      body: {
        'full_name': fullName.trim(),
        'phone_number': phoneNumber?.trim().isEmpty ?? true
            ? null
            : phoneNumber!.trim(),
        'emergency_note': emergencyNote?.trim().isEmpty ?? true
            ? null
            : emergencyNote!.trim(),
      },
    );
    final user = UserProfile.fromJson(json);
    await _cacheUserProfile(user);
    return user;
  }

  Future<void> clearSession({bool clearPendingSync = true}) async {
    await _secureStorage.clearAuthSession();
    await _database.clearCachedProfiles();
    await _database.clearCachedCircles();
    // SP-007: Wipe local safety audit log so Account A's history never leaks to Account B.
    await _database.clearSafetyEventLogs();
    if (clearPendingSync) {
      await _database.clearPendingSyncActions();
    }
  }

  Future<void> _persistSession(String accessToken, UserProfile user) async {
    await _secureStorage.writeAccessToken(accessToken);
    await _cacheUserProfile(user);
  }

  Future<void> _cacheUserProfile(UserProfile user) async {
    await _database.upsertCachedProfile(
      CachedUserProfilesCompanion(
        id: Value(user.id),
        email: Value(user.email),
        fullName: Value(user.fullName),
        phoneNumber: Value(user.phoneNumber),
        emergencyNote: Value(user.emergencyNote),
        profileCompleted: Value(user.profileCompleted),
        syncedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    apiClient: ref.read(apiClientProvider),
    secureStorage: ref.read(secureStorageProvider),
    database: ref.read(appDatabaseProvider),
  );
});
