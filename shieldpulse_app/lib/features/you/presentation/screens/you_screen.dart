import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/crypto/circle_key_exchange.dart';
import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/server_url_dialog.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/domain/circle_models.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/domain/ml/on_device_ml_bundle.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/data/safety_repository.dart';
import '../../../safety/presentation/safety_controller.dart';
import '../../../safety/presentation/stealth_mode_controller.dart';
import '../widgets/permissions_readiness_card.dart';
import 'ai_sensor_lab_screen.dart';

/// Primary You tab — Privacy Dashboard, Sharing Controls, Security & Settings (Spec §20–21).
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
              : 'Live location sharing will stop on this device. Your local encryption keys stay protected in device storage.',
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final user = authState.user;
    final mapState = ref.watch(encryptedMapControllerProvider);
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final syncStatus = ref.watch(realtimeSyncControllerProvider);
    final prefs = ref.watch(appPreferencesProvider);
    final mlBundleAsync = ref.watch(onDeviceMlBundleProvider);
    final stealthState = ref.watch(stealthModeProvider);
    final serverUrl = ref.watch(apiBaseUrlProvider);

    final activeCircles = (circlesAsync.valueOrNull ?? const [])
        .where((c) => c.isActive)
        .toList(growable: false);
    final syncedCount =
        activeCircles.where((c) => c.keyStatus == CircleKeyStatus.synced).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // Profile & Emergency Info Header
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
                            ? 'Emergency note configured'
                            : 'Tap to add phone & emergency ICE note',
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
          const SpSectionHeader(title: 'My sharing'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: _CircularSettingIcon(
                    icon: mapState.isSharingLive
                        ? Icons.location_on_outlined
                        : Icons.location_off_outlined,
                    tone: mapState.isSharingLive ? SpTone.safe : SpTone.offline,
                  ),
                  title: const Text('Live location sharing'),
                  subtitle: Text(
                    mapState.isSharingLive
                        ? 'Active — tap to stop live GPS sharing.'
                        : 'Off — tap to open Map and manage sharing.',
                  ),
                  trailing: SpStatusPill(
                    label: mapState.isSharingLive ? 'On' : 'Off',
                    icon: mapState.isSharingLive
                        ? Icons.location_on_outlined
                        : Icons.location_off_outlined,
                    tone: mapState.isSharingLive
                        ? SpTone.safe
                        : SpTone.offline,
                  ),
                  onTap: () async {
                    SpHaptics.selection();
                    if (mapState.isSharingLive) {
                      await ref
                          .read(encryptedMapControllerProvider.notifier)
                          .stopLiveSharing();
                      if (!context.mounted) return;
                      final err =
                          ref.read(encryptedMapControllerProvider).errorMessage;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text(
                            err ?? 'Live location sharing stopped.',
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
                  leading: const _CircularSettingIcon(
                    icon: Icons.groups_outlined,
                  ),
                  title: const Text('Active circles'),
                  subtitle: Text(
                    '${activeCircles.length} active • $syncedCount with synced encryption keys',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.go('/circles'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const _CircularSettingIcon(
                    icon: Icons.layers_outlined,
                  ),
                  title: const Text('Safe Zones & Trips'),
                  subtitle: const Text(
                    'Draw encrypted boundaries & monitor journeys',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.go('/maps'),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'Permissions & hardware'),
          const SizedBox(height: 8),
          const PermissionsReadinessCard(),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'AI & Sensor Intelligence'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const _CircularSettingIcon(
                    icon: Icons.auto_awesome_outlined,
                    tone: SpTone.safe,
                  ),
                  title: const Text('Smart GPS & Safe Zone filter'),
                  subtitle: Text(
                    prefs.smartLocationMlEnabled
                        ? (mlBundleAsync.valueOrNull?.isReady == true
                            ? 'Active on-device (4 verified LightGBM models). Filters GPS drift, false zones, crash shocks & degraded-battery drain offline. Emergency SOS is untouched.'
                            : 'Enabled — loads verified local models offline with deterministic fallback. Emergency SOS is untouched.')
                        : 'Off — using deterministic GPS and Safe Zone rules only.',
                  ),
                  value: prefs.smartLocationMlEnabled,
                  onChanged: (value) {
                    SpHaptics.selection();
                    ref
                        .read(appPreferencesProvider.notifier)
                        .setSmartLocationMlEnabled(value);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const _CircularSettingIcon(
                    icon: Icons.sensors_rounded,
                    tone: SpTone.attention,
                  ),
                  title: const Text('Fall & Crash Detection (On-Device AI)'),
                  subtitle: Text(
                    prefs.impactDetectionEnabled
                        ? 'Active (50 Hz local IMU). Opens a 15s vibrating "Are you okay?" check before sending SOS. 100% offline.'
                        : 'Off — zero sensor battery usage. Opt in to detect severe falls or crashes locally.',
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
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const _CircularSettingIcon(
                    icon: Icons.show_chart_rounded,
                  ),
                  title: const Text('AI Sensor Lab & Live Monitor'),
                  subtitle: const Text(
                    'Watch live 50 Hz G-force graph, physics metrics, and test crash accuracy safely.',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    SpHaptics.selection();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AiSensorLabScreen(),
                      ),
                    );
                  },
                ),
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
                  secondary: const _CircularSettingIcon(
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
          const SpSectionHeader(title: 'Emergency & Offline Protection'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const _CircularSettingIcon(
                      icon: Icons.phonelink_lock_rounded,
                      tone: SpTone.emergency,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Covert hardware SOS',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Press Vol Down ×3 → Vol Up ×1 within 2.1s (16s cooldown, max 5 SOS per incident). Enable screen-off access in Permissions & hardware above.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<StealthDisguiseStyle>(
                    segments: const [
                      ButtonSegment(
                        value: StealthDisguiseStyle.fakeOffScreen,
                        label: Text('Fake Off'),
                        icon: Icon(Icons.smartphone_outlined, size: 16),
                      ),
                      ButtonSegment(
                        value: StealthDisguiseStyle.calculator,
                        label: Text('Calculator'),
                        icon: Icon(Icons.calculate_outlined, size: 16),
                      ),
                    ],
                    selected: {stealthState.preferredStyle},
                    onSelectionChanged: (selection) {
                      SpHaptics.selection();
                      ref
                          .read(stealthModeProvider.notifier)
                          .setPreferredStyle(selection.first);
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () =>
                        ref.read(stealthModeProvider.notifier).openPreview(),
                    icon: const Icon(Icons.visibility_outlined, size: 17),
                    label: const Text('Preview cover'),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const _CircularSettingIcon(
                    icon: Icons.mic_none_rounded,
                  ),
                  title: const Text('15s encrypted SOS audio'),
                  subtitle: const Text(
                    'Record and encrypt a 15-second ambient clip after each SOS (optional).',
                  ),
                  value: prefs.sosAudioEnabled,
                  onChanged: (enabled) async {
                    SpHaptics.selection();
                    if (enabled) {
                      final hw = ref.read(deviceHardwareServiceProvider);
                      final perms = await hw.checkRuntimePermissions();
                      if (!perms.microphone) {
                        final granted = await hw.requestMicrophonePermission();
                        if (!granted) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              behavior: SnackBarBehavior.floating,
                              content: Text(
                                'Microphone permission is required for 15s encrypted SOS audio.',
                              ),
                            ),
                          );
                          return;
                        }
                      }
                    }
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setSosAudioEnabled(enabled);
                  },
                ),
                const Divider(height: 1),
                const _OfflineSmsSection(),
                const Divider(height: 1),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const _CircularSettingIcon(
                    icon: Icons.satellite_alt_rounded,
                  ),
                  title: const Text('Allow offline SMS location ping'),
                  subtitle: const Text(
                    'Let trusted circle members retrieve your GPS via SMS when you have no internet (Circle-key HMAC verified + visible alert).',
                  ),
                  value: prefs.offlineSmsPingEnabled,
                  onChanged: (enabled) async {
                    SpHaptics.selection();
                    if (enabled) {
                      final hw = ref.read(deviceHardwareServiceProvider);
                      final perms = await hw.checkRuntimePermissions();
                      if (!perms.sms) {
                        final granted = await hw.requestSmsPermission();
                        if (!granted) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              behavior: SnackBarBehavior.floating,
                              content: Text(
                                'SMS permission is required to listen and reply to offline location pings.',
                              ),
                            ),
                          );
                          return;
                        }
                      }
                    }
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setOfflineSmsPingEnabled(enabled);
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'My security'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                if (user != null)
                  FutureBuilder<DeviceIdentityKeyPair>(
                    future: ref
                        .read(circleKeyExchangeProvider)
                        .ensureIdentityKeyPair(user.id),
                    builder: (context, snap) {
                      final fp = snap.data?.fingerprint ?? 'Loading...';
                      return ListTile(
                        leading: const _CircularSettingIcon(
                          icon: Icons.fingerprint_rounded,
                        ),
                        title: const Text('Device identity (X25519)'),
                        subtitle: Text('Fingerprint: $fp'),
                      );
                    },
                  ),
                const Divider(height: 1),
                const ListTile(
                  leading: _CircularSettingIcon(
                    icon: Icons.enhanced_encryption_outlined,
                    tone: SpTone.safe,
                  ),
                  title: Text('Zero-knowledge encryption'),
                  subtitle: Text(
                    'AES-256-GCM circle keys stay in Android EncryptedSharedPreferences and rotate on member removal.',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: _CircularSettingIcon(
                    icon: Icons.sync_rounded,
                    tone: switch (syncStatus) {
                      RealtimeSyncStatus.connected => SpTone.safe,
                      RealtimeSyncStatus.connecting => SpTone.attention,
                      RealtimeSyncStatus.disconnected => SpTone.offline,
                    },
                  ),
                  title: const Text('Live connection'),
                  subtitle: Text(
                    switch (syncStatus) {
                      RealtimeSyncStatus.connected =>
                        'Connected to ShieldPulse server',
                      RealtimeSyncStatus.connecting =>
                        'Reconnecting to ShieldPulse server...',
                      RealtimeSyncStatus.disconnected =>
                        'Offline — events will queue locally',
                    },
                  ),
                  trailing: SpStatusPill(
                    label: switch (syncStatus) {
                      RealtimeSyncStatus.connected => 'Live',
                      RealtimeSyncStatus.connecting => 'Syncing',
                      RealtimeSyncStatus.disconnected => 'Offline',
                    },
                    icon: Icons.circle,
                    tone: switch (syncStatus) {
                      RealtimeSyncStatus.connected => SpTone.safe,
                      RealtimeSyncStatus.connecting => SpTone.attention,
                      RealtimeSyncStatus.disconnected => SpTone.offline,
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const _CircularSettingIcon(
                    icon: Icons.privacy_tip_outlined,
                  ),
                  title: const Text('Privacy & consent guide'),
                  subtitle: const Text('Review how sharing and encryption work'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/privacy-onboarding'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const _CircularSettingIcon(
                    icon: Icons.dns_outlined,
                  ),
                  title: const Text('Server address'),
                  subtitle: Text(serverUrl),
                  trailing: const Icon(Icons.edit_outlined, size: 20),
                  onTap: () => showServerUrlDialog(context, ref),
                ),
              ],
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

/// Circular tinted icon badge used across Settings cards for crisp visual
/// separation and scannability.
class _CircularSettingIcon extends StatelessWidget {
  const _CircularSettingIcon({
    required this.icon,
    this.tone = SpTone.neutral,
  });

  final IconData icon;
  final SpTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusColors = context.statusColors;
    final (bg, fg) = switch (tone) {
      SpTone.safe => (statusColors.safeContainer, statusColors.safe),
      SpTone.attention => (
          statusColors.attentionContainer,
          statusColors.attention,
        ),
      SpTone.emergency => (
          statusColors.emergencyContainer,
          statusColors.emergency,
        ),
      SpTone.offline => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
      SpTone.neutral => (scheme.surfaceContainerHigh, scheme.onSurface),
    };
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 19, color: fg),
    );
  }
}

/// Manages Offline GSM SMS Fallback:
/// - Toggle ON/OFF (off by default)
/// - Live Dual-SIM hardware detection showing real carrier names
/// - Multiple emergency SMS recipients (up to 5) with add/remove controls
class _OfflineSmsSection extends ConsumerStatefulWidget {
  const _OfflineSmsSection();

  @override
  ConsumerState<_OfflineSmsSection> createState() => _OfflineSmsSectionState();
}

class _OfflineSmsSectionState extends ConsumerState<_OfflineSmsSection> {
  List<DetectedSimInfo> _detectedSims = const [];
  bool _detecting = false;

  @override
  void initState() {
    super.initState();
    _detectSims();
  }

  Future<void> _detectSims({bool requestPermissionFirst = false}) async {
    if (mounted) setState(() => _detecting = true);
    final hw = ref.read(deviceHardwareServiceProvider);
    if (requestPermissionFirst) {
      await hw.requestSmsPermission();
    }
    final sims = await hw.getAvailableSims();
    if (mounted) {
      setState(() {
        _detectedSims = sims;
        _detecting = false;
      });
    }
  }

  String _segmentLabelForSlot(int slot) {
    if (slot < 0) return 'Auto';
    final match =
        _detectedSims.where((s) => s.slotIndex == slot).firstOrNull;
    if (match != null) return match.shortLabel;
    return 'SIM ${slot + 1}';
  }

  Future<void> _openAddNumberDialog() async {
    final added = await showDialog<String>(
      context: context,
      builder: (_) => const _OfflineSmsNumberDialog(initialNumber: ''),
    );
    if (added != null && added.trim().isNotEmpty) {
      await ref
          .read(appPreferencesProvider.notifier)
          .addOfflineSmsNumber(added.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final numbers = prefs.offlineSmsNumbers;
    final canAddMore = numbers.length < AppPreferencesState.maxOfflineSmsNumbers;
    final simSummary = _detectedSims.isEmpty
        ? 'Tap Detect SIMs to show carrier names (defaults to SIM 2).'
        : 'Detected: ${_detectedSims.map((s) => s.shortLabel).join(' • ')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Offline GSM SMS fallback'),
          subtitle: Text(
            prefs.offlineSmsFallbackEnabled
                ? (numbers.isNotEmpty
                    ? 'Active via ${_segmentLabelForSlot(prefs.offlineSmsSimSlot)} to ${numbers.length} contact${numbers.length == 1 ? '' : 's'} for manual, app-closed & black-screen SOS when internet is dead.'
                    : 'Enabled — add at least one emergency SMS number below.')
                : 'Off by default. Uses your phone SIM (zero external APIs) only if Wi-Fi/data is cut during SOS.',
          ),
          value: prefs.offlineSmsFallbackEnabled,
          onChanged: (value) async {
            SpHaptics.selection();
            if (value) {
              await _detectSims(requestPermissionFirst: true);
            }
            await ref
                .read(appPreferencesProvider.notifier)
                .setOfflineSmsFallbackEnabled(value);
          },
        ),
        if (prefs.offlineSmsFallbackEnabled) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Emergency SMS recipients (${numbers.length}/${AppPreferencesState.maxOfflineSmsNumbers})',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (canAddMore)
                TextButton.icon(
                  onPressed: _openAddNumberDialog,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('Add number'),
                ),
            ],
          ),
          if (numbers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'No emergency numbers added yet.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            for (final number in numbers)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sms_outlined, size: 20),
                title: Text(number),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'Remove $number',
                  onPressed: () {
                    SpHaptics.selection();
                    ref
                        .read(appPreferencesProvider.notifier)
                        .removeOfflineSmsNumber(number);
                  },
                ),
              ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Preferred SIM for offline SMS',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              TextButton.icon(
                onPressed: _detecting
                    ? null
                    : () => _detectSims(requestPermissionFirst: true),
                icon: const Icon(Icons.sim_card_outlined, size: 16),
                label: Text(_detecting ? 'Detecting...' : 'Detect SIMs'),
              ),
            ],
          ),
          Text(
            simSummary,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 330 ||
                  MediaQuery.textScalerOf(context).scale(1.0) > 1.25;
              return SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: !compact,
                  segments: [
                    ButtonSegment(
                      value: 0,
                      label: Text(
                        _segmentLabelForSlot(0),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text(
                        _segmentLabelForSlot(1),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const ButtonSegment(
                      value: -1,
                      label: Text('Auto'),
                    ),
                  ],
                  selected: {prefs.offlineSmsSimSlot},
                  onSelectionChanged: (selection) async {
                    SpHaptics.selection();
                    final slot = selection.first;
                    if (slot >= 0) {
                      await _detectSims(requestPermissionFirst: true);
                    }
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setOfflineSmsSimSlot(slot);
                  },
                ),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// Stateful dialog that owns its [TextEditingController] lifecycle cleanly so
/// the controller is never disposed during the dialog's closing animation.
class _OfflineSmsNumberDialog extends StatefulWidget {
  const _OfflineSmsNumberDialog({required this.initialNumber});

  final String initialNumber;

  @override
  State<_OfflineSmsNumberDialog> createState() =>
      _OfflineSmsNumberDialogState();
}

class _OfflineSmsNumberDialogState extends State<_OfflineSmsNumberDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNumber);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Emergency SMS number'),
      content: TextField(
        controller: _controller,
        keyboardType: TextInputType.phone,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Trusted phone number',
          hintText: '+92 300 1234567',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
