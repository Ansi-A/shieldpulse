import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/preferences/app_preferences.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/widgets/sp_components.dart';
import '../encrypted_map_controller.dart';

/// Opens a sleek dialog to send a cryptographically authenticated offline GSM
/// SMS location ping (`SP-LOC-REQ`) to a trusted Circle member — works with
/// ZERO internet on both phones.
Future<void> showOfflineLocationPingDialog(
  BuildContext context,
  WidgetRef ref, {
  String? circleId,
  String? memberUserId,
  String? memberName,
  String? initialPhoneNumber,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _OfflineLocationPingDialog(
      circleId: circleId,
      memberUserId: memberUserId,
      memberName: memberName,
      initialPhoneNumber: initialPhoneNumber,
    ),
  );
}

/// Opens a clean dialog to manually send **your own** current GPS location over
/// cellular SIM with zero internet. Strictly requests SMS permission on demand
/// if not yet granted.
Future<void> showSendMyLocationCellularDialog(
  BuildContext context,
  WidgetRef ref, {
  String? initialPhoneNumber,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _SendMyLocationCellularDialog(
      initialPhoneNumber: initialPhoneNumber,
    ),
  );
}

class _OfflineLocationPingDialog extends ConsumerStatefulWidget {
  const _OfflineLocationPingDialog({
    this.circleId,
    this.memberUserId,
    this.memberName,
    this.initialPhoneNumber,
  });

  final String? circleId;
  final String? memberUserId;
  final String? memberName;
  final String? initialPhoneNumber;

  @override
  ConsumerState<_OfflineLocationPingDialog> createState() =>
      _OfflineLocationPingDialogState();
}

class _OfflineLocationPingDialogState
    extends ConsumerState<_OfflineLocationPingDialog> {
  late final TextEditingController _phoneCtrl;
  bool _sending = false;
  bool _smsBlocked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final hasExplicit = widget.initialPhoneNumber?.trim().isNotEmpty == true;
    final fallbackNumber = widget.memberUserId == null
        ? ref.read(appPreferencesProvider).offlineSmsNumber
        : '';
    _phoneCtrl = TextEditingController(
      text: hasExplicit ? widget.initialPhoneNumber!.trim() : fallbackNumber,
    );
    if (!hasExplicit && widget.memberUserId != null) {
      Future.microtask(() async {
        final saved = await ref
            .read(secureStorageProvider)
            .readMemberSmsPhone(widget.memberUserId!);
        if (mounted && saved != null && _phoneCtrl.text.trim().isEmpty) {
          setState(() => _phoneCtrl.text = saved);
        }
      });
    }
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendPing() async {
    final phone = _phoneCtrl.text.trim();
    if (phone.length < 7) {
      setState(() => _error = 'Enter a valid phone number.');
      return;
    }

    setState(() {
      _sending = true;
      _smsBlocked = false;
      _error = null;
    });

    final hw = ref.read(deviceHardwareServiceProvider);
    final perms = await hw.checkRuntimePermissions();
    if (!perms.sms) {
      final granted = await hw.requestSmsPermission();
      if (!granted) {
        if (!mounted) return;
        setState(() {
          _sending = false;
          _smsBlocked = true;
          _error =
              'SMS permission was blocked. On Android 13–15 sideloaded APKs, open App Info → ⋮ (top-right) → Allow restricted settings.';
        });
        return;
      }
    }

    if (widget.memberUserId != null) {
      await ref
          .read(secureStorageProvider)
          .writeMemberSmsPhone(widget.memberUserId!, phone);
    }

    final simSlot = ref.read(appPreferencesProvider).offlineSmsSimSlot;
    final res = await hw.sendOfflineLocationPing(
      phoneNumber: phone,
      circleId: widget.circleId,
      simSlot: simSlot,
    );

    if (!mounted) return;
    if (res.ok) {
      SpHaptics.confirm();
      Navigator.of(context).pop();
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          dismissDirection: DismissDirection.horizontal,
          duration: const Duration(seconds: 5),
          content: Text(
            'Cellular locate sent to ${widget.memberName ?? phone}. Their location will appear on your map once their phone replies.',
          ),
        ),
      );
    } else {
      setState(() {
        _sending = false;
        _error = res.error ?? 'Could not send cellular locate request.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final simSlot = ref.watch(
      appPreferencesProvider.select((p) => p.offlineSmsSimSlot),
    );
    final simLabel = simSlot == 0
        ? 'SIM 1'
        : simSlot == 1
            ? 'SIM 2'
            : 'Auto SIM';

    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          const Icon(Icons.cell_tower_rounded, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.memberName != null
                  ? 'Locate ${widget.memberName} via Cellular'
                  : 'Locate via Cellular',
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Works with zero internet on both phones. Sends a secure cellular request via $simLabel — their phone locks onto GPS and replies straight to your map.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            autofocus: _phoneCtrl.text.isEmpty,
            decoration: const InputDecoration(
              labelText: 'Member phone number',
              hintText: '+923001234567',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            if (_smsBlocked) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    ref.read(deviceHardwareServiceProvider).openAppInfoSettings(),
                icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                label: const Text('Open App Info'),
              ),
            ],
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _sending ? null : _sendPing,
          icon: _sending
              ? const ShieldPulseLoader(size: 16, showBackground: false)
              : const Icon(Icons.cell_tower_rounded, size: 18),
          label: Text(_sending ? 'Sending...' : 'Locate via Cellular'),
        ),
      ],
    );
  }
}

class _SendMyLocationCellularDialog extends ConsumerStatefulWidget {
  const _SendMyLocationCellularDialog({this.initialPhoneNumber});

  final String? initialPhoneNumber;

  @override
  ConsumerState<_SendMyLocationCellularDialog> createState() =>
      _SendMyLocationCellularDialogState();
}

class _SendMyLocationCellularDialogState
    extends ConsumerState<_SendMyLocationCellularDialog> {
  late final TextEditingController _phoneCtrl;
  bool _sending = false;
  bool _smsBlocked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPhoneNumber?.trim().isNotEmpty == true
        ? widget.initialPhoneNumber!.trim()
        : ref.read(appPreferencesProvider).offlineSmsNumber;
    _phoneCtrl = TextEditingController(text: initial);
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendMyLocation() async {
    final phone = _phoneCtrl.text.trim();
    if (phone.length < 7) {
      setState(() => _error = 'Enter a valid recipient phone number.');
      return;
    }

    setState(() {
      _sending = true;
      _smsBlocked = false;
      _error = null;
    });

    final hw = ref.read(deviceHardwareServiceProvider);
    final perms = await hw.checkRuntimePermissions();
    if (!perms.sms) {
      final granted = await hw.requestSmsPermission();
      if (!granted) {
        if (!mounted) return;
        setState(() {
          _sending = false;
          _smsBlocked = true;
          _error =
              'SMS permission is required to send your location over cellular. Allow SMS permission or open App Info.';
        });
        return;
      }
    }

    var fix = ref.read(encryptedMapControllerProvider).myRealFix;
    if (fix == null) {
      await ref
          .read(encryptedMapControllerProvider.notifier)
          .locateCurrentPosition();
      fix = ref.read(encryptedMapControllerProvider).myRealFix;
    }

    if (fix == null) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error =
            'Could not lock onto GPS satellites yet. Step near a window or turn on Location and try again.';
      });
      return;
    }

    final battery = await hw.getBatteryInfo();
    final batPart = battery.percent != null ? ' • Battery ${battery.percent}%' : '';
    final message =
        'ShieldPulse Location: https://maps.google.com/?q=${fix.latitude.toStringAsFixed(6)},${fix.longitude.toStringAsFixed(6)} (±${fix.accuracyMeters.round()}m$batPart)';

    final simSlot = ref.read(appPreferencesProvider).offlineSmsSimSlot;
    final ok = await hw.sendOfflineSms(
      phoneNumber: phone,
      message: message,
      simSlot: simSlot,
    );

    if (!mounted) return;
    if (ok) {
      SpHaptics.confirm();
      Navigator.of(context).pop();
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          dismissDirection: DismissDirection.horizontal,
          duration: const Duration(seconds: 5),
          content: Text('Your GPS location was sent via cellular to $phone.'),
        ),
      );
    } else {
      setState(() {
        _sending = false;
        _error = 'Could not send cellular location message. Check SIM signal.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final simSlot = ref.watch(
      appPreferencesProvider.select((p) => p.offlineSmsSimSlot),
    );
    final simLabel = simSlot == 0
        ? 'SIM 1'
        : simSlot == 1
            ? 'SIM 2'
            : 'Auto SIM';

    return AlertDialog(
      scrollable: true,
      title: const Row(
        children: [
          Icon(Icons.cell_tower_rounded, size: 22),
          SizedBox(width: 8),
          Expanded(child: Text('Send My Location via Cellular')),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Sends your live GPS coordinates via $simLabel with zero internet required. Only uses SMS when you tap Send.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phoneCtrl,
            keyboardType: TextInputType.phone,
            autofocus: _phoneCtrl.text.isEmpty,
            decoration: const InputDecoration(
              labelText: 'Trusted recipient number',
              hintText: '+923001234567',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            if (_smsBlocked) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    ref.read(deviceHardwareServiceProvider).openAppInfoSettings(),
                icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                label: const Text('Open App Info'),
              ),
            ],
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _sending ? null : _sendMyLocation,
          icon: _sending
              ? const ShieldPulseLoader(size: 16, showBackground: false)
              : const Icon(Icons.send_rounded, size: 18),
          label: Text(_sending ? 'Sending...' : 'Send via Cellular'),
        ),
      ],
    );
  }
}
