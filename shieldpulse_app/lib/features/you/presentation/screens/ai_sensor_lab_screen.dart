import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../maps/domain/ml/on_device_ml_bundle.dart';
import '../../../safety/domain/impact_detector_pipeline.dart';
import '../../../safety/presentation/widgets/impact_check_modal.dart';

/// True while the user is inside the Settings -> AI Sensor Lab screen.
///
/// While open, `MainNavigationShell` suppresses the live SOS modal so the user
/// can freely test falls, shakes, and drops without risking real SOS alerts.
final isImpactSensorLabOpenProvider = StateProvider<bool>((ref) => false);

class _LabImpactRecord {
  const _LabImpactRecord({
    required this.timestamp,
    required this.evaluation,
    required this.rawFeatures,
    required this.inferenceMicros,
  });

  final DateTime timestamp;
  final ImpactEvaluationResult evaluation;
  final List<double> rawFeatures;
  final int inferenceMicros;

  double get freefallMs => rawFeatures.length > 6 ? rawFeatures[6] : 0.0;
  double get postStillnessStd => rawFeatures.length > 7 ? rawFeatures[7] : 0.0;
  double get postMeanG => rawFeatures.length > 8 ? rawFeatures[8] : 1.0;
  double get peakGyroRadS => rawFeatures.length > 9 ? rawFeatures[9] : 0.0;
}

class _LiveTelemetryState {
  const _LiveTelemetryState({
    required this.liveG,
    required this.sessionPeakG,
    required this.liveGyro,
    required this.liveTiltDeg,
    required this.inFreefallNow,
    required this.aboveGateNow,
    required this.writeIndex,
  });

  final double liveG;
  final double sessionPeakG;
  final double liveGyro;
  final double liveTiltDeg;
  final bool inFreefallNow;
  final bool aboveGateNow;
  final int writeIndex;
}

/// Live on-device IMU oscilloscope & LightGBM Fall/Crash accuracy monitor.
class AiSensorLabScreen extends ConsumerStatefulWidget {
  const AiSensorLabScreen({super.key});

  @override
  ConsumerState<AiSensorLabScreen> createState() => _AiSensorLabScreenState();
}

class _AiSensorLabScreenState extends ConsumerState<AiSensorLabScreen> {
  static const int _maxGraphPoints = 110;
  static const _pipeline = ImpactDetectorPipeline();
  static const Color _detectedGreen = Color(0xFF22C55E);
  static const Color _liveCyan = Color(0xFF38BDF8);
  static const Color _gateAmber = Color(0xFFF59E0B);

  // Fixed-size O(1) ring buffer (zero list allocations per 25 Hz frame).
  final Float64List _gRing = Float64List(_maxGraphPoints);
  int _ringWriteIdx = 0;
  late final ValueNotifier<_LiveTelemetryState> _telemetryNotifier;
  StreamSubscription<DeviceHardwareEvent>? _sub;
  Timer? _bannerResetTimer;

  bool _isStreaming = true;
  double _sessionPeakG = 1.0;

  _LabImpactRecord? _latestRecord;
  bool _showDetectedOverlay = false;
  bool _showRejectedOverlay = false;
  final List<_LabImpactRecord> _history = [];

  @override
  void initState() {
    super.initState();
    _gRing.fillRange(0, _maxGraphPoints, 1.0);
    _telemetryNotifier = ValueNotifier<_LiveTelemetryState>(
      const _LiveTelemetryState(
        liveG: 1.0,
        sessionPeakG: 1.0,
        liveGyro: 0.0,
        liveTiltDeg: 0.0,
        inFreefallNow: false,
        aboveGateNow: false,
        writeIndex: 0,
      ),
    );
    Future.microtask(_startLab);
  }

  Future<void> _startLab() async {
    if (!mounted) return;
    ref.read(isImpactSensorLabOpenProvider.notifier).state = true;
    final hw = ref.read(deviceHardwareServiceProvider);
    await hw.setImpactTelemetryEnabled(true);
    _sub?.cancel();
    _sub = hw.hardwareEvents().listen(_onHardwareEvent);
  }

  void _onHardwareEvent(DeviceHardwareEvent event) {
    if (!mounted || !_isStreaming) return;
    if (event.type == 'impact_telemetry') {
      final g = (event.aMagG ?? 1.0).clamp(0.0, 16.0);
      final gyro = (event.gyroRadS ?? 0.0).clamp(0.0, 30.0);
      final tilt = (event.tiltDeg ?? 0.0).clamp(0.0, 180.0);
      if (g > _sessionPeakG) _sessionPeakG = g;
      _gRing[_ringWriteIdx] = g;
      _ringWriteIdx = (_ringWriteIdx + 1) % _maxGraphPoints;
      _telemetryNotifier.value = _LiveTelemetryState(
        liveG: g,
        sessionPeakG: _sessionPeakG,
        liveGyro: gyro,
        liveTiltDeg: tilt,
        inFreefallNow: g < 0.45,
        aboveGateNow: g >= 2.8,
        writeIndex: _ringWriteIdx,
      );
    } else if (event.type == 'impact_candidate' &&
        event.impactFeatures != null) {
      _evaluateCandidate(event.impactFeatures!);
    }
  }

  void _evaluateCandidate(List<double> rawFeatures) {
    final model =
        ref.read(onDeviceMlBundleProvider).valueOrNull?.impactDetectorModel;
    final sw = Stopwatch()..start();
    final evaluation = _pipeline.evaluateFeatures(rawFeatures, model: model);
    sw.stop();

    final record = _LabImpactRecord(
      timestamp: DateTime.now(),
      evaluation: evaluation,
      rawFeatures: rawFeatures,
      inferenceMicros: sw.elapsedMicroseconds,
    );

    _bannerResetTimer?.cancel();
    if (evaluation.isImpactDetected) {
      HapticFeedback.heavyImpact();
      unawaited(
        ref.read(deviceHardwareServiceProvider).vibrateImpactPulse(
              durationMs: 380,
            ),
      );
    } else {
      HapticFeedback.selectionClick();
    }

    setState(() {
      _latestRecord = record;
      _history.insert(0, record);
      if (_history.length > 15) {
        _history.removeLast();
      }
      _showDetectedOverlay = evaluation.isImpactDetected;
      _showRejectedOverlay = !evaluation.isImpactDetected;
    });

    _bannerResetTimer = Timer(
      Duration(seconds: evaluation.isImpactDetected ? 5 : 3),
      () {
        if (!mounted) return;
        setState(() {
          _showDetectedOverlay = false;
          _showRejectedOverlay = false;
        });
      },
    );
  }

  Future<void> _toggleStream() async {
    SpHaptics.selection();
    final next = !_isStreaming;
    setState(() => _isStreaming = next);
    await ref.read(deviceHardwareServiceProvider).setImpactTelemetryEnabled(next);
  }

  void _clearSession() {
    SpHaptics.selection();
    _bannerResetTimer?.cancel();
    final cur = _telemetryNotifier.value;
    _sessionPeakG = cur.liveG;
    _telemetryNotifier.value = _LiveTelemetryState(
      liveG: cur.liveG,
      sessionPeakG: _sessionPeakG,
      liveGyro: cur.liveGyro,
      liveTiltDeg: cur.liveTiltDeg,
      inFreefallNow: cur.inFreefallNow,
      aboveGateNow: cur.aboveGateNow,
      writeIndex: cur.writeIndex,
    );
    setState(() {
      _latestRecord = null;
      _history.clear();
      _showDetectedOverlay = false;
      _showRejectedOverlay = false;
    });
  }

  Future<void> _previewCountdownModal() async {
    SpHaptics.selection();
    final sample = _latestRecord?.evaluation ??
        const ImpactEvaluationResult(
          isImpactDetected: true,
          probability: 0.994,
          threshold: 0.636,
          usedMlModel: true,
          peakAccG: 5.4,
          freefallDurationMs: 210.0,
          orientationChangeDeg: 88.0,
          gpsSpeedDropKmh: 0.0,
          reasonLabel: 'Fall / impact detected (Lab preview)',
        );
    await showImpactCheckModal(context, result: sample);
  }

  @override
  void dispose() {
    _bannerResetTimer?.cancel();
    _sub?.cancel();
    _telemetryNotifier.dispose();
    final hardware = ref.read(deviceHardwareServiceProvider);
    final labOpenNotifier = ref.read(isImpactSensorLabOpenProvider.notifier);
    unawaited(hardware.setImpactTelemetryEnabled(false));
    Future.microtask(() => labOpenNotifier.state = false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mlBundle = ref.watch(onDeviceMlBundleProvider).valueOrNull;
    final impactModel = mlBundle?.impactDetectorModel;
    final thresholdPct = ((impactModel?.threshold ?? 0.636) * 100);

    final detectedCount =
        _history.where((r) => r.evaluation.isImpactDetected).length;
    final rejectedCount = _history.length - detectedCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Sensor Lab'),
        actions: [
          IconButton(
            tooltip: _isStreaming ? 'Pause sensor stream' : 'Resume stream',
            onPressed: _toggleStream,
            icon: Icon(
              _isStreaming
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Reset metrics & log',
            onPressed: _clearSession,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // Model Integrity & Safe Test Mode Banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF101318)
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: (mlBundle?.isReady == true
                        ? _detectedGreen
                        : scheme.outline)
                    .withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _detectedGreen.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _detectedGreen.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            mlBundle?.isReady == true
                                ? Icons.verified_rounded
                                : Icons.memory_rounded,
                            size: 13,
                            color: _detectedGreen,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            mlBundle?.isReady == true
                                ? 'SHA-256 VERIFIED'
                                : 'ON-DEVICE AI',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: _detectedGreen,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _liveCyan.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'SAFE TEST MODE',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: _liveCyan,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'impact_detector_v1 · 90 LightGBM Trees · 14 IMU Features',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Gate ≥ 2.8g → AI threshold ≥ ${thresholdPct.toStringAsFixed(1)}%. Testing here will NOT send real SOS alerts to your circles.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Live Oscilloscope + 4 Metric Tiles isolated in ValueListenableBuilder + RepaintBoundary
          ValueListenableBuilder<_LiveTelemetryState>(
            valueListenable: _telemetryNotifier,
            builder: (context, tel, _) {
              final graphAccent = _showDetectedOverlay
                  ? _detectedGreen
                  : (tel.aboveGateNow ? _gateAmber : _liveCyan);
              return Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A0D12),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: _showDetectedOverlay
                            ? _detectedGreen
                            : (_showRejectedOverlay
                                ? _gateAmber.withValues(alpha: 0.75)
                                : Colors.white.withValues(alpha: 0.12)),
                        width: _showDetectedOverlay ? 2.2 : 1.2,
                      ),
                      boxShadow: _showDetectedOverlay
                          ? [
                              BoxShadow(
                                color: _detectedGreen.withValues(alpha: 0.35),
                                blurRadius: 24,
                                spreadRadius: 1,
                              ),
                            ]
                          : const [],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color:
                                        _isStreaming ? graphAccent : Colors.grey,
                                    boxShadow: _isStreaming
                                        ? [
                                            BoxShadow(
                                              color: graphAccent.withValues(
                                                alpha: 0.7,
                                              ),
                                              blurRadius: 8,
                                            ),
                                          ]
                                        : const [],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _isStreaming
                                      ? 'LIVE 50Hz IMU STREAM'
                                      : 'STREAM PAUSED',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                                const Spacer(),
                                if (tel.inFreefallNow)
                                  const _ScopePill(
                                    label: 'FREEFALL',
                                    color: _liveCyan,
                                  )
                                else if (tel.aboveGateNow)
                                  const _ScopePill(
                                    label: '≥ 2.8g GATE',
                                    color: _gateAmber,
                                  )
                                else
                                  Text(
                                    '${tel.liveG.toStringAsFixed(2)} g',
                                    style: TextStyle(
                                      color: graphAccent,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          SizedBox(
                            height: 196,
                            width: double.infinity,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      painter: _GForceOscilloscopePainter(
                                        ring: _gRing,
                                        writeIndex: tel.writeIndex,
                                        lineColor: graphAccent,
                                        isDetectedGlow: _showDetectedOverlay,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity:
                                          _showDetectedOverlay ? 1.0 : 0.0,
                                      duration:
                                          const Duration(milliseconds: 220),
                                      child: Container(
                                        color: _detectedGreen.withValues(
                                          alpha: 0.16,
                                        ),
                                        alignment: Alignment.center,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 12,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xEE052E16),
                                            borderRadius:
                                                BorderRadius.circular(16),
                                            border: Border.all(
                                              color: _detectedGreen,
                                              width: 1.6,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: _detectedGreen
                                                    .withValues(alpha: 0.45),
                                                blurRadius: 18,
                                              ),
                                            ],
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.check_circle_rounded,
                                                    color: _detectedGreen,
                                                    size: 20,
                                                  ),
                                                  SizedBox(width: 8),
                                                  Text(
                                                    'CRASH / FALL DETECTED',
                                                    style: TextStyle(
                                                      color: _detectedGreen,
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      letterSpacing: 0.9,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              if (_latestRecord != null) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  '${_latestRecord!.evaluation.confidencePercent}% AI confidence · ${_latestRecord!.evaluation.peakAccG.toStringAsFixed(1)}g peak · ${_latestRecord!.evaluation.orientationChangeDeg.round()}° tilt',
                                                  style: const TextStyle(
                                                    color: Color(0xFFDCFCE7),
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_showRejectedOverlay &&
                                    !_showDetectedOverlay &&
                                    _latestRecord != null)
                                  Positioned(
                                    top: 10,
                                    left: 14,
                                    right: 14,
                                    child: Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xDD1C1917),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(
                                            color: _gateAmber.withValues(
                                              alpha: 0.7,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          'SHOCK IGNORED (HARMLESS) · ${(_latestRecord!.evaluation.probability * 100).toStringAsFixed(2)}% AI',
                                          style: const TextStyle(
                                            color: Color(0xFFFDE68A),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.4,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            color: Colors.white.withValues(alpha: 0.03),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _LegendDot(
                                  color: _gateAmber,
                                  label: '2.8g Trigger Gate',
                                ),
                                _LegendDot(
                                  color: Colors.white38,
                                  label: '1.0g Gravity',
                                ),
                                _LegendDot(
                                  color: _liveCyan,
                                  label: '<0.45g Freefall',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _LiveMetricTile(
                          label: 'LIVE G',
                          value: '${tel.liveG.toStringAsFixed(2)}g',
                          accent:
                              _showDetectedOverlay ? _detectedGreen : _liveCyan,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LiveMetricTile(
                          label: 'PEAK G',
                          value: '${tel.sessionPeakG.toStringAsFixed(2)}g',
                          accent: tel.sessionPeakG >= 2.8
                              ? _gateAmber
                              : scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LiveMetricTile(
                          label: 'GYRO',
                          value: '${tel.liveGyro.toStringAsFixed(1)} r/s',
                          accent: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LiveMetricTile(
                          label: 'TILT',
                          value: '${tel.liveTiltDeg.round()}°',
                          accent: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 16),

          // Latest AI Decision & Physics Breakdown Card
          _AiDecisionBreakdownCard(
            record: _latestRecord,
            threshold: impactModel?.threshold ?? 0.636,
            detectedGreen: _detectedGreen,
          ),

          const SizedBox(height: 16),

          // Session Accuracy Summary + Quick Actions
          SpSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Session Accuracy Log',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const Spacer(),
                    _CountBadge(
                      label: '$detectedCount Detected',
                      color: _detectedGreen,
                    ),
                    const SizedBox(width: 6),
                    _CountBadge(
                      label: '$rejectedCount Ignored',
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_history.isEmpty)
                  Text(
                    'Waiting for any shock ≥ 2.8g… Try a desk slam (should be ignored) or a bed drop + 2s stillness (should light up GREEN).',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  )
                else
                  ..._history.take(10).map(
                        (item) => _HistoryRow(
                          record: item,
                          detectedGreen: _detectedGreen,
                        ),
                      ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _previewCountdownModal,
                        icon: const Icon(Icons.vibration_rounded, size: 18),
                        label: const Text('Preview Alert Modal'),
                      ),
                    ),
                    if (_history.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _clearSession,
                        child: const Text('Clear'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AiDecisionBreakdownCard extends StatelessWidget {
  const _AiDecisionBreakdownCard({
    required this.record,
    required this.threshold,
    required this.detectedGreen,
  });

  final _LabImpactRecord? record;
  final double threshold;
  final Color detectedGreen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rec = record;
    final prob = rec?.evaluation.probability ?? 0.0;
    final detected = rec?.evaluation.isImpactDetected ?? false;
    final barColor = detected ? detectedGreen : scheme.primary;

    return SpSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                detected
                    ? Icons.check_circle_rounded
                    : Icons.psychology_alt_rounded,
                size: 20,
                color: detected ? detectedGreen : scheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                'Latest AI Evaluation',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const Spacer(),
              if (rec != null)
                Text(
                  '${(rec.inferenceMicros / 1000.0).toStringAsFixed(2)} ms',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // Probability Bar with Threshold Marker
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                rec == null
                    ? 'No shock ≥ 2.8g yet'
                    : (detected
                        ? 'CRASH / FALL DETECTED'
                        : 'HARMLESS SHOCK — IGNORED'),
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: rec == null
                          ? scheme.onSurfaceVariant
                          : (detected ? detectedGreen : scheme.onSurface),
                      fontWeight: FontWeight.w800,
                    ),
              ),
              Text(
                '${(prob * 100).toStringAsFixed(2)}%',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: detected ? detectedGreen : scheme.onSurface,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final thresholdX = (width * threshold).clamp(0.0, width - 2);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    height: 10,
                    width: width,
                    decoration: BoxDecoration(
                      color: scheme.outline.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 280),
                    height: 10,
                    width: width * prob.clamp(0.0, 1.0),
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Positioned(
                    left: thresholdX,
                    top: -3,
                    child: Container(
                      width: 2,
                      height: 16,
                      color: detectedGreen,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          Text(
            'Decision threshold: ${(threshold * 100).toStringAsFixed(1)}% (green marker)',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),

          if (rec != null) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FeatureChip(
                  label: 'Peak',
                  value: '${rec.evaluation.peakAccG.toStringAsFixed(2)}g',
                ),
                _FeatureChip(
                  label: 'Freefall',
                  value: '${rec.freefallMs.round()} ms',
                ),
                _FeatureChip(
                  label: 'Tilt Δ',
                  value: '${rec.evaluation.orientationChangeDeg.round()}°',
                ),
                _FeatureChip(
                  label: 'Post-Stillness',
                  value: '${rec.postStillnessStd.toStringAsFixed(3)}g',
                ),
                _FeatureChip(
                  label: 'Post-Mean',
                  value: '${rec.postMeanG.toStringAsFixed(2)}g',
                ),
                _FeatureChip(
                  label: 'Peak Gyro',
                  value: '${rec.peakGyroRadS.toStringAsFixed(1)} r/s',
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _GForceOscilloscopePainter extends CustomPainter {
  const _GForceOscilloscopePainter({
    required this.ring,
    required this.writeIndex,
    required this.lineColor,
    required this.isDetectedGlow,
  });

  final Float64List ring;
  final int writeIndex;
  final Color lineColor;
  final bool isDetectedGlow;

  static const double _maxG = 8.0;

  double _yForG(double g, double height) {
    final normalized = (g / _maxG).clamp(0.0, 1.0);
    return height - (normalized * (height - 16)) - 8;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Freefall zone (< 0.45g) subtle cyan band
    final yFreefall = _yForG(0.45, h);
    final freefallRect = Rect.fromLTRB(0, yFreefall, w, h);
    canvas.drawRect(
      freefallRect,
      Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.08),
    );

    // 2. Horizontal gridlines
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (final g in const [1.0, 4.0, 6.0]) {
      final y = _yForG(g, h);
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }

    // 3. 2.8g trigger gate dashed amber line
    final yGate = _yForG(2.8, h);
    final gatePaint = Paint()
      ..color = const Color(0xFFF59E0B).withValues(alpha: 0.65)
      ..strokeWidth = 1.2;
    const dashW = 6.0;
    const gapW = 5.0;
    double x = 0;
    while (x < w) {
      canvas.drawLine(
        Offset(x, yGate),
        Offset(math.min(x + dashW, w), yGate),
        gatePaint,
      );
      x += dashW + gapW;
    }

    final n = ring.length;
    if (n < 2) return;

    // 4. Waveform path + gradient fill directly from O(1) circular ring buffer
    final path = Path();
    final fillPath = Path();
    final stepX = w / (n - 1);

    for (var i = 0; i < n; i++) {
      final px = i * stepX;
      final sample = ring[(writeIndex + i) % n];
      final py = _yForG(sample, h);
      if (i == 0) {
        path.moveTo(px, py);
        fillPath.moveTo(px, h);
        fillPath.lineTo(px, py);
      } else {
        path.lineTo(px, py);
        fillPath.lineTo(px, py);
      }
    }
    fillPath.lineTo(w, h);
    fillPath.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lineColor.withValues(alpha: isDetectedGlow ? 0.34 : 0.24),
          lineColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(fillPath, fillPaint);

    // Glow stroke
    final glowPaint = Paint()
      ..color = lineColor.withValues(alpha: 0.35)
      ..strokeWidth = 5.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, glowPaint);

    // Crisp foreground stroke
    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    // Live cursor dot at latest sample
    final lastSample = ring[(writeIndex + n - 1) % n];
    final lastY = _yForG(lastSample, h);
    canvas.drawCircle(
      Offset(w - 2, lastY),
      4.2,
      Paint()..color = lineColor,
    );
  }

  @override
  bool shouldRepaint(covariant _GForceOscilloscopePainter oldDelegate) =>
      oldDelegate.writeIndex != writeIndex ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.isDetectedGlow != isDetectedGlow;
}

class _LiveMetricTile extends StatelessWidget {
  const _LiveMetricTile({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.22)),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.2)),
      ),
      child: RichText(
        text: TextSpan(
          style: Theme.of(context).textTheme.labelSmall,
          children: [
            TextSpan(
              text: '$label ',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                color: scheme.onSurface,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.record,
    required this.detectedGreen,
  });

  final _LabImpactRecord record;
  final Color detectedGreen;

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final detected = record.evaluation.isImpactDetected;
    final badgeColor = detected ? detectedGreen : scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            detected ? Icons.check_circle_rounded : Icons.shield_outlined,
            size: 18,
            color: badgeColor,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${record.evaluation.peakAccG.toStringAsFixed(1)}g · ${record.freefallMs.round()}ms ff · ${record.evaluation.orientationChangeDeg.round()}° tilt · std ${record.postStillnessStd.toStringAsFixed(2)}g',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                Text(
                  _formatTime(record.timestamp),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
            ),
            child: Text(
              detected
                  ? 'DETECTED ${record.evaluation.confidencePercent}%'
                  : 'IGNORED ${(record.evaluation.probability * 100).toStringAsFixed(1)}%',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: badgeColor,
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopePill extends StatelessWidget {
  const _ScopePill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 10,
            ),
      ),
    );
  }
}
