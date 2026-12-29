import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/server_url_dialog.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/domain/ml/on_device_ml_bundle.dart';
import '../../../safety/presentation/stealth_mode_controller.dart';
import '../widgets/permissions_readiness_card.dart';
import 'ai_sensor_lab_screen.dart';

/// Power-user & diagnostic controls tucked cleanly out of main Settings so
/// everyday users experience a calm, effortless interface.
class AdvancedSettingsScreen extends ConsumerStatefulWidget {
  const AdvancedSettingsScreen({super.key});

  @override
  ConsumerState<AdvancedSettingsScreen> createState() =>
      _AdvancedSettingsScreenState();
}

class _AdvancedSettingsScreenState
    extends ConsumerState<AdvancedSettingsScreen> {
  int _versionTapCount = 0;

  void _handleVersionTap() {
    _versionTapCount++;
    if (_versionTapCount >= 7) {
      _versionTapCount = 0;
      SpHaptics.selection();
      showServerUrlDialog(context, ref);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final syncStatus = ref.watch(realtimeSyncControllerProvider);
    final prefs = ref.watch(appPreferencesProvider);
    final mlReady = ref.watch(
      onDeviceMlBundleProvider.select((a) => a.valueOrNull?.isReady == true),
    );
    final stealthPreferredStyle = ref.watch(
      stealthModeProvider.select((s) => s.preferredStyle),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Advanced & Diagnostics'),
      ),
      body: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(480),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const SpSectionHeader(title: 'Permissions & hardware'),
          const SizedBox(height: 8),
          const PermissionsReadinessCard(),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'AI & Sensor Diagnostics'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const AdvancedSettingIcon(
                    icon: Icons.auto_awesome_outlined,
                    tone: SpTone.safe,
                  ),
                  title: const Text('Smart GPS & Safe Zone filter'),
                  subtitle: Text(
                    prefs.smartLocationMlEnabled
                        ? (mlReady
                            ? 'Active on-device (4 verified LightGBM models). Filters GPS drift, false zones, crash shocks & degraded-battery drain offline.'
                            : 'Enabled — loads verified local models offline with deterministic fallback.')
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
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const AdvancedSettingIcon(
                    icon: Icons.show_chart_rounded,
                  ),
                  title: const Text('AI Sensor Lab & Live Monitor'),
                  subtitle: const Text(
                    'Inspect live 50 Hz G-force graph, physics metrics, and test crash accuracy safely.',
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
          const SpSectionHeader(title: 'Covert SOS & Audio'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AdvancedSettingIcon(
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
                            'Press Vol Down ×3 → Vol Up ×1 within 2.1s (16s cooldown, max 5 SOS per incident).',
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
                    selected: {stealthPreferredStyle},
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
                  secondary: const AdvancedSettingIcon(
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
                              duration: Duration(seconds: 3),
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
              ],
            ),
          ),

          const SizedBox(height: 22),
          const SpSectionHeader(title: 'Security & Connection'),
          const SizedBox(height: 8),
          SpSurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const AdvancedSettingIcon(
                    icon: Icons.screenshot_monitor_outlined,
                  ),
                  title: const Text('Screen privacy (block screenshots)'),
                  subtitle: const Text(
                    'Hide map & emergency screens from screenshots and Android Recent Apps.',
                  ),
                  value: prefs.screenPrivacyEnabled,
                  onChanged: (enabled) async {
                    SpHaptics.selection();
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setScreenPrivacyEnabled(enabled);
                  },
                ),
                const Divider(height: 1),
                if (user != null)
                  Consumer(
                    builder: (context, ref, _) {
                      final fpAsync =
                          ref.watch(deviceIdentityFingerprintProvider);
                      final fp = fpAsync.valueOrNull ?? 'Loading...';
                      return ListTile(
                        leading: const AdvancedSettingIcon(
                          icon: Icons.fingerprint_rounded,
                        ),
                        title: const Text('Device identity (X25519)'),
                        subtitle: Text('Fingerprint: $fp'),
                      );
                    },
                  ),
                const Divider(height: 1),
                const ListTile(
                  leading: AdvancedSettingIcon(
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
                  leading: AdvancedSettingIcon(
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
                  leading: const AdvancedSettingIcon(
                    icon: Icons.privacy_tip_outlined,
                  ),
                  title: const Text('Privacy & consent guide'),
                  subtitle: const Text('Review how sharing and encryption work'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/privacy-onboarding'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const AdvancedSettingIcon(
                    icon: Icons.verified_user_outlined,
                  ),
                  title: const Text('ShieldPulse'),
                  subtitle: const Text('Version 1.0.0 • End-to-end encrypted'),
                  onTap: _handleVersionTap,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Circular tinted icon badge shared across Settings & Advanced Settings.
class AdvancedSettingIcon extends StatelessWidget {
  const AdvancedSettingIcon({
    super.key,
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

/// Manages Offline GSM SMS Fallback recipients & Dual-SIM hardware selection.
class OfflineSmsSection extends ConsumerStatefulWidget {
  const OfflineSmsSection({super.key});

  @override
  ConsumerState<OfflineSmsSection> createState() => _OfflineSmsSectionState();
}

class _OfflineSmsSectionState extends ConsumerState<OfflineSmsSection> {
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
          secondary: const AdvancedSettingIcon(
            icon: Icons.cell_tower_rounded,
            tone: SpTone.safe,
          ),
          title: const Text('No-Internet Cellular Backup'),
          subtitle: Text(
            prefs.offlineSmsFallbackEnabled
                ? (numbers.isNotEmpty
                    ? 'Active via ${_segmentLabelForSlot(prefs.offlineSmsSimSlot)} (${numbers.length} contact${numbers.length == 1 ? '' : 's'}) — automatic offline SOS & on-demand Cellular Locate ready.'
                    : 'Active for Cellular Locate — add trusted numbers below for automatic offline SOS.')
                : 'Uses your SIM signal for automatic offline SOS & on-demand Cellular Locate when internet is down.',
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
