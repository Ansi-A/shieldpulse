import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/circle_key_exchange.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../maps/presentation/encrypted_map_controller.dart';
import '../data/circles_repository.dart';
import '../domain/circle_models.dart';

/// Live incoming QR/invite join request surfaced to the circle owner from any tab
/// so they can tap "Approve & Share" in one tap.
class PendingJoinRequestBanner {
  const PendingJoinRequestBanner({
    required this.circleId,
    required this.circleName,
    required this.memberId,
    required this.requesterName,
  });

  final String circleId;
  final String circleName;
  final String memberId;
  final String requesterName;
}

final pendingJoinRequestBannerProvider =
    StateProvider<PendingJoinRequestBanner?>((ref) => null);

/// Exposes the authenticated user's local X25519 identity key fingerprint.
final deviceIdentityFingerprintProvider = FutureProvider<String?>((ref) async {
  final user = ref.watch(authControllerProvider).user;
  if (user == null) return null;
  final identity = await ref
      .read(circleKeyExchangeProvider)
      .ensureIdentityKeyPair(user.id);
  return identity.fingerprint;
});

/// Manages the authenticated user's list of Trusted Safety Circles.
class CirclesListController extends AsyncNotifier<List<SafetyCircleSummary>> {
  @override
  Future<List<SafetyCircleSummary>> build() async {
    final authState = ref.watch(authControllerProvider);
    final user = authState.user;
    if (authState.status != AuthStatus.authenticated || user == null) {
      return const [];
    }
    final circles = await ref.read(circlesRepositoryProvider).fetchCircles(
          userId: user.id,
          knownServerPublicKey: user.publicKeyBase64,
        );
    _schedulePendingKeyRotations(circles);
    return circles;
  }

  /// QP-ADV-002: If any circle owned by this user has `keyRotationRequired`
  /// persisted on the server (e.g. a member left while owner was offline or
  /// during a backend restart), automatically rotate the circle key now.
  void _schedulePendingKeyRotations(List<SafetyCircleSummary> circles) {
    for (final c in circles) {
      if (c.isOwner && c.isActive && c.keyRotationRequired) {
        Future.microtask(
          () => ref
              .read(circleDetailControllerProvider(c.id).notifier)
              .autoRotateKeyAfterDeparture(),
        );
      }
    }
  }

  Future<void> refresh() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    // Never replace already-rendered circles with AsyncLoading (prevents screen shake/jump).
    if (!state.hasValue) {
      state = const AsyncLoading();
    }
    final next = await AsyncValue.guard(
      () => ref.read(circlesRepositoryProvider).fetchCircles(
            userId: user.id,
            knownServerPublicKey: user.publicKeyBase64,
          ),
    );
    if (next.hasValue || !state.hasValue) {
      state = next;
    }
  }

  /// Smooth background sync triggered by WebSocket events (no loading flicker).
  Future<void> silentRefresh() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    try {
      final fresh = await ref.read(circlesRepositoryProvider).fetchCircles(
            userId: user.id,
            knownServerPublicKey: user.publicKeyBase64,
          );
      state = AsyncData(fresh);
      _schedulePendingKeyRotations(fresh);
    } catch (_) {
      // Keep current rendered data if a background refresh fails transiently.
    }
  }

  Future<SafetyCircleDetail> createCircle({
    required String name,
    String? description,
  }) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) {
      throw StateError('User must be signed in to create a circle.');
    }
    final created = await ref.read(circlesRepositoryProvider).createCircle(
          userId: user.id,
          name: name,
          description: description,
          knownServerPublicKey: user.publicKeyBase64,
        );
    await refresh();
    await ref
        .read(encryptedMapControllerProvider.notifier)
        .syncAfterCircleChange(
          preferredCircleId: created.id,
          autoStartSharingIfPermitted: true,
        );
    return created;
  }

  Future<SafetyCircleSummary> joinCircle(String inviteCode) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) {
      throw StateError('User must be signed in to join a circle.');
    }
    final joined = await ref.read(circlesRepositoryProvider).joinCircle(
          userId: user.id,
          inviteCode: inviteCode,
          knownServerPublicKey: user.publicKeyBase64,
        );
    await refresh();
    return joined;
  }
}

final circlesListControllerProvider =
    AsyncNotifierProvider<CirclesListController, List<SafetyCircleSummary>>(
  CirclesListController.new,
);

/// Manages detailed view, invite rotation, and zero-knowledge member approvals
/// for a single Trusted Safety Circle.
class CircleDetailController
    extends FamilyAsyncNotifier<SafetyCircleDetail, String> {
  @override
  Future<SafetyCircleDetail> build(String arg) async {
    final user = ref.watch(authControllerProvider).user;
    if (user == null) {
      throw StateError('User must be signed in to view circle details.');
    }
    return ref.read(circlesRepositoryProvider).fetchCircleDetail(
          userId: user.id,
          circleId: arg,
        );
  }

  Future<void> refresh() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    state = await AsyncValue.guard(
      () => ref.read(circlesRepositoryProvider).fetchCircleDetail(
            userId: user.id,
            circleId: arg,
          ),
    );
  }

  /// Smooth background sync triggered by WebSocket events.
  Future<void> silentRefresh() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    try {
      final fresh = await ref.read(circlesRepositoryProvider).fetchCircleDetail(
            userId: user.id,
            circleId: arg,
          );
      state = AsyncData(fresh);
      _schedulePendingKeyRotations(fresh);
    } catch (_) {
      // Preserve currently visible detail on transient network hiccups.
    }
  }

  Future<void> approveMember(CircleMemberInfo member) async {
    final user = ref.read(authControllerProvider).user;
    final current = state.valueOrNull;
    if (user == null || current == null) return;

    final updated = await ref.read(circlesRepositoryProvider).approveMember(
          userId: user.id,
          circle: current,
          member: member,
        );
    state = AsyncData(updated);
    await ref.read(circlesListControllerProvider.notifier).silentRefresh();
    await ref
        .read(encryptedMapControllerProvider.notifier)
        .syncAfterCircleChange(
          preferredCircleId: arg,
          autoStartSharingIfPermitted: true,
        );
  }

  Future<void> rejectMember(CircleMemberInfo member) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final updated = await ref.read(circlesRepositoryProvider).rejectMember(
          userId: user.id,
          circleId: arg,
          memberId: member.id,
        );
    state = AsyncData(updated);
    ref.invalidate(circlesListControllerProvider);
  }

  Future<void> removeMember(CircleMemberInfo member) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final updated = await ref.read(circlesRepositoryProvider).removeMember(
          userId: user.id,
          circleId: arg,
          memberId: member.id,
        );
    state = AsyncData(updated);
    await ref.read(circlesListControllerProvider.notifier).silentRefresh();
    await ref
        .read(encryptedMapControllerProvider.notifier)
        .syncAfterCircleChange(preferredCircleId: arg);
  }

  /// Automatically rotates the circle AES-256-GCM key after a non-owner member
  /// voluntarily leaves so the departed member cannot decrypt future traffic.
  Future<void> autoRotateKeyAfterDeparture() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    try {
      final latest = await ref
          .read(circlesRepositoryProvider)
          .fetchCircleDetail(userId: user.id, circleId: arg);
      if (!latest.isOwner || latest.activeMembers.isEmpty) return;
      final rotated = await ref.read(circlesRepositoryProvider).rotateCircleKey(
            userId: user.id,
            circle: latest,
          );
      state = AsyncData(rotated);
      await ref.read(circlesListControllerProvider.notifier).silentRefresh();
      await ref
          .read(encryptedMapControllerProvider.notifier)
          .syncAfterCircleChange(preferredCircleId: arg);
    } catch (_) {
      // Non-fatal: owner can still manually retry rotation if a member lacks a key.
    }
  }

  Future<void> rotateInviteCode() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    final updated = await ref.read(circlesRepositoryProvider).rotateInviteCode(
          userId: user.id,
          circleId: arg,
        );
    state = AsyncData(updated);
    ref.invalidate(circlesListControllerProvider);
  }

  Future<void> leaveCircle() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    await ref.read(circlesRepositoryProvider).leaveCircle(
          userId: user.id,
          circleId: arg,
        );
    await ref.read(circlesListControllerProvider.notifier).silentRefresh();
    await ref
        .read(encryptedMapControllerProvider.notifier)
        .syncAfterCircleChange(removedCircleId: arg);
  }

  Future<void> deleteCircle() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    await ref.read(circlesRepositoryProvider).deleteCircle(
          userId: user.id,
          circleId: arg,
        );
    await ref.read(circlesListControllerProvider.notifier).silentRefresh();
    await ref
        .read(encryptedMapControllerProvider.notifier)
        .syncAfterCircleChange(removedCircleId: arg);
  }
}

final circleDetailControllerProvider = AsyncNotifierProvider.family<
    CircleDetailController, SafetyCircleDetail, String>(
  CircleDetailController.new,
);

/// Lightweight cached roster entry representing an active member inside a
/// specific Trusted Safety Circle.
class ConnectedCircleMember {
  const ConnectedCircleMember({
    required this.userId,
    required this.fullName,
    required this.role,
    required this.circleId,
    required this.circleName,
    this.phoneNumber,
    this.isSharingLocation = false,
    this.locationUpdatedAt,
  });

  final String userId;
  final String fullName;
  final String role;
  final String circleId;
  final String circleName;
  final String? phoneNumber;
  final bool isSharingLocation;
  final DateTime? locationUpdatedAt;

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'full_name': fullName,
        'role': role,
        'circle_id': circleId,
        'circle_name': circleName,
        if (phoneNumber != null) 'phone_number': phoneNumber,
        'is_sharing_location': isSharingLocation,
        if (locationUpdatedAt != null)
          'location_updated_at': locationUpdatedAt!.toUtc().toIso8601String(),
      };

  static ConnectedCircleMember? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    final userId = raw['user_id']?.toString().trim() ?? '';
    final fullName = raw['full_name']?.toString().trim() ?? '';
    final circleId = raw['circle_id']?.toString().trim() ?? '';
    final circleName = raw['circle_name']?.toString().trim() ?? '';
    if (userId.isEmpty || fullName.isEmpty || circleId.isEmpty) return null;
    return ConnectedCircleMember(
      userId: userId,
      fullName: fullName,
      role: raw['role']?.toString() ?? 'member',
      circleId: circleId,
      circleName: circleName.isEmpty ? 'Circle' : circleName,
      phoneNumber: raw['phone_number']?.toString(),
      isSharingLocation: raw['is_sharing_location'] == true,
      locationUpdatedAt: raw['location_updated_at'] is String
          ? DateTime.tryParse(raw['location_updated_at'] as String)
          : null,
    );
  }
}

/// Persists and syncs every active circle member across all of the user's
/// Trusted Safety Circles so the Home screen immediately displays all
/// connected members (online or offline) along with their circle names.
class ConnectedCircleMembersController
    extends Notifier<List<ConnectedCircleMember>> {
  @override
  List<ConnectedCircleMember> build() {
    final authState = ref.watch(authControllerProvider);
    final user = authState.user;
    if (authState.status != AuthStatus.authenticated || user == null) {
      return const [];
    }
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final circlesLoaded = circlesAsync.hasValue;
    final circles = (circlesAsync.valueOrNull ??
            const <SafetyCircleSummary>[])
        .where((c) => c.isActive)
        .toList(growable: false);

    // Capture dependencies synchronously inside build() so async work never
    // calls ref.read() after a dependency invalidation.
    final storage = ref.read(secureStorageProvider);
    final repo = ref.read(circlesRepositoryProvider);
    var cancelled = false;
    ref.onDispose(() => cancelled = true);

    Future.microtask(
      () => _hydrateAndSync(
        userId: user.id,
        activeCircles: circles,
        circlesLoaded: circlesLoaded,
        storage: storage,
        repo: repo,
        isCancelled: () => cancelled,
      ),
    );
    return stateOrEmpty;
  }

  List<ConnectedCircleMember> get stateOrEmpty {
    try {
      return state;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _hydrateAndSync({
    required String userId,
    required List<SafetyCircleSummary> activeCircles,
    required bool circlesLoaded,
    required SecureStorageService storage,
    required CirclesRepository repo,
    required bool Function() isCancelled,
  }) async {
    // If server confirmed 0 active circles, wipe stale cached members immediately.
    if (circlesLoaded && activeCircles.isEmpty) {
      if (!isCancelled()) {
        state = const [];
      }
      await storage.writeCachedConnectedMembersJson(userId, '[]');
      return;
    }

    // 1. Hydrate immediately from local device cache (works offline & cold start).
    if (stateOrEmpty.isEmpty) {
      final cachedRaw = await storage.readCachedConnectedMembersJson(userId);
      if (isCancelled()) return;
      if (cachedRaw != null) {
        try {
          final decoded = jsonDecode(cachedRaw);
          if (decoded is List) {
            final parsed = decoded
                .map(ConnectedCircleMember.tryFromJson)
                .whereType<ConnectedCircleMember>()
                .toList(growable: false);
            if (parsed.isNotEmpty && !isCancelled()) {
              state = parsed;
            }
          }
        } catch (_) {}
      }
    }

    if (activeCircles.isEmpty || isCancelled()) return;

    // 2. Fetch fresh member rosters for all active circles in parallel.
    final results = await Future.wait(
      activeCircles.map((circle) async {
        try {
          return await repo.fetchCircleDetail(
            userId: userId,
            circleId: circle.id,
          );
        } catch (_) {
          return null;
        }
      }),
    );
    if (isCancelled()) return;

    final fetchedDetails = results.whereType<SafetyCircleDetail>().toList();
    if (fetchedDetails.isEmpty) return; // Offline — keep cached roster!

    final roster = <ConnectedCircleMember>[];
    for (final detail in fetchedDetails) {
      for (final member in detail.activeMembers) {
        roster.add(
          ConnectedCircleMember(
            userId: member.userId,
            fullName: member.fullName,
            role: member.role,
            circleId: detail.id,
            circleName: detail.name,
            phoneNumber: member.phoneNumber,
            isSharingLocation: member.isSharingLocation,
            locationUpdatedAt: member.locationUpdatedAt,
          ),
        );
      }
    }

    if (isCancelled()) return;
    state = List.unmodifiable(roster);
    unawaited(
      storage.writeCachedConnectedMembersJson(
        userId,
        jsonEncode(roster.map((m) => m.toJson()).toList(growable: false)),
      ),
    );
  }
}

final connectedCircleMembersProvider = NotifierProvider<
    ConnectedCircleMembersController, List<ConnectedCircleMember>>(
  ConnectedCircleMembersController.new,
);
