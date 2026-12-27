import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../crypto/circle_key_exchange.dart';
import '../network/realtime_sync_service.dart';
import '../theme/app_colors.dart';
import '../../features/auth/presentation/auth_controller.dart';
import '../../features/circles/domain/circle_models.dart';
import '../../features/circles/presentation/circles_controller.dart';
import 'sp_components.dart';

/// Precision vector ShieldPulse logo:
/// rounded matte-black squircle, two-tone white/silver split shield,
/// bold black ECG heartbeat pulse waveform cutting across the center.
class ShieldPulseLogo extends StatelessWidget {
  const ShieldPulseLogo({
    super.key,
    this.size = 40,
    this.showWordmark = false,
    this.showTagline = false,
    this.onTap,
  });

  final double size;
  final bool showWordmark;
  final bool showTagline;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Widget mark = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ShieldPulseMarkPainter(
          pulseProgress: null,
          showBorder: true,
        ),
      ),
    );

    if (onTap != null) {
      mark = Semantics(
        button: true,
        label: 'ShieldPulse security status',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              SpHaptics.light();
              onTap!();
            },
            borderRadius: BorderRadius.circular(size * 0.28),
            child: mark,
          ),
        ),
      );
    }

    if (!showWordmark && !showTagline) {
      return mark;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        if (showWordmark) ...[
          const SizedBox(height: 14),
          Text(
            'ShieldPulse',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  letterSpacing: -0.6,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
        if (showTagline) ...[
          const SizedBox(height: 4),
          Text(
            'ZERO-KNOWLEDGE PERSONAL SAFETY',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  letterSpacing: 2.0,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ],
    );
  }
}

/// Custom animated ShieldPulse ECG loader replacing generic CircularProgressIndicator.
///
/// Sweeps a crisp pulse highlight left-to-right across the heartbeat waveform
/// inside the two-tone split shield. Automatically renders static when
/// `MediaQuery.disableAnimationsOf(context)` is true (reduced motion / tests).
class ShieldPulseLoader extends StatefulWidget {
  const ShieldPulseLoader({
    super.key,
    this.size = 44,
    this.label,
    this.showBackground = true,
  });

  final double size;
  final String? label;
  final bool showBackground;

  @override
  State<ShieldPulseLoader> createState() => _ShieldPulseLoaderState();
}

class _ShieldPulseLoaderState extends State<ShieldPulseLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
      _controller.value = 0.45;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mark = AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: CustomPaint(
            painter: _ShieldPulseMarkPainter(
              pulseProgress: _controller.value,
              showBorder: widget.showBackground,
              showSquircle: widget.showBackground,
            ),
          ),
        );
      },
    );

    if (widget.label == null) return mark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(height: 12),
        Text(
          widget.label!,
          style: Theme.of(context).textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _ShieldPulseMarkPainter extends CustomPainter {
  _ShieldPulseMarkPainter({
    required this.pulseProgress,
    this.showBorder = true,
    this.showSquircle = true,
  });

  final double? pulseProgress;
  final bool showBorder;
  final bool showSquircle;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final scale = s / 256.0;
    canvas.save();
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    canvas.scale(scale);

    // 1. Matte black rounded squircle base with hairline border
    if (showSquircle) {
      final rect = RRect.fromRectAndRadius(
        const Rect.fromLTWH(8, 8, 240, 240),
        const Radius.circular(56),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = const Color(0xFF0E0F12),
      );
      if (showBorder) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = const Color(0xFF2B2D35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      }
    }

    // 2. Two-tone split shield: crisp white left half, muted silver right half
    final leftShield = Path()
      ..moveTo(128, 46)
      ..lineTo(66, 70)
      ..lineTo(66, 128)
      ..cubicTo(66, 168, 92, 200, 128, 214)
      ..close();
    final rightShield = Path()
      ..moveTo(128, 46)
      ..lineTo(190, 70)
      ..lineTo(190, 128)
      ..cubicTo(190, 168, 164, 200, 128, 214)
      ..close();

    canvas.drawPath(leftShield, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawPath(rightShield, Paint()..color = const Color(0xFFC2C6CE));

    // 3. Bold black ECG heartbeat waveform cutting through center
    final pulsePath = Path()
      ..moveTo(74, 132)
      ..lineTo(100, 132)
      ..lineTo(113, 102)
      ..lineTo(128, 158)
      ..lineTo(142, 118)
      ..lineTo(153, 132)
      ..lineTo(182, 132);

    if (pulseProgress == null) {
      canvas.drawPath(
        pulsePath,
        Paint()
          ..color = const Color(0xFF0A0A0D)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 11.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    } else {
      // Base track at subtle charcoal opacity + sweeping bold black ECG pulse
      canvas.drawPath(
        pulsePath,
        Paint()
          ..color = const Color(0x400A0A0D)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 11.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      final metrics = pulsePath.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final metric = metrics.first;
        final totalLen = metric.length;
        final head = (pulseProgress! * (totalLen + totalLen * 0.45)) - totalLen * 0.15;
        final segLen = totalLen * 0.55;
        final start = (head - segLen).clamp(0.0, totalLen);
        final end = head.clamp(0.0, totalLen);
        if (end > start) {
          final active = metric.extractPath(start, end);
          canvas.drawPath(
            active,
            Paint()
              ..color = const Color(0xFF0A0A0D)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 12.5
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ShieldPulseMarkPainter oldDelegate) =>
      oldDelegate.pulseProgress != pulseProgress ||
      oldDelegate.showBorder != showBorder ||
      oldDelegate.showSquircle != showSquircle;
}

/// Sleek modal bottom sheet shown when tapping the single ShieldPulse logo.
Future<void> showShieldPulseAboutSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF0E0F13)
        : AppColors.white,
    builder: (sheetCtx) {
      return const _ShieldPulseAboutContent();
    },
  );
}

class _ShieldPulseAboutContent extends ConsumerWidget {
  const _ShieldPulseAboutContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncStatus = ref.watch(realtimeSyncControllerProvider);
    final user = ref.watch(authControllerProvider).user;
    final circles = ref.watch(circlesListControllerProvider).valueOrNull ?? const [];
    final syncedCount = circles
        .where((c) => c.isActive && c.keyStatus == CircleKeyStatus.synced)
        .length;
    final scheme = Theme.of(context).colorScheme;

    final (pillLabel, pillTone, pillIcon) = switch (syncStatus) {
      RealtimeSyncStatus.connected => (
          'AES-256-GCM • Blind Relay Connected',
          SpTone.safe,
          Icons.verified_user_outlined,
        ),
      RealtimeSyncStatus.connecting => (
          'AES-256-GCM • Reconnecting',
          SpTone.attention,
          Icons.sync_rounded,
        ),
      RealtimeSyncStatus.disconnected => (
          'AES-256-GCM • Offline Local Queue',
          SpTone.offline,
          Icons.cloud_off_rounded,
        ),
    };

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        8,
        24,
        MediaQuery.viewPaddingOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ShieldPulseLoader(size: 76),
          const SizedBox(height: 16),
          Text(
            'ShieldPulse',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            'Zero-Knowledge Personal Safety',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          SpStatusPill(
            label: pillLabel,
            icon: pillIcon,
            tone: pillTone,
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'End-to-end encrypted blind relay',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Live GPS, Safe Zones, and 15s SOS audio clues are encrypted on-device before leaving your phone. $syncedCount circle key${syncedCount == 1 ? '' : 's'} synced locally.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (user != null) ...[
                  const SizedBox(height: 10),
                  FutureBuilder<DeviceIdentityKeyPair>(
                    future: ref
                        .read(circleKeyExchangeProvider)
                        .ensureIdentityKeyPair(user.id),
                    builder: (context, snap) {
                      final fp = snap.data?.fingerprint ?? 'Generating...';
                      return Text(
                        'X25519 ID: $fp',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                            ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
    );
  }
}
