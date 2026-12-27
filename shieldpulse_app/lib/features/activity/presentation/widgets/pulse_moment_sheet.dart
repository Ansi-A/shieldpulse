import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/domain/circle_models.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/data/encrypted_zones_repository.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';

/// Human-centered Pulse Moment bottom sheet (Spec §18).
///
/// Clearly distinct from Emergency SOS. Encrypted end-to-end with the selected
/// circle's AES-256-GCM key and delivered live over WebSocket (or queued offline).
Future<void> showPulseMomentSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => const _PulseMomentSheet(),
  );
}

class _PulseMomentSheet extends ConsumerStatefulWidget {
  const _PulseMomentSheet();

  @override
  ConsumerState<_PulseMomentSheet> createState() => _PulseMomentSheetState();
}

class _PulseMomentSheetState extends ConsumerState<_PulseMomentSheet> {
  static const List<(String, IconData)> _presets = [
    ("I've arrived", Icons.home_outlined),
    ('Running late', Icons.schedule_outlined),
    ("I'm okay", Icons.favorite_border_rounded),
    ('Can someone check on me?', Icons.waving_hand_outlined),
  ];

  String? _selectedCircleId;
  String _selectedPreset = _presets.first.$1;
  final _customController = TextEditingController();
  bool _isSending = false;
  String? _error;

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  Future<void> _send(List<SafetyCircleSummary> readyCircles) async {
    final user = ref.read(authControllerProvider).user;
    if (user == null || readyCircles.isEmpty) return;

    final target = readyCircles.firstWhere(
      (c) => c.id == _selectedCircleId,
      orElse: () => readyCircles.first,
    );

    final custom = _customController.text.trim();
    final message = custom.isNotEmpty ? custom : _selectedPreset;

    setState(() {
      _isSending = true;
      _error = null;
    });

    try {
      final sentLive = await ref
          .read(encryptedZonesRepositoryProvider)
          .publishEncryptedAlert(
            senderUserId: user.id,
            circleId: target.id,
            keyVersion: target.keyVersion,
            eventType: 'pulse_moment',
            title: 'Pulse Moment from ${user.fullName}',
            body: message,
          );

      // Refresh decrypted circle alerts so the timeline reflects it immediately.
      await ref
          .read(encryptedMapControllerProvider.notifier)
          .refreshZonesAndAlerts();

      if (!mounted) return;
      SpHaptics.confirm();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            sentLive
                ? 'Pulse Moment sent encrypted to ${target.name}.'
                : 'Offline — Pulse Moment encrypted and queued for ${target.name}.',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _error = 'Unable to send Pulse Moment right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final readyCircles = (circlesAsync.valueOrNull ?? const [])
        .where((c) => c.isActive && c.keyStatus == CircleKeyStatus.synced)
        .toList(growable: false);

    final effectiveCircleId =
        readyCircles.any((c) => c.id == _selectedCircleId)
            ? _selectedCircleId
            : (readyCircles.isNotEmpty ? readyCircles.first.id : null);

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SpSheetHeader(
              title: 'Send Pulse Moment',
              subtitle:
                  'Share a quick encrypted update with a circle. This is a normal update, not an Emergency SOS.',
            ),
            const SizedBox(height: 16),
            if (readyCircles.isEmpty) ...[
              const SpEmptyState(
                icon: Icons.groups_outlined,
                title: 'No synced circles ready',
                description:
                    'Create or join an approved circle with a synced encryption key to send Pulse Moments.',
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ] else ...[
              if (_error != null) ...[
                SpBanner(
                  icon: Icons.error_outline_rounded,
                  title: _error!,
                  tone: SpTone.emergency,
                ),
                const SizedBox(height: 12),
              ],
              Text(
                'Recipient circle',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final circle in readyCircles)
                    ChoiceChip(
                      label: Text(circle.name),
                      selected: circle.id == effectiveCircleId,
                      onSelected: (_) {
                        SpHaptics.selection();
                        setState(() => _selectedCircleId = circle.id);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Quick update',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in _presets)
                    ChoiceChip(
                      avatar: Icon(preset.$2, size: 16),
                      label: Text(preset.$1),
                      selected: _customController.text.trim().isEmpty &&
                          _selectedPreset == preset.$1,
                      onSelected: (_) {
                        SpHaptics.selection();
                        setState(() {
                          _selectedPreset = preset.$1;
                          _customController.clear();
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _customController,
                maxLength: 140,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Or write a custom short update',
                  hintText: 'e.g. Boarding the bus now, home in 20 min',
                ),
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (context) {
                  final targetCircle = readyCircles.firstWhere(
                    (c) => c.id == effectiveCircleId,
                    orElse: () => readyCircles.first,
                  );
                  final previewText = _customController.text.trim().isNotEmpty
                      ? _customController.text.trim()
                      : _selectedPreset;
                  final scheme = Theme.of(context).colorScheme;
                  return SpSurfaceCard(
                    backgroundColor: scheme.surfaceContainerLow,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Encrypted preview for ${targetCircle.name}',
                                style: Theme.of(context).textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '“$previewText”',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _isSending ? null : () => _send(readyCircles),
                child: _isSending
                    ? const ShieldPulseLoader(size: 20, showBackground: false)
                    : const Text('Send Pulse Moment'),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}
