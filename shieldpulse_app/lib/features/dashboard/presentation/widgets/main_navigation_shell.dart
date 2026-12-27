import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/offline_sync_queue.dart';
import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/notifications/local_notification_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/data/circles_repository.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/domain/ml/on_device_ml_bundle.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/domain/impact_detector_pipeline.dart';
import '../../../safety/presentation/deadman_heartbeat_controller.dart';
import '../../../safety/presentation/safety_controller.dart';
import '../../../safety/presentation/stealth_mode_controller.dart';
import '../../../safety/presentation/widgets/impact_check_modal.dart';
import '../../../safety/presentation/widgets/stealth_disguise_overlay.dart';
import '../../../you/presentation/screens/ai_sensor_lab_screen.dart';
import '../../../you/presentation/widgets/permissions_readiness_card.dart';

/// Monochrome 5-destination navigation shell (Spec §4):
/// 1. Home  2. Map  3. Circles  4. Activity  5. You
class MainNavigationShell extends ConsumerStatefulWidget {
  const MainNavigationShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainNavigationShell> createState() =>
      _MainNavigationShellState();
}

class _MainNavigationShellState extends ConsumerState<MainNavigationShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  bool _isApprovingBanner = false;
  bool _isImpactModalOpen = false;
  bool _isAppForeground = true;
  DateTime? _lastBackPressedAt;
  StreamSubscription<DeviceHardwareEvent>? _impactEventSub;
  static const _impactPipeline = ImpactDetectorPipeline();
  late final AnimationController _tabGlideController;
  int _lastBranchIndex = 0;
  double _glideDirection = 1.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastBranchIndex = widget.navigationShell.currentIndex;
    _tabGlideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: 1.0,
    );
    Future.microtask(() async {
      if (!mounted) return;
      await ref.read(localNotificationServiceProvider).initialize();
      if (!mounted) return;
      await ref.read(encryptedMapControllerProvider.notifier).initialize();
      if (!mounted) return;
      _attachImpactSensorListener();
      await _drainPendingBackgroundSosOutbox();
      await _promptStartupPermissionsIfNeeded();
    });
  }

  Future<void> _drainPendingBackgroundSosOutbox() async {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final pending = await ref
        .read(deviceHardwareServiceProvider)
        .consumePendingBackgroundSosOutbox();
    if (pending.isEmpty || !mounted) return;
    final queue = ref.read(offlineSyncQueueProvider);
    for (final payload in pending) {
      await queue.enqueue(
        actionType: 'safety_sos',
        httpMethod: 'POST',
        endpointPath: '/api/v1/safety/sos',
        body: payload,
      );
    }
    await queue.flushQueue(ignoreBackoff: true);
    if (mounted) {
      await ref.read(safetyControllerProvider.notifier).refreshAll();
    }
  }

  void _attachImpactSensorListener() {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final hw = ref.read(deviceHardwareServiceProvider);
    final impactEnabled = ref.read(appPreferencesProvider).impactDetectionEnabled;
    unawaited(hw.setImpactDetectionEnabled(impactEnabled));
    _impactEventSub?.cancel();
    _impactEventSub = hw.hardwareEvents().listen((event) {
      if (event.type == 'impact_candidate' && event.impactFeatures != null) {
        unawaited(_handleImpactCandidate(event.impactFeatures!));
      }
    });
  }

  Future<void> _handleImpactCandidate(List<double> rawFeatures) async {
    if (!mounted || _isImpactModalOpen) return;
    if (ref.read(isImpactSensorLabOpenProvider)) return;
    if (!ref.read(appPreferencesProvider).impactDetectionEnabled) return;
    final model = ref.read(onDeviceMlBundleProvider).valueOrNull?.impactDetectorModel;
    final liveSpeedKmh = ref.read(encryptedMapControllerProvider).mySpeedKmh;
    final evaluation = _impactPipeline.evaluateFeatures(
      rawFeatures,
      model: model,
      gpsSpeedDropKmhOverride:
          (liveSpeedKmh != null && liveSpeedKmh >= 15.0) ? liveSpeedKmh : 0.0,
    );
    if (!evaluation.isImpactDetected || !mounted) return;

    if (!_isAppForeground) {
      unawaited(
        ref.read(localNotificationServiceProvider).showDecryptedSafetyAlert(
              title: 'Fall / Crash Detected — Tap to Cancel',
              body:
                  'SOS countdown active (${evaluation.peakAccG.toStringAsFixed(1)}g). Open ShieldPulse within 15s to cancel.',
              dedupKey:
                  'impact:${DateTime.now().toUtc().millisecondsSinceEpoch}',
              routePayload: '/dashboard',
              isEmergency: true,
            ),
      );
    }

    _isImpactModalOpen = true;
    try {
      final shouldSendSos = await showImpactCheckModal(
        context,
        result: evaluation,
      );
      if (shouldSendSos && mounted) {
        await ref.read(safetyControllerProvider.notifier).confirmSosNow(
              noteOverride:
                  '${evaluation.reasonLabel} (${evaluation.peakAccG.toStringAsFixed(1)}g • ${evaluation.confidencePercent}% on-device AI)',
            );
      }
    } finally {
      _isImpactModalOpen = false;
    }
  }

  Future<void> _promptStartupPermissionsIfNeeded() async {
    if (!mounted || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;
    try {
      final storage = ref.read(secureStorageProvider);
      final alreadyPrompted = await storage.readPermissionsPromptSeen(user.id);
      if (alreadyPrompted || !mounted) return;
      final perms = await ref
          .read(deviceHardwareServiceProvider)
          .checkRuntimePermissions();
      if ((!perms.accessibility || !perms.microphone) && mounted) {
        await storage.writePermissionsPromptSeen(user.id);
        if (!mounted) return;
        await showAccessibilitySetupSheet(context, ref);
      }
    } catch (_) {
      // Ignore in headless tests without platform channels.
    }
  }

  @override
  void didUpdateWidget(covariant MainNavigationShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.navigationShell.currentIndex;
    if (nextIndex != _lastBranchIndex) {
      _glideDirection = nextIndex > _lastBranchIndex ? 1.0 : -1.0;
      _lastBranchIndex = nextIndex;
      final reducedMotion = ref.read(appPreferencesProvider).reducedMotion;
      if (!reducedMotion) {
        _tabGlideController.forward(from: 0.0);
      } else {
        _tabGlideController.value = 1.0;
      }
    }
  }

  @override
  void dispose() {
    _impactEventSub?.cancel();
    _tabGlideController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isFg = state == AppLifecycleState.resumed;
    if (_isAppForeground != isFg && mounted) {
      setState(() => _isAppForeground = isFg);
    }
    ref.read(encryptedMapControllerProvider.notifier).setAppForeground(isFg);
    if (isFg) {
      ref.read(realtimeSyncControllerProvider.notifier).onAppResumed();
      ref.read(localNotificationServiceProvider).refreshPermissionStatus();
    }
  }

  void _onDestinationSelected(int index) {
    if (index != widget.navigationShell.currentIndex) {
      SpHaptics.selection();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  Future<void> _handleQuickApprove(PendingJoinRequestBanner req) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null || _isApprovingBanner) return;
    setState(() => _isApprovingBanner = true);
    try {
      final repo = ref.read(circlesRepositoryProvider);
      final detail = await repo.fetchCircleDetail(
        userId: user.id,
        circleId: req.circleId,
      );
      final target = detail.pendingMembers
          .where((m) => m.id == req.memberId)
          .firstOrNull;
      if (target != null) {
        await repo.approveMember(
          userId: user.id,
          circle: detail,
          member: target,
        );
        unawaited(
          ref.read(circlesListControllerProvider.notifier).silentRefresh(),
        );
        unawaited(
          ref
              .read(circleDetailControllerProvider(req.circleId).notifier)
              .silentRefresh(),
        );
      }
      ref.read(pendingJoinRequestBannerProvider.notifier).state = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              '${req.requesterName} joined ${req.circleName}. Encryption keys & live locations synced!',
            ),
          ),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppColors.statusEmergency,
            content: Text(e.message),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isApprovingBanner = false);
    }
  }

  Future<void> _handleQuickDecline(PendingJoinRequestBanner req) async {
    if (_isApprovingBanner) return;
    setState(() => _isApprovingBanner = true);
    try {
      final user = ref.read(authControllerProvider).user;
      if (user != null) {
        await ref.read(circlesRepositoryProvider).rejectMember(
              userId: user.id,
              circleId: req.circleId,
              memberId: req.memberId,
            );
        await ref.read(circlesListControllerProvider.notifier).silentRefresh();
      }
      ref.read(pendingJoinRequestBannerProvider.notifier).state = null;
    } catch (_) {
      ref.read(pendingJoinRequestBannerProvider.notifier).state = null;
    } finally {
      if (mounted) setState(() => _isApprovingBanner = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(realtimeSyncControllerProvider);
    ref.watch(deadmanHeartbeatProvider);
    ref.listen<bool>(
      appPreferencesProvider.select((p) => p.impactDetectionEnabled),
      (_, enabled) {
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          unawaited(
            ref
                .read(deviceHardwareServiceProvider)
                .setImpactDetectionEnabled(enabled),
          );
        }
      },
    );
    final stealthActive = ref.watch(
      stealthModeProvider.select((s) => s.isActive),
    );
    final scheme = Theme.of(context).colorScheme;
    final statusColors = context.statusColors;
    final circles = ref.watch(circlesListControllerProvider).valueOrNull ?? const [];
    final pendingBanner = ref.watch(pendingJoinRequestBannerProvider);
    final pendingApprovals = circles
        .where((c) => c.isOwner)
        .fold<int>(0, (sum, c) => sum + c.pendingMemberCount);
    final activeSosCount =
        ref.watch(safetyControllerProvider).activeSosAlerts.length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Never exit while covert stealth disguise is active.
        if (stealthActive) return;
        // On Zones, Circle, Activity, or Settings tabs, back returns to Home
        // instead of exiting to the Android home screen.
        if (widget.navigationShell.currentIndex != 0) {
          _onDestinationSelected(0);
          return;
        }
        // On Home tab, require a double-back within 2 seconds to exit cleanly.
        final now = DateTime.now();
        if (_lastBackPressedAt != null &&
            now.difference(_lastBackPressedAt!) < const Duration(seconds: 2)) {
          SystemNavigator.pop();
          return;
        }
        _lastBackPressedAt = now;
        SpHaptics.selection();
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
            content: Text('Press back again to exit ShieldPulse'),
          ),
        );
      },
      child: TickerMode(
        enabled: _isAppForeground,
        child: Stack(
          children: [
        Scaffold(
          body: Stack(
            children: [
              AnimatedBuilder(
            animation: _tabGlideController,
            builder: (context, child) {
              final t = Curves.easeOutCubic.transform(_tabGlideController.value);
              final dx = _glideDirection * (1.0 - t) * 26.0;
              final opacity = (0.45 + 0.55 * t).clamp(0.0, 1.0);
              final scale = 0.986 + 0.014 * t;
              return Opacity(
                opacity: opacity,
                child: Transform.translate(
                  offset: Offset(dx, 0),
                  child: Transform.scale(
                    scale: scale,
                    child: child,
                  ),
                ),
              );
            },
            child: widget.navigationShell,
          ),
          if (pendingBanner != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Material(
                    elevation: 4,
                    color: scheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: scheme.primary, width: 1.2),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SpAvatar(
                                name: pendingBanner.requesterName,
                                radius: 18,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${pendingBanner.requesterName} scanned your QR',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                    ),
                                    Text(
                                      'Approve to seal E2EE key & share live locations in ${pendingBanner.circleName}.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: _isApprovingBanner
                                    ? null
                                    : () => ref
                                        .read(
                                          pendingJoinRequestBannerProvider
                                              .notifier,
                                        )
                                        .state = null,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                tooltip: 'Dismiss',
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.end,
                            children: [
                              OutlinedButton(
                                onPressed: _isApprovingBanner
                                    ? null
                                    : () => _handleQuickDecline(pendingBanner),
                                child: const Text('Decline'),
                              ),
                              FilledButton.icon(
                                onPressed: _isApprovingBanner
                                    ? null
                                    : () => _handleQuickApprove(pendingBanner),
                                icon: _isApprovingBanner
                                    ? const ShieldPulseLoader(
                                        size: 16,
                                        showBackground: false,
                                      )
                                    : const Icon(
                                        Icons.verified_user_outlined,
                                        size: 16,
                                      ),
                                label: const Text('Approve & Share'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : scheme.outline,
              width: 1,
            ),
          ),
        ),
        child: NavigationBar(
          backgroundColor: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF09090B)
              : null,
          indicatorColor: Theme.of(context).brightness == Brightness.dark
              ? Colors.white.withValues(alpha: 0.12)
              : null,
          selectedIndex: widget.navigationShell.currentIndex,
          onDestinationSelected: _onDestinationSelected,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            const NavigationDestination(
              icon: Icon(Icons.layers_outlined),
              selectedIcon: Icon(Icons.layers_rounded),
              label: 'Zones',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: pendingApprovals > 0,
                backgroundColor: statusColors.attention,
                child: const Icon(Icons.groups_outlined),
              ),
              selectedIcon: Badge(
                isLabelVisible: pendingApprovals > 0,
                backgroundColor: statusColors.attention,
                child: const Icon(Icons.groups_rounded),
              ),
              label: 'Circle',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: activeSosCount > 0,
                backgroundColor: statusColors.emergency,
                child: const Icon(Icons.timeline_outlined),
              ),
              selectedIcon: Badge(
                isLabelVisible: activeSosCount > 0,
                backgroundColor: statusColors.emergency,
                child: const Icon(Icons.timeline_rounded),
              ),
              label: 'Activity',
            ),
            const NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    ),
        if (stealthActive) const StealthDisguiseOverlay(),
        ],
        ),
      ),
    );
  }
}
