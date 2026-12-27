import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../domain/safety_decision_engine.dart';
import '../../domain/safety_event_models.dart';
import '../safety_controller.dart';
import '../widgets/encrypted_audio_clue_card.dart';

class SafetyCenterScreen extends ConsumerStatefulWidget {
  const SafetyCenterScreen({super.key});

  @override
  ConsumerState<SafetyCenterScreen> createState() => _SafetyCenterScreenState();
}

class _SafetyCenterScreenState extends ConsumerState<SafetyCenterScreen> {
  bool _showLocalAuditTab = false;

  String _formatCountdown(int totalSeconds) {
    final clamped = totalSeconds.clamp(0, 86400);
    final mins = (clamped ~/ 60).toString().padLeft(2, '0');
    final secs = (clamped % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String _formatRelativeTime(DateTime utcTime) {
    final diff = DateTime.now().toUtc().difference(utcTime.toUtc());
    if (diff.inSeconds < 45) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final safetyState = ref.watch(safetyControllerProvider);
    final safetyNotifier = ref.read(safetyControllerProvider.notifier);
    final decisionAsync = ref.watch(liveSafetyDecisionProvider);
    final user = ref.watch(authControllerProvider).user;

    final activeSosAlerts = safetyState.activeSosAlerts;
    final statusColors = context.statusColors;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Safety Center & SOS'),
        actions: [
          IconButton(
            onPressed: safetyNotifier.refreshAll,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Sync safety events',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: safetyNotifier.refreshAll,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // Active incoming Circle SOS Alerts (highest visual priority)
            if (activeSosAlerts.isNotEmpty) ...[
              for (final alert in activeSosAlerts) ...[
                _ActiveSosAlertBanner(
                  alert: alert,
                  currentUserId: user?.id,
                  isCurrentUser:
                      alert.userId == user?.id || alert.userId == 'local',
                  isBusy: safetyState.isBusy ||
                      safetyState.resolvingSosIds.contains(alert.id),
                  relativeTime: _formatRelativeTime(alert.createdAt),
                  onOpenMap: () => context.go('/dashboard'),
                  onAcknowledge: alert.userId != user?.id &&
                          alert.userId != 'local' &&
                          (user == null || !alert.isAcknowledgedBy(user.id))
                      ? () => safetyNotifier.acknowledgePeerSos(alert.id)
                      : null,
                  onResolveMine:
                      alert.userId == user?.id || alert.userId == 'local'
                          ? () => safetyNotifier.resolveSosById(alert.id)
                          : null,
                ),
                const SizedBox(height: 14),
              ],
            ],

            if (safetyState.sosResolveQueuedOffline) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: statusColors.attentionContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: statusColors.attention.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  'SOS resolution saved locally — waiting for server reconnect to notify circles.',
                  style: TextStyle(
                    color: statusColors.attention,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],

            if (safetyState.errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: statusColors.emergencyContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: statusColors.emergency.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  safetyState.errorMessage!,
                  style: TextStyle(
                    color: statusColors.emergency,
                    fontSize: 13.5,
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Rule-Based Safety Engine Live Summary Card — keeps previous data
            // mounted during refresh so the screen NEVER bounces up and down.
            SpSurfaceCard(
              padding: const EdgeInsets.all(18),
              child: Builder(
                builder: (context) {
                  final decision = decisionAsync.valueOrNull;
                  if (decision == null) {
                    if (decisionAsync.hasError) {
                      return Text(
                        'Safety engine unavailable.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      );
                    }
                    return Text(
                      'Evaluating rule-based safety state...',
                      style: Theme.of(context).textTheme.bodyMedium,
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              decision.headline,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SafetyStatusBadge(
                            status: decision.status,
                            label: switch (decision.status) {
                              SafetyStatus.safe => 'Safe',
                              SafetyStatus.attention => 'Attention',
                              SafetyStatus.emergency => 'SOS',
                              SafetyStatus.offline => 'Standby',
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        decision.reason,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Deterministic SOS Engine: ${decision.engineId} (ML-independent)',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(fontFamily: 'monospace'),
                      ),
                    ],
                  );
                },
              ),
            ),

            const SizedBox(height: 18),

            // One-Tap SOS Escalation Card with 3-Second Cancellation Countdown
            SpAnimatedState(
              child: KeyedSubtree(
                key: ValueKey(
                  safetyState.isSosCountingDown
                      ? 'sos-countdown'
                      : safetyState.isSosActive
                          ? 'sos-active'
                          : 'sos-idle',
                ),
                child: _SosEscalationCard(
                  safetyState: safetyState,
                  emergencyNote: user?.emergencyNote,
                  onBeginCountdown: () {
                    SpHaptics.heavy();
                    safetyNotifier.beginSosCountdown();
                  },
                  onCancelCountdown: () {
                    SpHaptics.selection();
                    safetyNotifier.cancelSosCountdown();
                  },
                  onSendNow: () {
                    SpHaptics.heavy();
                    safetyNotifier.confirmSosNow();
                  },
                  onResolveSos: () {
                    SpHaptics.confirm();
                    final target = safetyState.myActiveSosEvent;
                    if (target != null) {
                      safetyNotifier.resolveSosById(target.id);
                    } else {
                      safetyNotifier.resolveActiveSos();
                    }
                  },
                ),
              ),
            ),

            const SizedBox(height: 18),

            // Timed Safety Check-In Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.timer_outlined,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Timed Safety Check-In',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Confirm you are safe now, or start a countdown timer. If the deadline passes without check-in, your circles are alerted (Amber).',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 14),
                    if (safetyState.checkInDueAt != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: safetyState.isCheckInOverdue
                              ? statusColors.attentionContainer
                              : statusColors.safeContainer,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: (safetyState.isCheckInOverdue
                                    ? statusColors.attention
                                    : statusColors.safe)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              safetyState.isCheckInOverdue
                                  ? 'CHECK-IN OVERDUE'
                                  : 'NEXT CHECK-IN DUE IN',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: safetyState.isCheckInOverdue
                                    ? statusColors.attention
                                    : statusColors.safe,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _formatCountdown(
                                safetyState.remainingCheckInSeconds ?? 0,
                              ),
                              style: TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'monospace',
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: safetyState.isBusy
                                        ? null
                                        : () async {
                                            SpHaptics.confirm();
                                            final ok = await safetyNotifier
                                                .checkInSafe();
                                            if (ok && context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Checked in safe.',
                                                  ),
                                                  behavior:
                                                      SnackBarBehavior.floating,
                                                ),
                                              );
                                            }
                                          },
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.statusSafe,
                                      minimumSize: const Size(0, 44),
                                    ),
                                    icon: const Icon(
                                      Icons.check_circle_outline_rounded,
                                      size: 18,
                                    ),
                                    label: const Text("I'm Safe"),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton(
                                  onPressed: safetyState.isBusy
                                      ? null
                                      : safetyNotifier.cancelTimedCheckIn,
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(90, 44),
                                  ),
                                  child: const Text('Cancel'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      FilledButton.icon(
                        onPressed: safetyState.isBusy
                            ? null
                            : () async {
                                SpHaptics.confirm();
                                final ok = await safetyNotifier.checkInSafe();
                                if (ok && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Safe check-in sent to your circles.',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.statusSafe,
                        ),
                        icon: const Icon(Icons.verified_user_outlined),
                        label: const Text("I'm Safe — Check In Now"),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Or start a timed check-in:',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final option in const [
                            (1, '1m (Test)'),
                            (15, '15 min'),
                            (30, '30 min'),
                            (60, '60 min'),
                          ])
                            ActionChip(
                              avatar: Icon(
                                Icons.schedule_rounded,
                                size: 16,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                              label: Text(option.$2),
                              onPressed: safetyState.isBusy
                                  ? null
                                  : () {
                                      SpHaptics.selection();
                                      safetyNotifier.startTimedCheckIn(
                                        minutes: option.$1,
                                      );
                                    },
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: 22),

            // Toggle between Circle Safety Timeline & Local Drift SQLite Audit Log
            SegmentedButton<bool>(
              segments: [
                ButtonSegment<bool>(
                  value: false,
                  icon: const Icon(Icons.groups_outlined, size: 18),
                  label: Text(
                    'Circle Feed (${safetyState.circleEvents.length})',
                  ),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: const Icon(Icons.history_rounded, size: 18),
                  label: Text(
                    'Local Audit (${safetyState.localAuditLog.length})',
                  ),
                ),
              ],
              selected: {_showLocalAuditTab},
              onSelectionChanged: (selection) {
                setState(() => _showLocalAuditTab = selection.first);
              },
            ),

            const SizedBox(height: 12),

            if (!_showLocalAuditTab)
              _CircleEventsList(
                events: safetyState.circleEvents,
                formatTime: _formatRelativeTime,
              )
            else
              _LocalAuditList(
                entries: safetyState.localAuditLog,
                formatTime: _formatRelativeTime,
              ),
          ],
        ),
      ),
    );
  }
}

class _SosEscalationCard extends StatelessWidget {
  const _SosEscalationCard({
    required this.safetyState,
    required this.emergencyNote,
    required this.onBeginCountdown,
    required this.onCancelCountdown,
    required this.onSendNow,
    required this.onResolveSos,
  });

  final SafetyState safetyState;
  final String? emergencyNote;
  final VoidCallback onBeginCountdown;
  final VoidCallback onCancelCountdown;
  final VoidCallback onSendNow;
  final VoidCallback onResolveSos;

  @override
  Widget build(BuildContext context) {
    if (safetyState.isSosCountingDown) {
      return Card(
        color: AppColors.statusEmergency,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Text(
                'BROADCASTING SOS IN',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${safetyState.sosCountdownSeconds}',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 52,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Your Trusted Safety Circles will be alerted immediately with your emergency note.',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 13.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                  final stackVertically =
                      constraints.maxWidth < 300 || textScale > 1.35;
                  final cancelBtn = FilledButton(
                    onPressed: onCancelCountdown,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.white,
                      foregroundColor: AppColors.statusEmergency,
                    ),
                    child: const Text('CANCEL SOS'),
                  );
                  final sendNowBtn = OutlinedButton(
                    onPressed: onSendNow,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.white,
                      side: const BorderSide(color: AppColors.white),
                      minimumSize: const Size(110, 52),
                    ),
                    child: const Text('Send Now'),
                  );
                  if (stackVertically) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        cancelBtn,
                        const SizedBox(height: 10),
                        sendNowBtn,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: cancelBtn),
                      const SizedBox(width: 10),
                      sendNowBtn,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      );
    }

    if (safetyState.isSosActive) {
      final deliveryState =
          safetyState.mySosDeliveryState ?? SosDeliveryState.acceptedByServer;
      final activeEvent = safetyState.myActiveSosEvent;
      final isQueuedLocally = deliveryState == SosDeliveryState.queuedLocally;

      final String headline = switch (deliveryState) {
        SosDeliveryState.queuedLocally => 'SOS Queued Locally — Not Sent Yet',
        SosDeliveryState.acceptedByServer => 'SOS Accepted by Server',
        SosDeliveryState.deliveredToRecipient => 'SOS Delivered to Circle',
        SosDeliveryState.acknowledgedByRecipient => 'SOS Acknowledged',
        SosDeliveryState.resolved => 'SOS Resolved',
      };

      final String detailMessage;
      if (isQueuedLocally) {
        final retryNote = safetyState.sosFailedRetryCount > 0
            ? ' (${safetyState.sosFailedRetryCount} delivery retries failed — still retrying.)'
            : '';
        detailMessage =
            'No connection to server. Your SOS is stored on this phone and has NOT reached your circles yet. It will transmit automatically as soon as connectivity returns.$retryNote';
      } else if (deliveryState == SosDeliveryState.acknowledgedByRecipient) {
        final names = activeEvent?.acknowledgedReceipts
                .map((r) => r.recipientFullName)
                .join(', ') ??
            'a circle member';
        detailMessage =
            'Acknowledged by $names. Tap below once you are safe to resolve this SOS.';
      } else if (deliveryState == SosDeliveryState.deliveredToRecipient) {
        final count = activeEvent?.deliveredCount ?? 1;
        detailMessage =
            'Delivered to $count circle device${count == 1 ? '' : 's'}. Waiting for explicit acknowledgement.';
      } else {
        detailMessage =
            'Accepted by server. Waiting for circle member devices to confirm receipt.';
      }

      final int stepIndex = switch (deliveryState) {
        SosDeliveryState.queuedLocally => 0,
        SosDeliveryState.acceptedByServer => 1,
        SosDeliveryState.deliveredToRecipient => 2,
        SosDeliveryState.acknowledgedByRecipient => 3,
        SosDeliveryState.resolved => 4,
      };

      final statusColors = context.statusColors;
      final accent =
          isQueuedLocally ? statusColors.attention : statusColors.emergency;
      final bg = isQueuedLocally
          ? statusColors.attentionContainer
          : statusColors.emergencyContainer;

      return Card(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: accent,
            width: 1.5,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SpSosDeliveryStepper(
                activeStepIndex: stepIndex,
                isQueuedOffline: isQueuedLocally,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(
                    isQueuedLocally
                        ? Icons.cloud_off_rounded
                        : Icons.sos_rounded,
                    color: accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      headline,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                detailMessage,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Theme.of(context).colorScheme.onSurface,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              _BlackBoxAudioStatusStrip(
                isRecording: safetyState.isRecordingAudioClue,
                statusMessage: safetyState.audioClueStatusMessage,
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: safetyState.isBusy ? null : onResolveSos,
                style: FilledButton.styleFrom(
                  backgroundColor: statusColors.safe,
                  foregroundColor: AppColors.white,
                ),
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: const Text('Mark Myself Safe (Resolve SOS)'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: safetyState.isBusy ? null : onBeginCountdown,
                style: OutlinedButton.styleFrom(
                  foregroundColor: statusColors.emergency,
                  side: BorderSide(
                    color: statusColors.emergency.withValues(alpha: 0.45),
                  ),
                ),
                icon: const Icon(Icons.add_alert_outlined, size: 18),
                label: const Text('Trigger Another Independent SOS'),
              ),
            ],
          ),
        ),
      );
    }

    final statusColors = context.statusColors;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: statusColors.emergencyContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.sos_rounded,
                    color: statusColors.emergency,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'One-Tap Emergency SOS',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '3-second cancel window before alerting circles',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (emergencyNote != null && emergencyNote!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Text(
                  'Emergency Note included: $emergencyNote',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
            const SizedBox(height: 12),
            _BlackBoxAudioStatusStrip(
              isRecording: safetyState.isRecordingAudioClue,
              statusMessage: safetyState.audioClueStatusMessage,
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: safetyState.isBusy ? null : onBeginCountdown,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.statusEmergency,
                foregroundColor: AppColors.white,
              ),
              icon: const Icon(Icons.warning_rounded),
              label: const Text('Trigger Emergency SOS'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveSosAlertBanner extends StatelessWidget {
  const _ActiveSosAlertBanner({
    required this.alert,
    required this.currentUserId,
    required this.isCurrentUser,
    required this.isBusy,
    required this.relativeTime,
    required this.onOpenMap,
    this.onAcknowledge,
    this.onResolveMine,
  });

  final SafetyEventRecord alert;
  final String? currentUserId;
  final bool isCurrentUser;
  final bool isBusy;
  final String relativeTime;
  final VoidCallback onOpenMap;
  final VoidCallback? onAcknowledge;
  final VoidCallback? onResolveMine;

  @override
  Widget build(BuildContext context) {
    final alreadyAckedByMe =
        currentUserId != null && alert.isAcknowledgedBy(currentUserId!);
    final ackNames = alert.acknowledgedReceipts
        .map((r) => r.recipientFullName)
        .join(', ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.statusEmergency,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sos_rounded, color: AppColors.white, size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCurrentUser
                      ? 'YOUR SOS IS ACTIVE'
                      : 'EMERGENCY: ${alert.userFullName.toUpperCase()}',
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                relativeTime,
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            ackNames.isNotEmpty
                ? 'Status: ${alert.deliveryState.shortLabel} ($ackNames)'
                : 'Status: ${alert.deliveryState.shortLabel}',
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (alert.message != null) ...[
            const SizedBox(height: 8),
            Text(
              alert.message!,
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 13.5,
                height: 1.35,
              ),
            ),
          ],
          if (alert.userPhoneNumber != null && !isCurrentUser) ...[
            const SizedBox(height: 6),
            Text(
              'Phone: ${alert.userPhoneNumber}',
              style: const TextStyle(
                color: AppColors.white,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
          if (!alert.id.startsWith('offline-')) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: EncryptedAudioClueCard(sosEventId: alert.id),
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final openMapBtn = FilledButton.icon(
                onPressed: onOpenMap,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.white,
                  foregroundColor: AppColors.statusEmergency,
                  minimumSize: const Size(0, 42),
                ),
                icon: const Icon(Icons.map_rounded, size: 18),
                label: const Text('Open Map'),
              );
              final ackBtn = !isCurrentUser
                  ? OutlinedButton(
                      onPressed: isBusy ? null : onAcknowledge,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.white,
                        side: const BorderSide(color: AppColors.white),
                        minimumSize: const Size(116, 42),
                      ),
                      child: Text(
                        alreadyAckedByMe ? 'Acknowledged' : 'Acknowledge',
                      ),
                    )
                  : null;
              final resolveBtn = onResolveMine != null
                  ? OutlinedButton(
                      onPressed: isBusy ? null : onResolveMine,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.white,
                        side: const BorderSide(color: AppColors.white),
                        minimumSize: const Size(96, 42),
                      ),
                      child: const Text('Resolve'),
                    )
                  : null;

              if (constraints.maxWidth < 310 || textScale > 1.3) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    openMapBtn,
                    if (ackBtn != null) ...[
                      const SizedBox(height: 8),
                      ackBtn,
                    ],
                    if (resolveBtn != null) ...[
                      const SizedBox(height: 8),
                      resolveBtn,
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: openMapBtn),
                  if (ackBtn != null) ...[
                    const SizedBox(width: 8),
                    ackBtn,
                  ],
                  if (resolveBtn != null) ...[
                    const SizedBox(width: 8),
                    resolveBtn,
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CircleEventsList extends StatelessWidget {
  const _CircleEventsList({
    required this.events,
    required this.formatTime,
  });

  final List<SafetyEventRecord> events;
  final String Function(DateTime) formatTime;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No safety check-ins or SOS events recorded yet.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final event in events) ...[
          Card(
            child: ListTile(
              title: Text(
                '${event.userFullName} • ${event.displayTitle}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              subtitle: Text(
                '${event.message ?? ''}\n${formatTime(event.createdAt)}',
                style: const TextStyle(fontSize: 12.5, height: 1.35),
              ),
              isThreeLine: true,
              trailing: SafetyStatusBadge(
                status: event.safetyStatus,
                label: switch (event.safetyStatus) {
                  SafetyStatus.safe => 'Safe',
                  SafetyStatus.attention => 'Attention',
                  SafetyStatus.emergency =>
                    event.isResolved ? 'Resolved' : 'SOS',
                  SafetyStatus.offline => 'Standby',
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _LocalAuditList extends StatelessWidget {
  const _LocalAuditList({
    required this.entries,
    required this.formatTime,
  });

  final List<LocalSafetyAuditEntry> entries;
  final String Function(DateTime) formatTime;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'Local Drift SQLite audit log is empty. Check-ins, timers, and SOS actions will appear here.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final entry in entries) ...[
          Card(
            child: ListTile(
              title: Text(
                entry.eventType,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                '${entry.detail}\n${formatTime(entry.createdAt)}',
                style: const TextStyle(fontSize: 12.5, height: 1.35),
              ),
              isThreeLine: true,
              trailing: SafetyStatusBadge(
                status: entry.status,
                label: entry.status.name.toUpperCase(),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// Compact readiness & live-recording indicator for 15s E2EE Black-Box Audio
/// shown directly inside Safety Center so users always know whether mic
/// capture is armed, recording, uploaded, or blocked by permission.
class _BlackBoxAudioStatusStrip extends ConsumerStatefulWidget {
  const _BlackBoxAudioStatusStrip({
    required this.isRecording,
    required this.statusMessage,
  });

  final bool isRecording;
  final String? statusMessage;

  @override
  ConsumerState<_BlackBoxAudioStatusStrip> createState() =>
      _BlackBoxAudioStatusStripState();
}

class _BlackBoxAudioStatusStripState
    extends ConsumerState<_BlackBoxAudioStatusStrip>
    with WidgetsBindingObserver {
  bool _micGranted = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkMic();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkMic();
    }
  }

  Future<void> _checkMic() async {
    final perms =
        await ref.read(deviceHardwareServiceProvider).checkRuntimePermissions();
    if (mounted) {
      setState(() {
        _micGranted = perms.microphone;
        _checked = true;
      });
    }
  }

  Future<void> _requestMic() async {
    final granted = await ref
        .read(deviceHardwareServiceProvider)
        .requestMicrophonePermission();
    if (mounted) {
      setState(() {
        _micGranted = granted;
        _checked = true;
      });
    }
  }

  void _showInfoDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        scrollable: true,
        title: const Text('15s Black-Box Audio Clue'),
        content: const Text(
          'ShieldPulse NEVER listens during normal use. Only when an Emergency SOS actually fires (foreground, app closed, or black screen), it records a 15-second ambient clip, encrypts it on-device with AES-256-GCM using your circle key, deletes the temporary file immediately, and uploads unreadable ciphertext so your trusted circle can listen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Close'),
          ),
          if (!_micGranted)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                _requestMic();
              },
              child: const Text('Allow Mic'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final statusColors = context.statusColors;
    final scheme = Theme.of(context).colorScheme;

    final bool activeRecording = widget.isRecording;
    final bool hasCustomMsg =
        widget.statusMessage != null && widget.statusMessage!.trim().isNotEmpty;

    final Color bg;
    final Color fg;
    final IconData icon;
    final String text;

    if (activeRecording) {
      bg = statusColors.emergencyContainer;
      fg = statusColors.emergency;
      icon = Icons.graphic_eq_rounded;
      text = widget.statusMessage ?? 'Recording 15s encrypted audio...';
    } else if (hasCustomMsg) {
      bg = _micGranted
          ? statusColors.safeContainer
          : statusColors.attentionContainer;
      fg = _micGranted ? statusColors.safe : statusColors.attention;
      icon = _micGranted ? Icons.lock_outline_rounded : Icons.mic_off_outlined;
      text = widget.statusMessage!;
    } else if (_micGranted) {
      bg = statusColors.safeContainer;
      fg = statusColors.safe;
      icon = Icons.mic_none_rounded;
      text = '15s E2EE Black-Box Audio ready (triggers on SOS only)';
    } else if (!_checked) {
      bg = scheme.surfaceContainerLow;
      fg = scheme.onSurfaceVariant;
      icon = Icons.mic_none_rounded;
      text = 'Checking microphone readiness...';
    } else {
      bg = statusColors.attentionContainer;
      fg = statusColors.attention;
      icon = Icons.mic_off_outlined;
      text = 'Mic permission off — Turn On for 15s SOS audio';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showInfoDialog(context),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.error_outline_rounded, size: 18, color: fg),
            ),
          ),
          if (_checked && !_micGranted && !activeRecording) ...[
            const SizedBox(width: 4),
            FilledButton.tonal(
              onPressed: _requestMic,
              style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Allow Mic'),
            ),
          ],
        ],
      ),
    );
  }
}
