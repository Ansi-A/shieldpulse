import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/circle_key_exchange.dart';
import '../../../core/hardware/device_hardware_service.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/offline_sync_queue.dart';
import '../data/auth_repository.dart';
import '../domain/user_profile.dart';

enum AuthStatus {
  checking,
  unauthenticated,
  authenticated,
}

class AuthState {
  const AuthState({
    required this.status,
    this.user,
    this.isSubmitting = false,
    this.errorMessage,
  });

  const AuthState.checking() : this(status: AuthStatus.checking);

  const AuthState.unauthenticated({
    bool isSubmitting = false,
    String? errorMessage,
  }) : this(
          status: AuthStatus.unauthenticated,
          isSubmitting: isSubmitting,
          errorMessage: errorMessage,
        );

  const AuthState.authenticated(
    UserProfile user, {
    bool isSubmitting = false,
    String? errorMessage,
  }) : this(
          status: AuthStatus.authenticated,
          user: user,
          isSubmitting: isSubmitting,
          errorMessage: errorMessage,
        );

  final AuthStatus status;
  final UserProfile? user;
  final bool isSubmitting;
  final String? errorMessage;

  AuthState copyWith({
    AuthStatus? status,
    UserProfile? user,
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: user ?? this.user,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthState.checking();

  Future<void> initialize() async {
    state = const AuthState.checking();
    await ref.read(apiBaseUrlProvider.notifier).loadSavedUrl();

    try {
      final restoredUser = await ref.read(authRepositoryProvider).restoreSession();
      if (restoredUser != null) {
        state = AuthState.authenticated(restoredUser);
      } else {
        state = const AuthState.unauthenticated();
      }
    } on ApiException catch (error) {
      state = AuthState.unauthenticated(errorMessage: error.message);
    } catch (_) {
      state = const AuthState.unauthenticated(
        errorMessage: 'Unable to restore session. Please sign in.',
      );
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final user = await ref.read(authRepositoryProvider).login(
            email: email,
            password: password,
          );
      state = AuthState.authenticated(user);
      return true;
    } on ApiException catch (error) {
      state = AuthState.unauthenticated(errorMessage: error.message);
      return false;
    } catch (_) {
      state = const AuthState.unauthenticated(
        errorMessage: 'Unexpected error while signing in. Please try again.',
      );
      return false;
    }
  }

  Future<bool> register({
    required String fullName,
    required String email,
    required String password,
  }) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final user = await ref.read(authRepositoryProvider).register(
            fullName: fullName,
            email: email,
            password: password,
          );
      state = AuthState.authenticated(user);
      return true;
    } on ApiException catch (error) {
      state = AuthState.unauthenticated(errorMessage: error.message);
      return false;
    } catch (_) {
      state = const AuthState.unauthenticated(
        errorMessage: 'Unexpected error while creating your account.',
      );
      return false;
    }
  }

  Future<bool> updateProfile({
    required String fullName,
    String? phoneNumber,
    String? emergencyNote,
  }) async {
    final currentUser = state.user;
    if (currentUser == null) return false;

    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final updated = await ref.read(authRepositoryProvider).updateProfile(
            fullName: fullName,
            phoneNumber: phoneNumber,
            emergencyNote: emergencyNote,
          );
      state = AuthState.authenticated(updated);
      return true;
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        ref.read(circleKeyExchangeProvider).clearCachedIdentity();
        await ref.read(authRepositoryProvider).clearSession();
        state = AuthState.unauthenticated(errorMessage: error.message);
        return false;
      }
      state = AuthState.authenticated(
        currentUser,
        errorMessage: error.message,
      );
      return false;
    } catch (_) {
      state = AuthState.authenticated(
        currentUser,
        errorMessage: 'Unable to save your profile right now.',
      );
      return false;
    }
  }

  Future<void> refreshProfile() async {
    if (state.status != AuthStatus.authenticated) return;
    try {
      final freshUser = await ref.read(authRepositoryProvider).fetchCurrentUser();
      state = AuthState.authenticated(freshUser);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        ref.read(circleKeyExchangeProvider).clearCachedIdentity();
        await ref.read(authRepositoryProvider).clearSession();
        state = AuthState.unauthenticated(errorMessage: error.message);
      }
    }
  }

  Future<void> logout({bool discardPendingOfflineActions = true}) async {
    // QP-ADV-006: Best-effort disarm server Dead-Man's Switch BEFORE clearing
    // the JWT so intentional sign-out never triggers a false forced-poweroff
    // emergency 75 seconds later.
    try {
      await ref.read(apiClientProvider).postJson(
        '/api/v1/safety/heartbeat',
        body: const {
          'battery_percent': 100,
          'is_charging': false,
          'monitoring_mode': 'idle',
          'watchdog_armed': false,
          'timeout_seconds': 75,
        },
      );
    } catch (_) {
      // Non-fatal if offline or token already expired.
    }
    ref.read(circleKeyExchangeProvider).clearCachedIdentity();
    await ref.read(deviceHardwareServiceProvider).clearNativeCovertState();
    await ref.read(authRepositoryProvider).clearSession(
          clearPendingSync: discardPendingOfflineActions,
        );
    if (discardPendingOfflineActions) {
      ref.read(pendingSyncCountProvider.notifier).setCount(0);
    }
    state = const AuthState.unauthenticated();
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);
