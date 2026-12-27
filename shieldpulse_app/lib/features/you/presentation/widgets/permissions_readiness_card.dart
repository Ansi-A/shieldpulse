import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/notifications/local_notification_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../maps/data/device_gps_service.dart';
import '../../../maps/domain/encrypted_location_models.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';

/// Displays every Quietpane hardware/OS permission separately with:
/// - Live Active / Turn On status pill
/// - Small `!` info button explaining why it is needed & what stops working if off
/// - Direct 1-tap action to grant or jump straight to Android Settings
class PermissionsReadinessCard extends ConsumerStatefulWidget {
  const PermissionsReadinessCard({
    super.key,
    this.compact = false,
  });

  final bool compact;

  @override
  ConsumerState<PermissionsReadinessCard> createState() =>
      _PermissionsReadinessCardState();
}

class _PermissionsReadinessCardState
    extends ConsumerState<PermissionsReadinessCard> with WidgetsBindingObserver {
  NativeHardwarePermissions _nativePerms = const NativeHardwarePermissions();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final hw = ref.read(deviceHardwareServiceProvider);
    final native = await hw.checkRuntimePermissions();
    try {
      await ref
          .read(localNotificationServiceProvider)
          .refreshPermissionStatus();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _nativePerms = native;
      });
    }
  }

  void _showReasonDialog(
    BuildContext context, {
    required String title,
    required String whyNeeded,
    required String ifOff,
    String? extraTip,
    required bool isActive,
    required VoidCallback onAction,
    required String actionLabel,
  }) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            Icon(
              isActive
                  ? Icons.verified_user_outlined
                  : Icons.error_outline_rounded,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(title)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SpStatusPill(
              label: isActive ? 'Currently Active' : 'Needs Turning On',
              icon: isActive ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              tone: isActive ? SpTone.safe : SpTone.attention,
            ),
            const SizedBox(height: 12),
            Text(
              'Why ShieldPulse needs this',
              style: Theme.of(dialogCtx).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Text(whyNeeded),
            const SizedBox(height: 12),
            Text(
              'If turned off',
              style: Theme.of(dialogCtx).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Text(ifOff),
            if (extraTip != null) ...[
              const SizedBox(height: 12),
              Text(
                'Android tip',
                style: Theme.of(dialogCtx).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(extraTip),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Close'),
          ),
          if (!isActive)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                onAction();
              },
              child: Text(actionLabel),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mapState = ref.watch(encryptedMapControllerProvider);
    final locationAllowed =
        mapState.availability == LocationAvailability.ready;
    final notificationsGranted =
        ref.watch(notificationPermissionProvider) ==
            NotificationPermissionStatus.granted;
    final impactDetectionEnabled = ref.watch(
      appPreferencesProvider.select((p) => p.impactDetectionEnabled),
    );
    final hw = ref.read(deviceHardwareServiceProvider);

    final items = <_PermRowData>[
      _PermRowData(
        icon: Icons.accessibility_new_rounded,
        title: 'Screen-Off Hardware SOS',
        subtitle: 'Accessibility trigger (Vol Down ×3 → Vol Up ×1)',
        isActive: _nativePerms.accessibility,
        isOptional: false,
        whyNeeded:
            'Allows ShieldPulse to detect your covert volume button combo even when the app is closed or the screen is completely black. ShieldPulse never reads your screen content.',
        ifOff:
            'Covert Hardware SOS will only work while ShieldPulse is open on screen.',
        extraTip:
            'Go to Installed apps → ShieldPulse Hardware SOS → Turn ON. On Samsung Android 13+, if greyed out, open App Info → ⋮ (top right) → Allow restricted settings first.',
        actionLabel: 'Open Accessibility',
        onAction: () => hw.openAccessibilitySettings(),
        onManageWhenActive: () => hw.openAccessibilitySettings(),
      ),
      _PermRowData(
        icon: Icons.my_location_rounded,
        title: 'Location (GPS)',
        subtitle: 'Encrypted live map, Safe Zones & journeys',
        isActive: locationAllowed,
        isOptional: false,
        whyNeeded:
            'Reads your real hardware GPS on-device, encrypts it with AES-256-GCM, and shares it only with your approved circle members.',
        ifOff:
            'Live location sharing, Safe Zone boundary alerts, and journey ETA tracking cannot run.',
        actionLabel: 'Allow Location',
        onAction: () async {
          final result =
              await ref.read(deviceGpsServiceProvider).requestPermission();
          await ref
              .read(encryptedMapControllerProvider.notifier)
              .initialize();
          await _refresh();
          if (result == LocationAvailability.serviceDisabled) {
            await hw.openLocationSettings();
          } else if (result == LocationAvailability.permissionDeniedForever) {
            await hw.openAppInfoSettings();
          }
        },
        onManageWhenActive: () => hw.openAppInfoSettings(),
      ),
      _PermRowData(
        icon: Icons.notifications_outlined,
        title: 'Notifications',
        subtitle: 'Live SOS, Dead-Man\'s Switch & zone alerts',
        isActive: notificationsGranted,
        isOptional: false,
        whyNeeded:
            'Delivers immediate high-priority alerts when a trusted circle member triggers SOS, misses a check-in, or enters/exits a Safe Zone.',
        ifOff:
            'You will miss live emergency pop-ups unless you manually open ShieldPulse.',
        actionLabel: 'Enable Alerts',
        onAction: () async {
          await ref
              .read(localNotificationServiceProvider)
              .requestPermission();
          await _refresh();
          final updatedStatus = ref.read(notificationPermissionProvider);
          if (updatedStatus != NotificationPermissionStatus.granted) {
            await hw.openNotificationSettings();
          }
        },
        onManageWhenActive: () => hw.openNotificationSettings(),
      ),
      _PermRowData(
        icon: Icons.mic_none_rounded,
        title: 'Microphone (Black-Box Audio)',
        subtitle: '15s E2EE ambient audio clip on SOS only',
        isActive: _nativePerms.microphone,
        isOptional: false,
        whyNeeded:
            'Records a 15-second ambient audio clip ONLY when an Emergency SOS fires (including black-screen covert SOS), encrypts it with AES-256-GCM before upload, and deletes the temporary file immediately.',
        ifOff:
            'SOS alerts will still send normally, but without 15-second encrypted audio context.',
        actionLabel: 'Allow Microphone',
        onAction: () async {
          final granted = await hw.requestMicrophonePermission();
          await _refresh();
          if (!granted) {
            await hw.openAppInfoSettings();
          }
        },
        onManageWhenActive: () => hw.openAppInfoSettings(),
      ),
      _PermRowData(
        icon: Icons.sms_outlined,
        title: 'SIM SMS (Offline Fallback)',
        subtitle: 'Optional cellular SOS when internet is dead',
        isActive: _nativePerms.sms,
        isOptional: true,
        whyNeeded:
            'Sends an emergency SMS directly through your own phone SIM card (zero external APIs) with your last GPS coordinates if Wi-Fi and mobile data are completely cut during SOS.',
        ifOff:
            'Offline SOS events remain safely queued locally until Wi-Fi/data returns, but no cellular SMS backup will be sent.',
        actionLabel: 'Allow SMS',
        onAction: () async {
          final granted = await hw.requestSmsPermission();
          await _refresh();
          if (!granted && context.mounted) {
            await _showRestrictedSettingsHelper(
              context,
              featureName: 'SIM SMS & Accessibility',
            );
          }
        },
        onManageWhenActive: () => hw.openAppInfoSettings(),
      ),
      _PermRowData(
        icon: Icons.qr_code_scanner_rounded,
        title: 'Camera (QR Circle Scanner)',
        subtitle: 'Scan Trusted Circle QR invites in one tap',
        isActive: _nativePerms.camera,
        isOptional: true,
        whyNeeded:
            'Used only when you open the QR scanner to join a Trusted Safety Circle without typing the invite code manually.',
        ifOff:
            'You can still join circles by typing the SP-XXXX-XXXX code manually, but live QR scanning will be unavailable.',
        actionLabel: 'Allow Camera',
        onAction: () async {
          final granted = await hw.requestCameraPermission();
          await _refresh();
          if (!granted) {
            await hw.openAppInfoSettings();
          }
        },
        onManageWhenActive: () => hw.openAppInfoSettings(),
      ),
      _PermRowData(
        icon: Icons.sensors_rounded,
        title: 'Fall & Crash Detection (AI)',
        subtitle: 'Optional 50 Hz IMU sensors • 15s check before SOS',
        isActive: impactDetectionEnabled,
        isOptional: true,
        isDirectToggle: true,
        whyNeeded:
            'Uses your phone\'s built-in accelerometer and gyroscope (50 Hz, 100% offline LightGBM model) to detect hard falls or crashes and open a 15-second vibrating "Are you okay?" check before sending SOS.',
        ifOff:
            'Zero motion-sensor battery usage. Manual SOS, Covert Hardware SOS, and Live Map continue working normally.',
        extraTip:
            'No extra Android OS permission is needed — tap Enable or Active here anytime to turn it on or off.',
        actionLabel: 'Enable Impact AI',
        onAction: () async {
          SpHaptics.selection();
          await ref
              .read(appPreferencesProvider.notifier)
              .setImpactDetectionEnabled(true);
          await hw.setImpactDetectionEnabled(true);
        },
        onManageWhenActive: () async {
          SpHaptics.selection();
          await ref
              .read(appPreferencesProvider.notifier)
              .setImpactDetectionEnabled(false);
          await hw.setImpactDetectionEnabled(false);
        },
      ),
    ];

    final activeCount = items.where((e) => e.isActive).length;

    return SpSurfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Permissions status ($activeCount/${items.length} active)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Text(
                  'Tap ! for info',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _buildRow(context, items[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, _PermRowData item) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      dense: widget.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: Icon(item.icon, size: 22),
      title: Row(
        children: [
          Expanded(
            child: Text(
              item.title,
              style: Theme.of(context).textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showReasonDialog(
              context,
              title: item.title,
              whyNeeded: item.whyNeeded,
              ifOff: item.ifOff,
              extraTip: item.extraTip,
              isActive: item.isActive,
              onAction: item.onAction,
              actionLabel: item.actionLabel,
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: item.isActive ? cs.onSurfaceVariant : cs.error,
              ),
            ),
          ),
        ],
      ),
      subtitle: Text(
        item.subtitle,
        style: Theme.of(context).textTheme.bodySmall,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: item.isActive
          ? InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: item.onManageWhenActive,
              child: Tooltip(
                message: item.isDirectToggle
                    ? 'Tap to turn off'
                    : 'Tap to open Android setting',
                child: const SpStatusPill(
                  label: 'Active',
                  icon: Icons.check_rounded,
                  tone: SpTone.safe,
                ),
              ),
            )
          : FilledButton(
              onPressed: item.onAction,
              style: FilledButton.styleFrom(
                backgroundColor: cs.onSurface,
                foregroundColor: cs.surface,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: const Size(0, 32),
                elevation: 0,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                item.isOptional ? 'Enable' : 'Turn On',
                style: TextStyle(
                  color: cs.surface,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
    );
  }

  Future<void> _showRestrictedSettingsHelper(
    BuildContext context, {
    required String featureName,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.admin_panel_settings_outlined, size: 22),
            SizedBox(width: 8),
            Expanded(child: Text('Unlock Restricted Settings')),
          ],
        ),
        content: Text(
          'Android 13–15 locks $featureName for sideloaded APKs.\n\n'
          'To unlock in 5 seconds:\n'
          '1. Tap "Open App Info" below\n'
          '2. Tap ⋮ (top-right corner)\n'
          '3. Tap "Allow restricted settings" and confirm\n'
          '4. Return here and enable SMS & Accessibility',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              await ref
                  .read(deviceHardwareServiceProvider)
                  .openAppInfoSettings();
            },
            child: const Text('Open App Info'),
          ),
        ],
      ),
    );
  }
}

class _PermRowData {
  const _PermRowData({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isActive,
    required this.isOptional,
    required this.whyNeeded,
    required this.ifOff,
    this.extraTip,
    required this.actionLabel,
    required this.onAction,
    this.onManageWhenActive,
    this.isDirectToggle = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isActive;
  final bool isOptional;
  final String whyNeeded;
  final String ifOff;
  final String? extraTip;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback? onManageWhenActive;
  final bool isDirectToggle;
}

/// Shows a one-time startup readiness sheet after sign-in when Android
/// Accessibility (Screen-Off Hardware SOS) is not yet enabled, taking the user
/// directly to Android Accessibility Settings in 1 tap.
Future<void> showAccessibilitySetupSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.85;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.viewPaddingOf(sheetCtx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SpSheetHeader(
                title: 'Finish Safety Permissions',
                subtitle:
                    'Enable Screen-Off Hardware SOS and core permissions so ShieldPulse protects you even when the screen is off. Tap ! next to any item to see why.',
              ),
              const SizedBox(height: 14),
              const PermissionsReadinessCard(compact: true),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  ref
                      .read(deviceHardwareServiceProvider)
                      .openAccessibilitySettings();
                },
                icon: const Icon(Icons.accessibility_new_rounded),
                label: const Text('Open Accessibility Settings Now'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.of(sheetCtx).pop(),
                child: const Text('Continue to App'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
