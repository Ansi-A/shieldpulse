import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shieldpulse_app/features/safety/domain/impact_detector_pipeline.dart';
import 'package:shieldpulse_app/features/safety/presentation/widgets/impact_check_modal.dart';

void main() {
  const sampleResult = ImpactEvaluationResult(
    probability: 0.992,
    threshold: 0.65,
    isImpactDetected: true,
    peakAccG: 4.8,
    freefallDurationMs: 150.0,
    orientationChangeDeg: 74.0,
    gpsSpeedDropKmh: 0.0,
    reasonLabel: 'Possible Hard Fall Detected',
    usedMlModel: true,
  );

  testWidgets('tapping I\'m Okay cancels impact SOS modal cleanly',
      (tester) async {
    bool? modalOutcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  modalOutcome = await showImpactCheckModal(
                    context,
                    result: sampleResult,
                    countdownSeconds: 5,
                  );
                },
                child: const Text('Trigger Impact'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Trigger Impact'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Are you okay?'), findsOneWidget);
    expect(find.text('4.8g peak'), findsOneWidget);

    await tester.tap(find.text("I'm Okay — Cancel"));
    await tester.pumpAndSettle();

    expect(modalOutcome, isFalse);
  });

  testWidgets('countdown expiry confirms SOS when uncancelled', (tester) async {
    bool? modalOutcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  modalOutcome = await showImpactCheckModal(
                    context,
                    result: sampleResult,
                    countdownSeconds: 3,
                  );
                },
                child: const Text('Trigger Impact'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Trigger Impact'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(modalOutcome, isTrue);
  });
}
