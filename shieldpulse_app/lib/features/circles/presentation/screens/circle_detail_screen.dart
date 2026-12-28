import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/crypto/circle_key_exchange.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../maps/presentation/widgets/offline_location_ping_dialog.dart';
import '../../../safety/domain/safety_decision_engine.dart';
import '../../domain/circle_models.dart';
import '../../domain/invite_qr_codec.dart';
import '../circles_controller.dart';

class CircleDetailScreen extends ConsumerStatefulWidget {
  const CircleDetailScreen({
    super.key,
    required this.circleId,
  });

  final String circleId;

  @override
  ConsumerState<CircleDetailScreen> createState() => _CircleDetailScreenState();
}

class _CircleDetailScreenState extends ConsumerState<CircleDetailScreen> {
  String? _busyMemberId;
  bool _isMutatingCircle = false;
  bool _preApproveFaceToFace = true;

  Future<void> _copyInviteCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Invite code $code copied to clipboard.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _rotateInviteCode() async {
    setState(() => _isMutatingCircle = true);
    try {
      await ref
          .read(circleDetailControllerProvider(widget.circleId).notifier)
          .rotateInviteCode();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('New invite code generated.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _isMutatingCircle = false);
    }
  }

  Future<void> _approveMember(CircleMemberInfo member) async {
    setState(() => _busyMemberId = member.id);
    try {
      await ref
          .read(circleDetailControllerProvider(widget.circleId).notifier)
          .approveMember(member);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Approved ${member.fullName} and delivered E2EE circle key.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Unable to seal and deliver circle key.');
    } finally {
      if (mounted) setState(() => _busyMemberId = null);
    }
  }

  Future<void> _rejectMember(CircleMemberInfo member) async {
    setState(() => _busyMemberId = member.id);
    try {
      await ref
          .read(circleDetailControllerProvider(widget.circleId).notifier)
          .rejectMember(member);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Declined request from ${member.fullName}.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _busyMemberId = null);
    }
  }

  Future<void> _removeMember(CircleMemberInfo member) async {
    final confirmed = await _confirmDialog(
      title: 'Remove Member?',
      message:
          'Remove ${member.fullName} from this Trusted Safety Circle? They will lose circle access immediately.',
      confirmLabel: 'Remove',
      isDestructive: true,
    );
    if (!confirmed) return;

    setState(() => _busyMemberId = member.id);
    try {
      await ref
          .read(circleDetailControllerProvider(widget.circleId).notifier)
          .removeMember(member);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Removed ${member.fullName} from circle.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _busyMemberId = null);
    }
  }

  Future<void> _leaveOrDeleteCircle(SafetyCircleDetail circle) async {
    final isOwner = circle.isOwner;
    final confirmed = await _confirmDialog(
      title: isOwner
          ? 'Delete "${circle.name}"?'
          : circle.isPending
              ? 'Cancel Join Request?'
              : 'Leave "${circle.name}"?',
      message: isOwner
          ? 'This permanently deletes the circle for all members and removes the local circle key from your device.'
          : 'You will be removed from this circle and your local circle key will be erased from this device.',
      confirmLabel: isOwner
          ? 'Delete Circle'
          : circle.isPending
              ? 'Cancel Request'
              : 'Leave Circle',
      isDestructive: true,
    );
    if (!confirmed) return;

    setState(() => _isMutatingCircle = true);
    try {
      final notifier =
          ref.read(circleDetailControllerProvider(widget.circleId).notifier);
      if (isOwner) {
        await notifier.deleteCircle();
      } else {
        await notifier.leaveCircle();
      }
      if (mounted) {
        context.pop();
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _isMutatingCircle = false);
    }
  }

  Future<bool> _confirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
    bool isDestructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: isDestructive
                  ? AppColors.statusEmergency
                  : Theme.of(dialogContext).colorScheme.primary,
              minimumSize: const Size(110, 42),
            ),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.statusEmergency,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<String> _buildQrDataForCircle(
    SafetyCircleDetail circle,
    String? userId,
    String? userName,
  ) async {
    final code = circle.inviteCode!;
    if (userId != null && circle.keyStatus == CircleKeyStatus.synced) {
      try {
        final key = await ref.read(circleKeyExchangeProvider).loadCircleKey(
              userId: userId,
              circleId: circle.id,
              keyVersion: circle.keyVersion,
            );
        if (key != null) {
          final bytes = await key.extractBytes();
          if (bytes.length == 32) {
            int? exp;
            String? proof;
            if (_preApproveFaceToFace &&
                circle.isOwner &&
                circle.myEncryptedKeyEnvelope != null &&
                circle.myEncryptedKeyEnvelope!.isNotEmpty) {
              exp = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 300;
              proof = await InviteQrCodec.computeDirectApprovalProof(
                ownerKeyEnvelope: circle.myEncryptedKeyEnvelope!,
                circleId: circle.id,
                inviteCode: code,
                keyVersion: circle.keyVersion,
                expUnixSeconds: exp,
              );
            }
            return InviteQrCodec.encodeOfflinePairingUri(
              inviteCode: code,
              circleId: circle.id,
              circleName: circle.name,
              keyVersion: circle.keyVersion,
              circleKeyBytes: bytes,
              ownerName: userName,
              directApprovalExp: exp,
              directApprovalProof: proof,
            );
          }
        }
      } catch (_) {}
    }
    return InviteQrCodec.encodeInviteUri(code);
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync =
        ref.watch(circleDetailControllerProvider(widget.circleId));
    final currentUserId = ref.watch(authControllerProvider).user?.id;

    return Scaffold(
      appBar: AppBar(
        title: Text(detailAsync.valueOrNull?.name ?? 'Safety Circle'),
        actions: [
          IconButton(
            onPressed: () => ref
                .read(circleDetailControllerProvider(widget.circleId).notifier)
                .refresh(),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh circle',
          ),
        ],
      ),
      body: detailAsync.when(
        loading: () => const Center(
          child: ShieldPulseLoader(size: 56, label: 'Loading circle...'),
        ),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: AppColors.statusEmergency,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      error.toString(),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => ref
                          .read(
                            circleDetailControllerProvider(widget.circleId)
                                .notifier,
                          )
                          .refresh(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        data: (circle) {
          final activeMembers = circle.activeMembers;
          final pendingMembers = circle.pendingMembers;

          return RefreshIndicator(
            onRefresh: () => ref
                .read(circleDetailControllerProvider(widget.circleId).notifier)
                .refresh(),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // Hero Zero-Knowledge Encryption Card — Light-first monochrome
                SpSurfaceCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              circle.name,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SafetyStatusBadge(
                            status: switch (circle.keyStatus) {
                              CircleKeyStatus.synced => SafetyStatus.safe,
                              CircleKeyStatus.pendingApproval =>
                                SafetyStatus.attention,
                              CircleKeyStatus.unavailable =>
                                SafetyStatus.offline,
                            },
                            label: switch (circle.keyStatus) {
                              CircleKeyStatus.synced => 'E2EE Active',
                              CircleKeyStatus.pendingApproval => 'Pending',
                              CircleKeyStatus.unavailable => 'Key Missing',
                            },
                          ),
                        ],
                      ),
                      if (circle.description != null &&
                          circle.description!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          circle.description!,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.key_outlined,
                              color: Theme.of(context).colorScheme.onSurface,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'AES-256-GCM Key Fingerprint (v${circle.keyVersion})',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    circle.localKeyFingerprint ??
                                        (circle.isPending
                                            ? 'Delivered automatically once owner approves'
                                            : 'Not synced on this device'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface,
                                          fontWeight: FontWeight.w600,
                                          fontFamily: 'monospace',
                                        ),
                                  ),
                                  if (circle.keyStatus ==
                                      CircleKeyStatus.synced) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      'Zero-knowledge E2EE • Key rotates automatically if anyone leaves',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (circle.isActive &&
                          circle.keyStatus == CircleKeyStatus.synced) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () async {
                              SpHaptics.selection();
                              await ref
                                  .read(encryptedMapControllerProvider.notifier)
                                  .syncAfterCircleChange(
                                    preferredCircleId: circle.id,
                                  );
                              if (context.mounted) {
                                context.go('/maps');
                              }
                            },
                            icon: const Icon(Icons.map_outlined, size: 18),
                            label: const Text('Open Live Circle Map'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Pending explanation banner for non-approved joiners
                if (circle.isPending) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: context.statusColors.attentionContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: context.statusColors.attention
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.hourglass_top_rounded,
                            color: context.statusColors.attention,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Waiting for the circle owner\'s 1-tap approval. Once approved, your encryption key and live mutual locations will sync automatically.',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurface,
                                fontSize: 13.5,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                // Invite Code card (active members & owner)
                if (circle.isActive && circle.inviteCode != null) ...[
                  const SizedBox(height: 18),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.share_outlined,
                                color: Theme.of(context).colorScheme.onSurface,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Circle Invite Code',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Scan this QR face-to-face to connect — works both online and completely offline. When offline, Cellular Locate works immediately and syncs automatically once internet returns.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          if (circle.isOwner &&
                              circle.myEncryptedKeyEnvelope != null &&
                              circle.myEncryptedKeyEnvelope!.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text('1-Tap Approve & Share'),
                              subtitle: Text(
                                _preApproveFaceToFace
                                    ? 'Pre-approved — joins instantly with no second approval when online.'
                                    : 'Off — you will manually approve join requests when online.',
                              ),
                              value: _preApproveFaceToFace,
                              onChanged: (v) {
                                SpHaptics.selection();
                                setState(() => _preApproveFaceToFace = v);
                              },
                            ),
                          ],
                          const SizedBox(height: 12),
                          Center(
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppColors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.slateBorder,
                                  width: 1.5,
                                ),
                              ),
                              child: FutureBuilder<String>(
                                future: _buildQrDataForCircle(
                                  circle,
                                  currentUserId,
                                  ref.read(authControllerProvider).user?.fullName,
                                ),
                                builder: (context, snap) => QrImageView(
                                  data: snap.data ??
                                      InviteQrCodec.encodeInviteUri(
                                        circle.inviteCode!,
                                      ),
                                  version: QrVersions.auto,
                                  size: 192,
                                  eyeStyle: const QrEyeStyle(
                                    eyeShape: QrEyeShape.square,
                                    color: AppColors.navyDeep,
                                  ),
                                  dataModuleStyle: const QrDataModuleStyle(
                                    dataModuleShape: QrDataModuleShape.square,
                                    color: AppColors.navyDeep,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.offWhite,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.slateBorder),
                            ),
                            child: Center(
                              child: SelectableText(
                                circle.inviteCode!,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2.0,
                                  fontFamily: 'monospace',
                                  color: AppColors.navyDeep,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () =>
                                      _copyInviteCode(circle.inviteCode!),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(0, 44),
                                  ),
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                  label: const Text('Copy Code'),
                                ),
                              ),
                              if (circle.isOwner) ...[
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: _isMutatingCircle
                                      ? null
                                      : _rotateInviteCode,
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 44),
                                  ),
                                  icon: const Icon(Icons.autorenew_rounded,
                                      size: 18),
                                  label: const Text('Rotate'),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                // Pending Member Approvals (Owner only)
                if (circle.isOwner && pendingMembers.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Pending Join Requests (${pendingMembers.length})',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  for (final member in pendingMembers) ...[
                    Card(
                      color: context.statusColors.attentionContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: context.statusColors.attention
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: AppColors.navyDeep,
                                  child: Text(
                                    member.initials,
                                    style: const TextStyle(
                                      color: AppColors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        member.fullName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15.5,
                                          color: AppColors.navyDeep,
                                        ),
                                      ),
                                      Text(
                                        member.email,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: Color(0xFF78350F),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (member.publicKeyFingerprint != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                'X25519 Key: ${member.publicKeyFingerprint}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: Color(0xFF78350F),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: _busyMemberId != null
                                        ? null
                                        : () => _approveMember(member),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.statusSafe,
                                      minimumSize: const Size(0, 42),
                                    ),
                                    icon: _busyMemberId == member.id
                                        ? const ShieldPulseLoader(
                                            size: 16,
                                            showBackground: false,
                                          )
                                        : const Icon(Icons.verified_outlined,
                                            size: 18),
                                    label: const Text('Approve & Send Key'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton(
                                  onPressed: _busyMemberId != null
                                      ? null
                                      : () => _rejectMember(member),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.statusEmergency,
                                    side: const BorderSide(
                                      color: AppColors.statusEmergency,
                                    ),
                                    minimumSize: const Size(86, 42),
                                  ),
                                  child: const Text('Decline'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],

                // Active Member Safety Roster
                if (activeMembers.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Circle Members (${activeMembers.length})',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  for (final member in activeMembers) ...[
                    _MemberSafetyCard(
                      member: member,
                      isCurrentUser: member.userId == currentUserId,
                      canRemove: circle.isOwner && !member.isOwner,
                      isBusy: _busyMemberId == member.id,
                      onRemove: () => _removeMember(member),
                      onRetrieveOfflineLocation: member.userId == currentUserId
                          ? null
                          : () => showOfflineLocationPingDialog(
                                context,
                                ref,
                                circleId: circle.id,
                                memberUserId: member.userId,
                                memberName: member.fullName,
                                initialPhoneNumber: member.phoneNumber,
                              ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],

                // Leave / Delete Circle Action
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: _isMutatingCircle
                      ? null
                      : () => _leaveOrDeleteCircle(circle),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.statusEmergency,
                    side: const BorderSide(color: AppColors.statusEmergency),
                  ),
                  icon: Icon(
                    circle.isOwner
                        ? Icons.delete_outline_rounded
                        : Icons.exit_to_app_rounded,
                  ),
                  label: Text(
                    circle.isOwner
                        ? 'Delete Safety Circle'
                        : circle.isPending
                            ? 'Cancel Join Request'
                            : 'Leave Safety Circle',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MemberSafetyCard extends StatelessWidget {
  const _MemberSafetyCard({
    required this.member,
    required this.isCurrentUser,
    required this.canRemove,
    required this.isBusy,
    required this.onRemove,
    this.onRetrieveOfflineLocation,
  });

  final CircleMemberInfo member;
  final bool isCurrentUser;
  final bool canRemove;
  final bool isBusy;
  final VoidCallback onRemove;
  final VoidCallback? onRetrieveOfflineLocation;

  @override
  Widget build(BuildContext context) {
    final statusLabel = switch (member.safetyStatus) {
      SafetyStatus.safe => 'Safe',
      SafetyStatus.attention => 'Attention',
      SafetyStatus.emergency => 'Emergency',
      SafetyStatus.offline => 'Standby',
    };

    final scheme = Theme.of(context).colorScheme;
    return SpSurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SpAvatar(
                name: member.fullName,
                radius: 21,
                statusTone: switch (member.safetyStatus) {
                  SafetyStatus.safe => SpTone.safe,
                  SafetyStatus.attention => SpTone.attention,
                  SafetyStatus.emergency => SpTone.emergency,
                  SafetyStatus.offline => null,
                },
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${member.fullName}${isCurrentUser ? ' (You)' : ''}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      member.isOwner ? 'Circle Owner' : 'Trusted Member',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              SafetyStatusBadge(
                status: member.safetyStatus,
                label: statusLabel,
              ),
            ],
          ),
            if (member.phoneNumber != null || member.emergencyNote != null) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),
              if (member.phoneNumber != null)
                Row(
                  children: [
                    Icon(
                      Icons.phone_outlined,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      member.phoneNumber!,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              if (member.emergencyNote != null) ...[
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.medical_information_outlined,
                      size: 16,
                      color: AppColors.textSecondaryLight,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        member.emergencyNote!,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ],
            ],
            if (onRetrieveOfflineLocation != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: isBusy ? null : onRetrieveOfflineLocation,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: const Icon(Icons.satellite_alt_rounded, size: 16),
                  label: const Text('Retrieve Location (Offline SMS)'),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  member.hasEncryptedKey
                      ? Icons.lock_outline_rounded
                      : Icons.lock_open_rounded,
                  size: 15,
                  color: member.hasEncryptedKey
                      ? AppColors.statusSafe
                      : AppColors.statusOffline,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    member.hasEncryptedKey
                        ? 'Encrypted key delivered'
                        : 'Pending key sync',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: member.hasEncryptedKey
                          ? AppColors.statusSafe
                          : AppColors.statusOffline,
                    ),
                  ),
                ),
                if (canRemove)
                  TextButton(
                    onPressed: isBusy ? null : onRemove,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.statusEmergency,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
    );
  }
}
