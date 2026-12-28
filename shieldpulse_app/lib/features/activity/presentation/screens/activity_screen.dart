import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/offline_sync_queue.dart';
import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../maps/domain/safe_zone_models.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/domain/safety_event_models.dart';
import '../../../safety/presentation/safety_controller.dart';
import '../../../safety/presentation/widgets/encrypted_audio_clue_card.dart';
import '../widgets/pulse_moment_sheet.dart';

enum ActivityFilter {
  all('All'),
  checkIns('Check-ins'),
  journeys('Journeys'),
  places('Places'),
  emergencies('Emergencies'),
  pulseMoments('Pulse Moments');

  const ActivityFilter(this.label);
  final String label;
}

class _ActivityEntry {
  const _ActivityEntry({
    required this.id,
    required this.category,
    required this.title,
    required this.subtitle,
    required this.authorName,
    required this.createdAt,
    required this.icon,
    required this.tone,
    this.deliveryBadge,
    this.isEncrypted = false,
    this.safetyEvent,
  });

  final String id;
  final ActivityFilter category;
  final String title;
  final String subtitle;
  final String authorName;
  final DateTime createdAt;
  final IconData icon;
  final SpTone tone;
  final String? deliveryBadge;
  final bool isEncrypted;
  final SafetyEventRecord? safetyEvent;
}

/// Primary Activity Timeline tab (Spec §19).
///
/// Unifies check-ins, journeys, safe-zone places, emergencies, and Pulse Moments
/// without cluttering the feed with raw GPS pings.
class ActivityScreen extends ConsumerStatefulWidget {
  const ActivityScreen({super.key});

  @override
  ConsumerState<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends ConsumerState<ActivityScreen> {
  ActivityFilter _filter = ActivityFilter.all;

  List<_ActivityEntry> _buildTimeline(
    List<SafetyEventRecord> circleEvents,
    List<DecryptedCircleAlert> recentAlerts,
  ) {
    final items = <_ActivityEntry>[];

    for (final ev in circleEvents) {
      final (cat, title, icon, tone) = switch (ev.eventType) {
        'sos_triggered' => (
            ActivityFilter.emergencies,
            'Emergency SOS',
            Icons.sos_rounded,
            SpTone.emergency,
          ),
        'device_shutdown_gasp' => (
            ActivityFilter.emergencies,
            'Forced Power-Off SOS',
            Icons.power_settings_new_rounded,
            SpTone.emergency,
          ),
        'deadman_forced_poweroff' => (
            ActivityFilter.emergencies,
            'Dead-Man Switch Alert',
            Icons.warning_amber_rounded,
            SpTone.emergency,
          ),
        'deadman_battery_loss' => (
            ActivityFilter.emergencies,
            'Emergency Battery Loss',
            Icons.battery_alert_rounded,
            SpTone.emergency,
          ),
        'sos_resolved' => (
            ActivityFilter.emergencies,
            'Emergency resolved',
            Icons.check_circle_outline_rounded,
            SpTone.safe,
          ),
        'check_in_overdue' => (
            ActivityFilter.checkIns,
            'Check-in overdue',
            Icons.schedule_outlined,
            SpTone.attention,
          ),
        'check_in_started' => (
            ActivityFilter.checkIns,
            'Timed check-in started',
            Icons.timer_outlined,
            SpTone.neutral,
          ),
        _ => (
            ActivityFilter.checkIns,
            'Safety check-in',
            Icons.verified_user_outlined,
            SpTone.safe,
          ),
      };

      items.add(
        _ActivityEntry(
          id: 'safety:${ev.id}',
          category: cat,
          title: '$title • ${ev.userFullName}',
          subtitle: ev.message ?? 'Confirmed safety update',
          authorName: ev.userFullName,
          createdAt: ev.createdAt,
          icon: icon,
          tone: tone,
          deliveryBadge: ev.isEmergencyEvent
              ? ev.deliveryState.shortLabel
              : null,
          safetyEvent: ev,
        ),
      );
    }

    for (final DecryptedCircleAlert alert in recentAlerts) {
      final (cat, icon, tone) = switch (alert.eventType) {
        'pulse_moment' => (
            ActivityFilter.pulseMoments,
            Icons.chat_bubble_outline_rounded,
            SpTone.neutral,
          ),
        'trip_started' ||
        'trip_start' ||
        'trip_departed' ||
        'trip_arrived' ||
        'driving_started' =>
          (
            ActivityFilter.journeys,
            Icons.route_outlined,
            alert.eventType == 'trip_arrived' ? SpTone.safe : SpTone.neutral,
          ),
        'zone_exited' || 'zone_exit' || 'zone_entered' || 'zone_enter' => (
            ActivityFilter.places,
            Icons.place_outlined,
            (alert.eventType == 'zone_exited' || alert.eventType == 'zone_exit')
                ? SpTone.attention
                : SpTone.safe,
          ),
        _ => (
            ActivityFilter.places,
            Icons.notifications_none_rounded,
            SpTone.neutral,
          ),
      };

      items.add(
        _ActivityEntry(
          id: 'alert:${alert.id}',
          category: cat,
          title: alert.title,
          subtitle: alert.body,
          authorName: alert.senderFullName,
          createdAt: alert.createdAt,
          icon: icon,
          tone: tone,
          isEncrypted: true,
        ),
      );
    }

    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    if (_filter == ActivityFilter.all) {
      return items;
    }
    return items.where((item) => item.category == _filter).toList(growable: false);
  }

  void _showEntryDetail(BuildContext context, _ActivityEntry entry) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final localTime = entry.createdAt.toLocal();
        final timeLabel =
            '${localTime.year}-${localTime.month.toString().padLeft(2, '0')}-${localTime.day.toString().padLeft(2, '0')} '
            '${localTime.hour.toString().padLeft(2, '0')}:${localTime.minute.toString().padLeft(2, '0')}';
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.88;
        final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
        final safetyEvent = entry.safetyEvent;

        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SpSheetHeader(
                    title: entry.title,
                    subtitle:
                        '${entry.authorName} • ${formatRelativeTime(entry.createdAt)}',
                  ),
                  const SizedBox(height: 16),
                  SpSurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.subtitle,
                          style: Theme.of(sheetContext).textTheme.bodyLarge,
                        ),
                        if (safetyEvent != null &&
                            safetyEvent.userPhoneNumber != null &&
                            safetyEvent.userPhoneNumber!.trim().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Phone: ${safetyEvent.userPhoneNumber}',
                            style: Theme.of(sheetContext).textTheme.bodyMedium,
                          ),
                        ],
                        if (safetyEvent != null &&
                            safetyEvent.userEmergencyNote != null &&
                            safetyEvent.userEmergencyNote!
                                .trim()
                                .isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Emergency note: ${safetyEvent.userEmergencyNote}',
                            style: Theme.of(sheetContext).textTheme.bodyMedium,
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            SpStatusPill(
                              label: entry.category.label,
                              icon: entry.icon,
                              tone: entry.tone,
                            ),
                            if (entry.isEncrypted)
                              const SpStatusPill(
                                label: 'End-to-end encrypted',
                                icon: Icons.lock_outline_rounded,
                                tone: SpTone.neutral,
                              ),
                            if (entry.deliveryBadge != null)
                              SpStatusPill(
                                label: entry.deliveryBadge!,
                                icon: Icons.done_all_rounded,
                                tone: entry.tone,
                              ),
                          ],
                        ),
                        if (safetyEvent != null &&
                            safetyEvent.receipts.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Divider(height: 1),
                          const SizedBox(height: 10),
                          Text(
                            'Recipient delivery & acknowledgements',
                            style: Theme.of(sheetContext).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 6),
                          for (final receipt in safetyEvent.receipts)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '${receipt.recipientFullName}: '
                                '${receipt.isAcknowledged ? 'Acknowledged' : 'Delivered'}'
                                '${receipt.acknowledgementNote != null && receipt.acknowledgementNote!.isNotEmpty ? ' — ${receipt.acknowledgementNote}' : ''}',
                                style:
                                    Theme.of(sheetContext).textTheme.bodySmall,
                              ),
                            ),
                        ],
                        if (safetyEvent != null &&
                            safetyEvent.eventType == 'sos_triggered' &&
                            !safetyEvent.id.startsWith('offline-'))
                          EncryptedAudioClueCard(sosEventId: safetyEvent.id),
                        const SizedBox(height: 12),
                        Text(
                          'Recorded: $timeLabel',
                          style: Theme.of(sheetContext).textTheme.bodySmall,
                        ),
                        if (safetyEvent != null &&
                            safetyEvent.eventType == 'sos_triggered') ...[
                          const SizedBox(height: 4),
                          Text(
                            'SOS ID: #${safetyEvent.id.substring(0, safetyEvent.id.length.clamp(0, 8))} • ${safetyEvent.isResolved ? 'Resolved' : 'Active'}',
                            style: Theme.of(sheetContext)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontFamily: 'monospace'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (safetyEvent != null &&
                      safetyEvent.isActiveSos &&
                      safetyEvent.isEmergencyEvent) ...[
                    Builder(
                      builder: (btnCtx) {
                        final currentUserId =
                            ref.read(authControllerProvider).user?.id;
                        final isMine = safetyEvent.userId == currentUserId ||
                            safetyEvent.userId == 'local';
                        if (isMine) {
                          return FilledButton.icon(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              ref
                                  .read(safetyControllerProvider.notifier)
                                  .resolveSosById(safetyEvent.id);
                            },
                            icon:
                                const Icon(Icons.check_circle_outline_rounded),
                            label: const Text('Resolve This SOS'),
                          );
                        }
                        return FilledButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            ref
                                .read(safetyControllerProvider.notifier)
                                .acknowledgePeerSos(safetyEvent.id);
                          },
                          icon: const Icon(Icons.verified_outlined),
                          label: const Text('Acknowledge SOS'),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (entry.category == ActivityFilter.emergencies)
                    OutlinedButton(
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        context.push('/safety');
                      },
                      child: const Text('Open Emergency Center'),
                    )
                  else
                    OutlinedButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      child: const Text('Done'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _dayGroupLabel(DateTime timestamp) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final local = timestamp.toLocal();
    final eventDay = DateTime(local.year, local.month, local.day);
    final diffDays = today.difference(eventDay).inDays;
    if (diffDays <= 0) return 'Today';
    if (diffDays == 1) return 'Yesterday';
    return 'Earlier';
  }

  List<(String, List<_ActivityEntry>)> _groupByDay(List<_ActivityEntry> list) {
    final groups = <String, List<_ActivityEntry>>{};
    for (final entry in list) {
      final label = _dayGroupLabel(entry.createdAt);
      groups.putIfAbsent(label, () => []).add(entry);
    }
    const order = ['Today', 'Yesterday', 'Earlier'];
    return [
      for (final key in order)
        if (groups.containsKey(key)) (key, groups[key]!),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (circleEvents, isSafetyBusy) = ref.watch(
      safetyControllerProvider.select((s) => (s.circleEvents, s.isBusy)),
    );
    final recentAlerts = ref.watch(
      encryptedMapControllerProvider.select((s) => s.recentAlerts),
    );
    final syncStatus = ref.watch(realtimeSyncControllerProvider);
    final pendingCount = ref.watch(pendingSyncCountProvider);
    final entries = _buildTimeline(circleEvents, recentAlerts);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity'),
        actions: [
          TextButton.icon(
            onPressed: () => showPulseMomentSheet(context),
            icon: const Icon(Icons.add_comment_outlined, size: 18),
            label: const Text('Moment'),
          ),
          IconButton(
            onPressed: () {
              ref.read(safetyControllerProvider.notifier).refreshAll();
              ref
                  .read(encryptedMapControllerProvider.notifier)
                  .refreshZonesAndAlerts();
            },
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh activity',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            ref.read(safetyControllerProvider.notifier).refreshAll(),
            ref
                .read(encryptedMapControllerProvider.notifier)
                .refreshZonesAndAlerts(),
          ]);
        },
        child: ListView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(480),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            if (syncStatus == RealtimeSyncStatus.disconnected) ...[
              const SpBanner(
                icon: Icons.cloud_off_outlined,
                title: 'Offline — showing synced events',
                subtitle:
                    'New events will sync automatically when your connection returns.',
                tone: SpTone.offline,
              ),
              const SizedBox(height: 12),
            ],
            if (pendingCount > 0) ...[
              SpBanner(
                icon: Icons.cloud_upload_outlined,
                title:
                    '$pendingCount ${pendingCount == 1 ? 'event' : 'events'} queued locally',
                subtitle: 'Waiting for server confirmation.',
                tone: SpTone.attention,
                actionLabel: 'Sync',
                onAction: () async {
                  await ref
                      .read(offlineSyncQueueProvider)
                      .flushQueue(ignoreBackoff: true);
                  await Future.wait([
                    ref.read(safetyControllerProvider.notifier).refreshAll(),
                    ref
                        .read(encryptedMapControllerProvider.notifier)
                        .refreshZonesAndAlerts(),
                  ]);
                },
              ),
              const SizedBox(height: 12),
            ],
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: ActivityFilter.values.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final filter = ActivityFilter.values[index];
                  return ChoiceChip(
                    label: Text(filter.label),
                    selected: _filter == filter,
                    checkmarkColor: Theme.of(context).colorScheme.surface,
                    onSelected: (_) {
                      SpHaptics.selection();
                      setState(() => _filter = filter);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            if (isSafetyBusy && entries.isEmpty)
              const SpSkeletonList(count: 3)
            else if (entries.isEmpty)
              SpEmptyState(
                icon: Icons.timeline_outlined,
                title: _filter == ActivityFilter.all
                    ? 'No activity yet'
                    : 'No ${_filter.label.toLowerCase()} yet',
                description:
                    'Check-ins, journeys, safe-zone alerts, Pulse Moments, and emergency events appear here. Individual GPS pings are intentionally excluded.',
                actionLabel: 'Send Pulse Moment',
                onAction: () {
                  SpHaptics.light();
                  showPulseMomentSheet(context);
                },
              )
            else
              for (final group in _groupByDay(entries)) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 8, top: 4),
                  child: Text(
                    group.$1,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                SpSurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (int i = 0; i < group.$2.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        Builder(
                          builder: (context) {
                            final item = group.$2[i];
                            final isMoment =
                                item.category == ActivityFilter.pulseMoments;
                            return ListTile(
                              key: ValueKey(item.id),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              leading: SpAvatar(
                                name: item.authorName,
                                radius: 20,
                                statusTone: item.tone == SpTone.neutral
                                    ? null
                                    : item.tone,
                              ),
                              title: Text(
                                isMoment ? item.authorName : item.title,
                                style: Theme.of(context).textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 3),
                                  if (isMoment)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '“${item.subtitle}”',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurface,
                                            ),
                                      ),
                                    )
                                  else
                                    Text(
                                      item.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        formatRelativeTime(item.createdAt),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                      if (isMoment)
                                        Text(
                                          'Pulse Moment',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      if (item.isEncrypted)
                                        Icon(
                                          Icons.lock_outline_rounded,
                                          size: 12,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      if (item.deliveryBadge != null)
                                        Text(
                                          item.deliveryBadge!,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () {
                                SpHaptics.selection();
                                _showEntryDetail(context, item);
                              },
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
          ],
        ),
      ),
    );
  }
}
