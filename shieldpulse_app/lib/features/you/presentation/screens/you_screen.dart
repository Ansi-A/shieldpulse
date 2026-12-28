import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/domain/circle_models.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/data/safety_repository.dart';
import '../../../safety/presentation/safety_controller.dart';
import 'advanced_settings_screen.dart';

/// Primary Settings tab — calm, effortless, human-first controls.
///
/// Power-user tools (permissions checklist, AI Sensor Lab, covert SOS disguise,
/// SIM slot selector, X25519 fingerprint, server URL) live cleanly inside
/// [AdvancedSettingsScreen] one tap away.
class YouScreen extends ConsumerWidget {
  const YouScreen({super.key});

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final safetyState = ref.read(safetyControllerProvider);
    final pendingSos =
        await ref.read(safetyRepositoryProvider).getPendingOfflineSosState();

    if (!context.mounted) return;
    final hasEmergencyConcern =
        pendingSos.hasPendingSos || safetyState.isSosActive;
    final isUnsent =
        pendingSos.hasPendingSos || safetyState.isSosQueuedLocally;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(
          hasEmergencyConcern
              ? (isUnsent
                  ? 'Unsent Emergency SOS Pending'
                  : 'Active Emergency SOS')
              : 'Sign out of ShieldPulse?',
        ),
        content: Text(
          hasEmergencyConcern
              ? (isUnsent
                  ? 'You have an unsent Emergency SOS waiting in the offline queue. Signing out now will discard it before it reaches your circles.'
                  : 'Your Emergency SOS is still active in your circles. Signing out will stop live GPS and notifications on this device.')
              : 'Live location sharing will stop on this device. Your local encryption keys stay protected on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: hasEmergencyConcern
                ? FilledButton.styleFrom(
                    backgroundColor:
                        Theme.of(dialogContext).colorScheme.error,
                    foregroundColor:
                        Theme.of(dialogContext).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              hasEmergencyConcern ? 'Sign Out Anyway' : 'Sign out',
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (ref.read(encryptedMapControllerProvider).isSharingLive) {
      await ref.read(encryptedMapControllerProvider.notifier).stopLiveSharing();
    }
    await ref.read(authControllerProvider.notifier).logout();
  }

  void _openAdvanced(BuildContext context) {
    SpHaptics.selection();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const AdvancedSettingsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final isSharingLive = ref.watch(
      encryptedMapControllerProvider.select((s) => s.isSharingLive),
    );
    final (activeCircleCount, syncedCount) = ref.watch(
      circlesListControllerProvider.select((async) {
        final active =
            (async.valueOrNull ?? const []).where((c) => c.isActive);
        var total = 0;
        var synced = 0;
        for (final c in active) {
          total++;
          if (c.keyStatus == CircleKeyStatus.synced) synced++;
        }
        return (total, synced);
      }),
    );
    final prefs = ref.watch(appPreferencesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(480),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // 1. Profile & Emergency Info
          SpSurfaceCard(
            onTap: () => context.push('/profile'),
            child: Row(
              children: [
                SpAvatar(
                  name: user?.fullName ?? 'You',
                  radius: 26,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.fullName ?? 'Your Profile',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        user?.email ?? '',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        user?.emergencyNote?.isNotEmpty == true
                            ? 'Emergency ICE note ready'
                            : 'Add phone & emergency ICE note',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'Location & sharing'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: AdvancedSettingIcon(
                    icon: isSharingLive
                        ? Icons.location_on_outlined
                        : Icons.location_off_outlined,
                    tone: isSharingLive ? SpTone.safe : SpTone.offline,
                  ),
                  title: const Text('Live location sharing'),
                  subtitle: Text(
                    isSharingLive
                        ? 'Sharing live with your circles — tap to pause.'
                        : 'Private — only you can see your map.',
                  ),
                  trailing: SpStatusPill(
                    label: isSharingLive ? 'On' : 'Private',
                    icon: isSharingLive
                        ? Icons.location_on_outlined
                        : Icons.lock_outline_rounded,
                    tone: isSharingLive ? SpTone.safe : SpTone.offline,
                  ),
                  onTap: () async {
                    SpHaptics.selection();
                    if (isSharingLive) {
                      await ref
                          .read(encryptedMapControllerProvider.notifier)
                          .stopLiveSharing();
                      if (!context.mounted) return;
                      final err =
                          ref.read(encryptedMapControllerProvider).errorMessage;
                      final messenger = ScaffoldMessenger.of(context);
                      messenger.clearSnackBars();
                      messenger.showSnackBar(
                        SnackBar(
                          behavior: SnackBarBehavior.floating,
                          dismissDirection: DismissDirection.horizontal,
                          duration: const Duration(seconds: 4),
                          content: Text(
                            err ?? 'Sharing paused — only you can see your map.',
                          ),
                        ),
                      );
                    } else {
                      context.go('/maps');
                    }
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const AdvancedSettingIcon(
                    icon: Icons.groups_outlined,
                  ),
                  title: const Text('Trusted circles'),
                  subtitle: Text(
                    activeCircleCount == 0
                        ? 'Add family or close friends via QR'
                        : '$activeCircleCount active • $syncedCount private & synced',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.go('/circles'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const AdvancedSettingIcon(
                    icon: Icons.layers_outlined,
                  ),
                  title: const Text('Safe Zones & Trips'),
                  subtitle: const Text(
                    'Draw private places & share arrivals',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.go('/maps'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'Emergency protection'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const AdvancedSettingIcon(
                    icon: Icons.sensors_rounded,
                    tone: SpTone.attention,
                  ),
                  title: const Text('Fall & crash check'),
                  subtitle: Text(
                    prefs.impactDetectionEnabled
                        ? 'Opens a 15s vibrating check before alerting your circle.'
                        : 'Off — zero sensor battery usage.',
                  ),
                  value: prefs.impactDetectionEnabled,
                  onChanged: (value) async {
                    SpHaptics.selection();
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setImpactDetectionEnabled(value);
                    await ref
                        .read(deviceHardwareServiceProvider)
                        .setImpactDetectionEnabled(value);
                  },
                ),
                const Divider(height: 1),
                const OfflineSmsSection(),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'Preferences'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(1.0);
                    final compact =
                        constraints.maxWidth < 310 || textScale > 1.25;
                    return SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        showSelectedIcon: !compact,
                        segments: [
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: const Text('Light'),
                            icon: compact
                                ? null
                                : const Icon(
                                    Icons.light_mode_outlined,
                                    size: 16,
                                  ),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: const Text('Dark'),
                            icon: compact
                                ? null
                                : const Icon(
                                    Icons.dark_mode_outlined,
                                    size: 16,
                                  ),
                          ),
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: const Text('System'),
                            icon: compact
                                ? null
                                : const Icon(
                                    Icons.brightness_auto_outlined,
                                    size: 16,
                                  ),
                          ),
                        ],
                        selected: {prefs.themeMode},
                        onSelectionChanged: (selection) {
                          SpHaptics.selection();
                          ref
                              .read(appPreferencesProvider.notifier)
                              .setThemeMode(selection.first);
                        },
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const AdvancedSettingIcon(
                    icon: Icons.motion_photos_off_outlined,
                  ),
                  title: const Text('Reduced motion'),
                  subtitle: const Text(
                    'Minimize non-essential transitions and animations.',
                  ),
                  value: prefs.reducedMotion,
                  onChanged: (value) {
                    SpHaptics.selection();
                    ref
                        .read(appPreferencesProvider.notifier)
                        .setReducedMotion(value);
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'More'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const AdvancedSettingIcon(
                icon: Icons.tune_rounded,
              ),
              title: const Text('Advanced & Diagnostics'),
              subtitle: const Text(
                'Permissions, AI Sensor Lab, covert SOS & screen privacy',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openAdvanced(context),
            ),
          ),

          const SizedBox(height: 22),
          OutlinedButton.icon(
            onPressed: () => _confirmSignOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
