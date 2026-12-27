import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/impact_detector_pipeline.dart';

/// Opens a 15-second vibrating "Impact Detected — Are you okay?" check-in modal.
///
/// Returns `true` if the user taps **"Send SOS Now"** or does not cancel before
/// the 15-second timer expires; returns `false` if the user taps **"I'm Okay"**.
///
/// Human-in-the-loop guarantee: on-device AI NEVER dispatches SOS silently.
Future<bool> showImpactCheckModal(
  BuildContext context, {
  required ImpactEvaluationResult result,
  int countdownSeconds = 15,
}) async {
  final shouldSendSos = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.78),
    builder: (dialogContext) => _ImpactCheckDialog(
      result: result,
      countdownSeconds: countdownSeconds,
    ),
  );
  return shouldSendSos == true;
}

class _ImpactCheckDialog extends StatefulWidget {
  const _ImpactCheckDialog({
    required this.result,
    required this.countdownSeconds,
  });

  final ImpactEvaluationResult result;
  final int countdownSeconds;

  @override
  State<_ImpactCheckDialog> createState() => _ImpactCheckDialogState();
}

class _ImpactCheckDialogState extends State<_ImpactCheckDialog>
    with SingleTickerProviderStateMixin {
  late int _secondsRemaining;
  late final AnimationController _ringController;
  Timer? _tickTimer;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _secondsRemaining = widget.countdownSeconds.clamp(1, 60);
    _ringController = AnimationController(
      vsync: this,
      duration: Duration(seconds: _secondsRemaining),
    )..forward();

    _pulseVibration(durationMs: 450);
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _completed) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        _finish(sendSos: true);
      } else {
        setState(() => _secondsRemaining -= 1);
        _pulseVibration(durationMs: 320);
      }
    });
  }

  void _pulseVibration({int durationMs = 320}) {
    HapticFeedback.heavyImpact();
    unawaited(
      DeviceHardwareService().vibrateImpactPulse(durationMs: durationMs),
    );
  }

  void _finish({required bool sendSos}) {
    if (_completed || !mounted) return;
    _completed = true;
    _tickTimer?.cancel();
    Navigator.of(context).pop(sendSos);
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _ringController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: isDark ? const Color(0xFF111114) : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: AppColors.statusEmergency.withValues(alpha: 0.55),
            width: 1.4,
          ),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.statusEmergency.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: AppColors.statusEmergency.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.sensors_rounded,
                      size: 14,
                      color: AppColors.statusEmergency,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'ON-DEVICE IMPACT AI',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: AppColors.statusEmergency,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: 112,
                height: 112,
                child: AnimatedBuilder(
                  animation: _ringController,
                  builder: (context, child) {
                    return CustomPaint(
                      painter: _CountdownRingPainter(
                        progress: 1.0 - _ringController.value,
                        trackColor: scheme.outline.withValues(alpha: 0.35),
                        activeColor: AppColors.statusEmergency,
                      ),
                      child: child,
                    );
                  },
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$_secondsRemaining',
                          style: Theme.of(context)
                              .textTheme
                              .displaySmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppColors.statusEmergency,
                                height: 1.0,
                              ),
                        ),
                        Text(
                          'sec',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Are you okay?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                '${widget.result.reasonLabel}. Sending Emergency SOS to your trusted circles if you do not cancel.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  _MetricChip(
                    label:
                        '${widget.result.peakAccG.toStringAsFixed(1)}g peak',
                  ),
                  _MetricChip(
                    label:
                        '${widget.result.orientationChangeDeg.round()}° tilt',
                  ),
                  _MetricChip(
                    label: '${widget.result.confidencePercent}% confidence',
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: scheme.onSurface,
                    foregroundColor: scheme.surface,
                  ),
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    _finish(sendSos: false);
                  },
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: const Text("I'm Okay — Cancel"),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: AppColors.statusEmergency,
                    side: BorderSide(
                      color: AppColors.statusEmergency.withValues(alpha: 0.6),
                    ),
                  ),
                  onPressed: () {
                    HapticFeedback.heavyImpact();
                    _finish(sendSos: true);
                  },
                  icon: const Icon(Icons.sos_rounded),
                  label: const Text('Send SOS Now'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  const _CountdownRingPainter({
    required this.progress,
    required this.trackColor,
    required this.activeColor,
  });

  final double progress;
  final Color trackColor;
  final Color activeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 5;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(center, radius, trackPaint);

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.activeColor != activeColor;
}
