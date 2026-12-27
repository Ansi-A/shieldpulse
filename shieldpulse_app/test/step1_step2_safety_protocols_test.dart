import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shieldpulse_app/core/theme/app_theme.dart';
import 'package:shieldpulse_app/features/safety/presentation/stealth_mode_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/widgets/stealth_disguise_overlay.dart';

void main() {
  testWidgets('Step 2: Calculator disguise computes arithmetic and exits on long-press =',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container
        .read(stealthModeProvider.notifier)
        .setPreferredStyle(StealthDisguiseStyle.calculator);
    await container.read(stealthModeProvider.notifier).openPreview();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Stack(
              children: [
                Center(child: Text('Underlying App')),
                StealthDisguiseOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(stealthModeProvider).isActive, isTrue);

    // Verify real working calculator math: 7 + 8 = 15
    await tester.tap(find.text('7'));
    await tester.pump();
    await tester.tap(find.text('+'));
    await tester.pump();
    await tester.tap(find.text('8'));
    await tester.pump();
    await tester.tap(find.text('='));
    await tester.pump();
    expect(find.text('15'), findsOneWidget);

    // Long-press '=' exits stealth mode cleanly
    await tester.longPress(find.text('='));
    await tester.pumpAndSettle();
    expect(container.read(stealthModeProvider).isActive, isFalse);
  });

  testWidgets('Step 2: Fake-Off Black Screen preview exits on 5 rapid corner taps',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container
        .read(stealthModeProvider.notifier)
        .setPreferredStyle(StealthDisguiseStyle.fakeOffScreen);
    await container.read(stealthModeProvider.notifier).openPreview();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Stack(
              children: [
                Center(child: Text('Underlying App')),
                StealthDisguiseOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(stealthModeProvider).isActive, isTrue);

    // 5 taps in bottom-left corner exit Fake-Off mode
    final size = tester.getSize(find.byType(Scaffold));
    final corner = Offset(24, size.height - 24);
    for (int i = 0; i < 5; i++) {
      await tester.tapAt(corner);
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
    expect(container.read(stealthModeProvider).isActive, isFalse);
  });
}
