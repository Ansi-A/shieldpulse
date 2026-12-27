import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../safety_controller.dart';

/// Shows a sleek matte-dark 3-second SOS countdown modal with an animated
/// circular ring, per-second haptic ticks, Cancel button, and Send Now action.
///
/// Always fires a brand-new independent SOS event with its own unique `sos_id`
/// if the timer completes — cancelling before 0 sends zero alerts.
Future<bool?> showSosCountdownModal(
  BuildContext context,
  WidgetRef ref, {
  String? note,
}) {
  HapticFeedback.heavyImpact();
  return showModalBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    backgroundColor: const Color(0xFF0E0F13),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      side: BorderSide(color: Color(0xFF282A32), width: 1),
    ),
    builder: (sheetCtx) => _SosCountdownSheet(note: note),
  );
}

class _SosCountdownSheet extends ConsumerStatefulWidget {
  const _SosCountdownSheet({this.note});

  final String? note;

  @override
  ConsumerState<_SosCountdownSheet> createState() => _SosCountdownSheetState();
}

class _SosCountdownSheetState extends ConsumerState<_SosCountdownSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int _lastTickSecond = 3;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )
      ..addListener(_handleTick)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_completed) {
          _fireSosNow();
        }
      });
    _controller.forward();
  }

  void _handleTick() {
    final remaining = (3 - (_controller.value * 3)).ceil().clamp(1, 3);
    if (remaining != _lastTickSecond) {
      _lastTickSecond = remaining;
      HapticFeedback.mediumImpact();
      if (mounted) setState(() {});
    }
  }

  void _fireSosNow() {
    if (_completed) return;
    _completed = true;
    _controller.stop();
    HapticFeedback.heavyImpact();
    unawaited(
      ref.read(safetyControllerProvider.notifier).confirmSosNow(
            noteOverride: widget.note,
          ),
    );
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  void _cancel() {
    if (_completed) return;
    _completed = true;
    _controller.stop();
    SpHaptics.selection();
    if (mounted) {
      Navigator.of(context).pop(false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = (3 - (_controller.value * 3)).ceil().clamp(0, 3);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 24, 24, bottomInset + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Sending Emergency SOS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Notifies your trusted circle with live GPS & 15s encrypted audio.',
            style: TextStyle(
              color: Color(0xFF9BA1AE),
              fontSize: 13.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 26),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return SizedBox(
                width: 144,
                height: 144,
                child: CustomPaint(
                  painter: _CountdownRingPainter(progress: _controller.value),
                  child: Center(
                    child: Text(
                      remaining > 0 ? '$remaining' : '0',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 52,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1.5,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _cancel,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0A0A0D),
                minimumSize: const Size.fromHeight(52),
              ),
              child: const Text('Cancel SOS'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _fireSosNow,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.statusEmergency,
                side: BorderSide(
                  color: AppColors.statusEmergency.withValues(alpha: 0.55),
                ),
                minimumSize: const Size.fromHeight(48),
              ),
              child: const Text('Send Immediately'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  _CountdownRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 12) / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );

    final sweep = (1.0 - progress).clamp(0.0, 1.0) * 2 * math.pi;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..color = AppColors.statusEmergency
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
