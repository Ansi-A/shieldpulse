import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/domain/safety_decision_engine.dart';
import '../../data/circles_repository.dart';
import '../../domain/circle_models.dart';
import '../../domain/invite_qr_codec.dart';
import '../circles_controller.dart';
import 'qr_invite_scanner_screen.dart';

class CirclesScreen extends ConsumerWidget {
  const CirclesScreen({super.key});

  Future<void> _showCreateCircleDialog(BuildContext context) async {
    final created = await showDialog<SafetyCircleDetail>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CreateCircleDialog(),
    );

    if (created != null && context.mounted) {
      context.push('/circles/${created.id}');
    }
  }

  Future<void> _showJoinCircleDialog(
    BuildContext context, {
    String? initialCode,
  }) async {
    final joined = await showDialog<SafetyCircleSummary>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _JoinCircleDialog(initialCode: initialCode),
    );

    if (joined != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Join request sent to "${joined.name}". Waiting for owner approval.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _scanQrAndJoin(BuildContext context, WidgetRef ref) async {
    final scannedRaw = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrInviteScannerScreen(),
      ),
    );
    if (scannedRaw == null || !context.mounted) return;

    final parsed = InviteQrCodec.parsePayload(scannedRaw);
    if (parsed == null) return;

    // If the scanned QR carries a direct in-person Circle Key bundle, pair
    // seamlessly right now (works identically both online AND offline, and
    // auto-queues server registration when offline).
    if (parsed.hasOfflineKeyBundle) {
      final user = ref.read(authControllerProvider).user;
      if (user != null) {
        try {
          final result = await ref
              .read(circlesRepositoryProvider)
              .joinWithQrPayload(
                userId: user.id,
                parsed: parsed,
                knownServerPublicKey: user.publicKeyBase64,
              );
          await ref.read(circlesListControllerProvider.notifier).refresh();
          await ref
              .read(encryptedMapControllerProvider.notifier)
              .syncAfterCircleChange(
                preferredCircleId: result.circle.id,
                autoStartSharingIfPermitted: true,
              );
          if (!context.mounted) return;
          final messenger = ScaffoldMessenger.of(context);
          messenger.clearSnackBars();
          messenger.showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              dismissDirection: DismissDirection.horizontal,
              duration: const Duration(seconds: 5),
              content: Text(
                result.pairedOffline
                    ? 'Paired offline with "${result.circle.name}" — Cellular Locate works now, and your circle will sync automatically once online.'
                    : 'Connected to "${result.circle.name}". Encryption keys synced!',
              ),
            ),
          );
          return;
        } on ApiException catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              dismissDirection: DismissDirection.horizontal,
              duration: const Duration(seconds: 5),
              backgroundColor: AppColors.statusEmergency,
              content: Text(e.message),
            ),
          );
          return;
        }
      }
    }

    await _showJoinCircleDialog(context, initialCode: parsed.inviteCode);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final syncStatus = ref.watch(realtimeSyncControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trusted Circles'),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _LiveSyncIndicator(status: syncStatus),
            ),
          ),
          IconButton(
            onPressed: () =>
                ref.read(circlesListControllerProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Sync now',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            ref.read(circlesListControllerProvider.notifier).refresh(),
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(480),
          padding: const EdgeInsets.all(20),
          children: [
            // Light-first Google monochrome identity card + Create / Join actions
            SpSurfaceCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.enhanced_encryption_outlined,
                          color: Theme.of(context).colorScheme.onSurface,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Your Trusted Circle',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Private & encrypted • Nothing is shared until you approve.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final textScale =
                          MediaQuery.textScalerOf(context).scale(1.0);
                      final createBtn = FilledButton.icon(
                        onPressed: () => _showCreateCircleDialog(context),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 46),
                        ),
                        icon: const Icon(
                          Icons.add_circle_outline_rounded,
                          size: 19,
                        ),
                        label: const Text('Create Circle'),
                      );
                      final scanBtn = OutlinedButton.icon(
                        onPressed: () => _scanQrAndJoin(context, ref),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                        ),
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 18,
                        ),
                        label: const Text('Scan QR'),
                      );
                      if (constraints.maxWidth < 310 || textScale > 1.3) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            createBtn,
                            const SizedBox(height: 10),
                            scanBtn,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: createBtn),
                          const SizedBox(width: 10),
                          Expanded(child: scanBtn),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      onPressed: () => _showJoinCircleDialog(context),
                      child: const Text('Have an invite code? Enter manually'),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            circlesAsync.when(
              loading: () => const SpSkeletonList(count: 3),
              error: (error, _) => SpSurfaceCard(
                child: Column(
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      color: AppColors.statusEmergency,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Unable to Load Circles',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      error.toString(),
                      style: Theme.of(context).textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: () {
                        SpHaptics.selection();
                        ref
                            .read(circlesListControllerProvider.notifier)
                            .refresh();
                      },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(140, 44),
                      ),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
              data: (circles) {
                if (circles.isEmpty) {
                  return SpSurfaceCard(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                          child: Icon(
                            Icons.groups_outlined,
                            size: 34,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Your circle starts here',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Connect family or close friends in seconds with a single QR scan. Private by default — only the people you approve can ever see you.',
                          style: Theme.of(context).textTheme.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your Safety Circles (${circles.length})',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    for (final circle in circles) ...[
                      _CircleSummaryCard(
                        circle: circle,
                        onTap: () => context.push('/circles/${circle.id}'),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Owns its [TextEditingController]s inside State so disposal happens strictly
/// after the dialog exit animation finishes (no controller-after-dispose errors).
class _CreateCircleDialog extends ConsumerStatefulWidget {
  const _CreateCircleDialog();

  @override
  ConsumerState<_CreateCircleDialog> createState() =>
      _CreateCircleDialogState();
}

class _CreateCircleDialogState extends ConsumerState<_CreateCircleDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  String? _errorText;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    try {
      final circle =
          await ref.read(circlesListControllerProvider.notifier).createCircle(
                name: _nameController.text,
                description: _descController.text,
              );
      if (mounted) {
        Navigator.of(context).pop(circle);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = 'Unable to create circle right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Create Safety Circle'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'A 256-bit AES-256-GCM encryption key is generated on your device and never shared in plaintext with the server.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              if (_errorText != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.statusColors.emergencyContainer,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: context.statusColors.emergency
                          .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _errorText!,
                    style: TextStyle(
                      color: context.statusColors.emergency,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                enabled: !_isSubmitting,
                decoration: const InputDecoration(
                  labelText: 'Circle Name',
                  hintText: 'Family Safety',
                  prefixIcon: Icon(Icons.groups_outlined),
                ),
                validator: (value) {
                  if ((value?.trim().length ?? 0) < 2) {
                    return 'Enter at least 2 characters.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _descController,
                maxLines: 2,
                maxLength: 280,
                enabled: !_isSubmitting,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                  hintText: 'Home & daily commute check-ins',
                  prefixIcon: Icon(Icons.notes_rounded),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isSubmitting ? null : _submit,
          style: FilledButton.styleFrom(
            minimumSize: const Size(110, 44),
          ),
          child: _isSubmitting
              ? const ShieldPulseLoader(size: 18, showBackground: false)
              : const Text('Create'),
        ),
      ],
    );
  }
}

class _JoinCircleDialog extends ConsumerStatefulWidget {
  const _JoinCircleDialog({this.initialCode});

  final String? initialCode;

  @override
  ConsumerState<_JoinCircleDialog> createState() => _JoinCircleDialogState();
}

class _JoinCircleDialogState extends ConsumerState<_JoinCircleDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _codeController;
  String? _errorText;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController(text: widget.initialCode ?? '');
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _openScanner() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrInviteScannerScreen(),
      ),
    );
    if (scanned != null && mounted) {
      _codeController.text = scanned;
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    try {
      final result = await ref
          .read(circlesListControllerProvider.notifier)
          .joinCircle(_codeController.text);
      if (mounted) {
        Navigator.of(context).pop(result);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorText = 'Unable to submit join request. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Join Safety Circle'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Enter the invite code shared by a circle owner. Once approved, they will send you the end-to-end encrypted circle key.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              if (_errorText != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.statusColors.emergencyContainer,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: context.statusColors.emergency
                          .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _errorText!,
                    style: TextStyle(
                      color: context.statusColors.emergency,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _codeController,
                enabled: !_isSubmitting,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Invite Code',
                  hintText: 'SP-8F4K-2M9Q',
                  prefixIcon: const Icon(Icons.vpn_key_outlined),
                  suffixIcon: IconButton(
                    onPressed: _isSubmitting ? null : _openScanner,
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    tooltip: 'Scan QR Code',
                  ),
                ),
                validator: (value) {
                  final cleaned = value?.trim() ?? '';
                  if (cleaned.length < 6) {
                    return 'Enter a valid invite code (e.g. SP-XXXX-XXXX).';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isSubmitting ? null : _submit,
          style: FilledButton.styleFrom(
            minimumSize: const Size(110, 44),
          ),
          child: _isSubmitting
              ? const ShieldPulseLoader(size: 18, showBackground: false)
              : const Text('Request Join'),
        ),
      ],
    );
  }
}

class _CircleSummaryCard extends StatelessWidget {
  const _CircleSummaryCard({
    required this.circle,
    required this.onTap,
  });

  final SafetyCircleSummary circle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (SafetyStatus badgeStatus, String badgeLabel) =
        switch (circle.keyStatus) {
      CircleKeyStatus.synced => (SafetyStatus.safe, 'E2EE Key Synced'),
      CircleKeyStatus.pendingApproval => (
          SafetyStatus.attention,
          'Awaiting Approval',
        ),
      CircleKeyStatus.unavailable => (
          SafetyStatus.offline,
          'Key Unavailable',
        ),
    };

    final scheme = Theme.of(context).colorScheme;
    return SpSurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outline),
                ),
                child: Icon(
                  circle.isOwner
                      ? Icons.admin_panel_settings_outlined
                      : Icons.groups_outlined,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      circle.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (circle.description != null &&
                        circle.description!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        circle.description!,
                        style: Theme.of(context).textTheme.bodyMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SafetyStatusBadge(status: badgeStatus, label: badgeLabel),
              _InfoChip(
                icon: Icons.people_outline_rounded,
                label:
                    '${circle.activeMemberCount} ${circle.activeMemberCount == 1 ? 'member' : 'members'}',
              ),
              _InfoChip(
                icon: Icons.badge_outlined,
                label: circle.isOwner ? 'Owner' : 'Member',
              ),
              if (circle.isOwner && circle.pendingMemberCount > 0)
                SafetyStatusBadge(
                  status: SafetyStatus.attention,
                  label: '${circle.pendingMemberCount} pending',
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveSyncIndicator extends StatelessWidget {
  const _LiveSyncIndicator({required this.status});

  final RealtimeSyncStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (Color dotColor, String label) = switch (status) {
      RealtimeSyncStatus.connected => (AppColors.statusSafe, 'Live'),
      RealtimeSyncStatus.connecting => (AppColors.statusAttention, 'Syncing'),
      RealtimeSyncStatus.disconnected => (AppColors.statusOffline, 'Offline'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.offWhite,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.slateBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppColors.textSecondaryLight),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondaryLight,
            ),
          ),
        ],
      ),
    );
  }
}
