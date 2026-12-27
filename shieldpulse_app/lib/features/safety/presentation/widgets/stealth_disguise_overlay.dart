import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../stealth_mode_controller.dart';

/// Full-screen stealth cover rendered above Quietpane during Covert SOS
/// (or during safe practice preview).
///
/// - **Fake Off Screen:** Pitch-black `#000000` screen that ignores casual taps.
///   Exit via **5 rapid taps** in the bottom-left corner (or long-press bottom-left).
/// - **Calculator Disguise:** Working monochrome calculator.
///   Exit via **long-press `=`** button.
class StealthDisguiseOverlay extends ConsumerStatefulWidget {
  const StealthDisguiseOverlay({super.key});

  @override
  ConsumerState<StealthDisguiseOverlay> createState() =>
      _StealthDisguiseOverlayState();
}

class _StealthDisguiseOverlayState
    extends ConsumerState<StealthDisguiseOverlay> {
  int _secretTapCount = 0;
  DateTime? _lastSecretTapAt;

  // Working calculator state
  String _display = '0';
  double? _accumulator;
  String? _pendingOp;
  bool _resetOnNextDigit = false;

  void _handleFakeOffSecretTap() {
    final now = DateTime.now();
    if (_lastSecretTapAt != null &&
        now.difference(_lastSecretTapAt!).inMilliseconds > 1500) {
      _secretTapCount = 0;
    }
    _lastSecretTapAt = now;
    _secretTapCount += 1;
    if (_secretTapCount >= 5) {
      _secretTapCount = 0;
      ref.read(stealthModeProvider.notifier).exitStealthUi();
    }
  }

  void _onCalcKey(String key) {
    setState(() {
      if (key == 'C') {
        _display = '0';
        _accumulator = null;
        _pendingOp = null;
        _resetOnNextDigit = false;
        return;
      }
      if (key == '⌫') {
        if (_display.length <= 1) {
          _display = '0';
        } else {
          _display = _display.substring(0, _display.length - 1);
        }
        return;
      }
      if (key == '+' || key == '-' || key == '×' || key == '÷') {
        _accumulator = double.tryParse(_display) ?? 0;
        _pendingOp = key;
        _resetOnNextDigit = true;
        return;
      }
      if (key == '=') {
        final current = double.tryParse(_display) ?? 0;
        if (_accumulator != null && _pendingOp != null) {
          final double res = switch (_pendingOp) {
            '+' => _accumulator! + current,
            '-' => _accumulator! - current,
            '×' => _accumulator! * current,
            '÷' => current == 0 ? 0 : _accumulator! / current,
            _ => current,
          };
          _display = res == res.roundToDouble()
              ? res.toInt().toString()
              : res.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
          _accumulator = null;
          _pendingOp = null;
          _resetOnNextDigit = true;
        }
        return;
      }
      if (key == '.' && _display.contains('.') && !_resetOnNextDigit) return;
      if (_resetOnNextDigit || (_display == '0' && key != '.')) {
        _display = key == '.' ? '0.' : key;
        _resetOnNextDigit = false;
      } else if (_display.length < 12) {
        _display = '$_display$key';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final stealth = ref.watch(stealthModeProvider);
    if (!stealth.isActive) return const SizedBox.shrink();

    if (stealth.preferredStyle == StealthDisguiseStyle.fakeOffScreen) {
      return Positioned.fill(
        child: Material(
          color: Colors.black,
          child: Stack(
            children: [
              // Absorb all casual taps silently so screen appears completely off.
              const Positioned.fill(
                child: AbsorbPointer(child: ColoredBox(color: Colors.black)),
              ),
              // Subtle preview hint ONLY when user opened safe practice preview.
              if (stealth.isPreviewOnly)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Fake-Off Preview\nTap bottom-left 5 times (or long-press bottom-left) to exit.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.28),
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              // Invisible secret unlock pad in bottom-left corner
              Positioned(
                left: 0,
                bottom: 0,
                width: 110,
                height: 110,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _handleFakeOffSecretTap,
                  onLongPress: () =>
                      ref.read(stealthModeProvider.notifier).exitStealthUi(),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Working monochrome Calculator Disguise (long-press '=' to exit)
    const keys = [
      ['C', '⌫', '÷', '×'],
      ['7', '8', '9', '-'],
      ['4', '5', '6', '+'],
      ['1', '2', '3', '='],
      ['0', '.'],
    ];

    return Positioned.fill(
      child: Material(
        color: const Color(0xFF0A0A0C),
        child: SafeArea(
          child: Column(
            children: [
              if (stealth.isPreviewOnly)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Calculator Disguise Preview • Long-press "=" to exit',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 12,
                    ),
                  ),
                ),
              Expanded(
                flex: 2,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(24),
                  alignment: Alignment.bottomRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomRight,
                    child: Text(
                      _display,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 56,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  child: Column(
                    children: [
                      for (final row in keys)
                        Expanded(
                          child: Row(
                            children: [
                              for (final label in row)
                                Expanded(
                                  flex: label == '0' ? 2 : 1,
                                  child: Padding(
                                    padding: const EdgeInsets.all(5),
                                    child: GestureDetector(
                                      onLongPress: label == '='
                                          ? () => ref
                                              .read(stealthModeProvider.notifier)
                                              .exitStealthUi()
                                          : null,
                                      child: Material(
                                        color: label == '='
                                            ? Colors.white
                                            : (label == 'C' ||
                                                    label == '⌫' ||
                                                    label == '÷' ||
                                                    label == '×' ||
                                                    label == '-' ||
                                                    label == '+')
                                                ? const Color(0xFF232630)
                                                : const Color(0xFF14161D),
                                        borderRadius: BorderRadius.circular(18),
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          onTap: () => _onCalcKey(label),
                                          child: Center(
                                            child: Text(
                                              label,
                                              style: TextStyle(
                                                color: label == '='
                                                    ? Colors.black
                                                    : Colors.white,
                                                fontSize: 22,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
