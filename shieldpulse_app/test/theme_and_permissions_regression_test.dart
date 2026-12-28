import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shieldpulse_app/core/hardware/device_hardware_service.dart';
import 'package:shieldpulse_app/core/network/realtime_sync_service.dart';
import 'package:shieldpulse_app/core/notifications/local_notification_service.dart';
import 'package:shieldpulse_app/core/preferences/app_preferences.dart';
import 'package:shieldpulse_app/core/theme/app_theme.dart';
import 'package:shieldpulse_app/features/auth/domain/user_profile.dart';
import 'package:shieldpulse_app/features/auth/presentation/auth_controller.dart';
import 'package:shieldpulse_app/features/circles/domain/circle_models.dart';
import 'package:shieldpulse_app/features/circles/presentation/circles_controller.dart';
import 'package:shieldpulse_app/features/maps/domain/encrypted_location_models.dart';
import 'package:shieldpulse_app/features/maps/presentation/encrypted_map_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/safety_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/screens/safety_center_screen.dart';
import 'package:shieldpulse_app/features/you/presentation/screens/you_screen.dart';
import 'package:shieldpulse_app/features/you/presentation/widgets/permissions_readiness_card.dart';

class _FakeAuthController extends AuthController {
  @override
  AuthState build() => AuthState(
        status: AuthStatus.authenticated,
        user: UserProfile(
          id: 'u1',
          email: 'test@quietpane.local',
          fullName: 'Muhammad',
          isActive: true,
          profileCompleted: true,
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      );

  @override
  Future<void> initialize() async {}
}

class _FakeCirclesController extends CirclesListController {
  @override
  Future<List<SafetyCircleSummary>> build() async => const [];

  @override
  Future<void> refresh() async {}

  @override
  Future<void> silentRefresh() async {}
}

class _FakeSafetyController extends SafetyController {
  @override
  SafetyState build() => const SafetyState();

  @override
  Future<void> refreshAll() async {}
}

class _FakeRealtimeController extends RealtimeSyncController {
  @override
  RealtimeSyncStatus build() => RealtimeSyncStatus.connected;

  @override
  void onAppResumed() {}
}

class _FakeMapController extends EncryptedMapController {
  @override
  EncryptedMapState build() => const EncryptedMapState(
        availability: LocationAvailability.ready,
      );

  @override
  Future<void> initialize() async {}
}

class _FakeHardwareService extends DeviceHardwareService {
  _FakeHardwareService({
    this.microphone = false,
  });

  final bool microphone;

  @override
  Future<NativeHardwarePermissions> checkRuntimePermissions() async {
    return NativeHardwarePermissions(
      accessibility: true,
      microphone: microphone,
      sms: false,
    );
  }

  @override
  Future<bool> isAccessibilityTriggerEnabled() async => true;

  @override
  Future<bool> requestSmsPermission() async => true;

  @override
  Future<bool> requestMicrophonePermission() async => true;

  @override
  Future<List<DetectedSimInfo>> getAvailableSims() async => const [
        DetectedSimInfo(
          slotIndex: 0,
          displayName: 'Jazz',
          carrierName: 'Jazz',
        ),
        DetectedSimInfo(
          slotIndex: 1,
          displayName: 'Zong',
          carrierName: 'Zong',
        ),
      ];

  @override
  Future<void> syncOfflineSmsConfig({
    required bool enabled,
    required List<String> phoneNumbers,
    required int simSlot,
    String? userFullName,
  }) async {}

  @override
  Future<void> syncAudioCircleKeys(String keysJson) async {}
}

class _FakePrefsController extends AppPreferencesController {
  _FakePrefsController({this.initialTheme = ThemeMode.dark});
  final ThemeMode initialTheme;

  @override
  AppPreferencesState build() => AppPreferencesState(themeMode: initialTheme);

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
  }

  @override
  Future<void> setOfflineSmsFallbackEnabled(bool enabled) async {
    state = state.copyWith(offlineSmsFallbackEnabled: enabled);
  }

  @override
  Future<void> setOfflineSmsNumber(String number) async {
    await addOfflineSmsNumber(number);
  }

  @override
  Future<void> addOfflineSmsNumber(String number) async {
    final trimmed = number.trim();
    if (trimmed.isEmpty || state.offlineSmsNumbers.contains(trimmed)) return;
    state = state.copyWith(
      offlineSmsNumbers: [...state.offlineSmsNumbers, trimmed],
    );
  }

  @override
  Future<void> removeOfflineSmsNumber(String number) async {
    state = state.copyWith(
      offlineSmsNumbers: state.offlineSmsNumbers
          .where((n) => n != number)
          .toList(growable: false),
    );
  }

  @override
  Future<void> setOfflineSmsSimSlot(int slot) async {
    state = state.copyWith(offlineSmsSimSlot: slot);
  }
}

List<Override> _baseOverrides({
  ThemeMode initialTheme = ThemeMode.dark,
  bool microphone = false,
}) =>
    [
      authControllerProvider.overrideWith(_FakeAuthController.new),
      circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
      safetyControllerProvider.overrideWith(_FakeSafetyController.new),
      realtimeSyncControllerProvider.overrideWith(_FakeRealtimeController.new),
      encryptedMapControllerProvider.overrideWith(_FakeMapController.new),
      notificationPermissionProvider.overrideWith(
        (ref) => NotificationPermissionStatus.granted,
      ),
      deviceHardwareServiceProvider.overrideWith(
        (ref) => _FakeHardwareService(microphone: microphone),
      ),
      appPreferencesProvider.overrideWith(
        () => _FakePrefsController(initialTheme: initialTheme),
      ),
    ];

void main() {
  testWidgets(
      'YouScreen switches Dark -> Light -> Dark -> System with zero ink renderer GlobalKey errors',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    addTearDown(() => FlutterError.onError = prevOnError);

    final container = ProviderContainer(
      overrides: _baseOverrides(initialTheme: ThemeMode.dark),
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            final prefs = ref.watch(appPreferencesProvider);
            return MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: prefs.themeMode,
              home: const YouScreen(),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Ensure Preferences / Appearance SegmentedButton is visible and tap Light -> Dark -> System
    final lightSegment = find.text('Light');
    await tester.scrollUntilVisible(lightSegment, 200);
    await tester.pumpAndSettle();

    await tester.tap(lightSegment);
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    await tester.tap(find.text('Dark'));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    await tester.tap(find.text('System'));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    // Open Advanced & Diagnostics to exercise TextButton.icon('Preview cover') during theme transition too
    await tester.scrollUntilVisible(find.text('Advanced & Diagnostics'), 200);
    await tester.tap(find.text('Advanced & Diagnostics'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Preview cover'), 200);
    await tester.ensureVisible(find.text('Preview cover'));
    await tester.pumpAndSettle();
    container.read(appPreferencesProvider.notifier).setThemeMode(ThemeMode.light);
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    FlutterError.onError = prevOnError;
    // Confirm duplicate permission rows removed and Quietpane branding updated
    expect(find.text('Location permission'), findsNothing);
    expect(find.text('Notification alerts'), findsNothing);
    expect(find.text('Enable Screen-Off Trigger'), findsNothing);

    expect(
      errors,
      isEmpty,
      reason: errors.map((e) => e.exceptionAsString()).join('\n---\n'),
    );
  });

  testWidgets(
      'PermissionsReadinessCard info dialogs open cleanly for Microphone and Screen-Off Hardware SOS',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _baseOverrides(microphone: false),
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: PermissionsReadinessCard(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Screen-Off Hardware SOS'), findsOneWidget);
    expect(find.text('Microphone (Black-Box Audio)'), findsOneWidget);
    expect(find.text('Camera (QR Circle Scanner)'), findsOneWidget);

    final infoIcons = find.byIcon(Icons.error_outline_rounded);
    expect(infoIcons, findsNWidgets(7));

    // Tap Screen-Off Hardware SOS info icon
    await tester.tap(infoIcons.at(0));
    await tester.pumpAndSettle();
    expect(find.text('Why ShieldPulse needs this'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Tap Microphone info icon
    await tester.tap(infoIcons.at(3));
    await tester.pumpAndSettle();
    expect(find.textContaining('15-second ambient audio clip'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'YouScreen Offline SMS number dialog saves and closes without TextEditingController disposal errors',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };

    try {
      final container = ProviderContainer(
        overrides: _baseOverrides(initialTheme: ThemeMode.dark),
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: ThemeMode.dark,
            home: const YouScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unified No-Internet Cellular Backup lives directly in Settings (no duplicate in Advanced)
      final listView = find.byType(ListView);
      await tester.scrollUntilVisible(
        find.text('No-Internet Cellular Backup'),
        300,
        scrollable: find.descendant(
          of: listView,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.text('No-Internet Cellular Backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No-Internet Cellular Backup'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Add number'),
        150,
        scrollable: find.descendant(
          of: listView,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.text('Add number'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add number'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '+923001234567');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // Add a second emergency number
      await tester.ensureVisible(find.text('Add number'));
      await tester.tap(find.text('Add number'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '+923339876543');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(
        container.read(appPreferencesProvider).offlineSmsNumbers,
        ['+923001234567', '+923339876543'],
      );
      expect(find.text('+923001234567'), findsOneWidget);
      expect(find.text('+923339876543'), findsOneWidget);

      // Verify removing one number works cleanly
      await tester.tap(find.byTooltip('Remove +923001234567'));
      await tester.pumpAndSettle();
      expect(
        container.read(appPreferencesProvider).offlineSmsNumbers,
        ['+923339876543'],
      );

      // Verify live SIM detection carrier labels default to SIM 2 (slot 1) and switch cleanly
      expect(container.read(appPreferencesProvider).offlineSmsSimSlot, 1);
      expect(find.text('SIM 1 · Jazz'), findsOneWidget);
      expect(find.text('SIM 2 · Zong'), findsOneWidget);
      expect(find.text('Auto'), findsOneWidget);
      await tester.ensureVisible(find.text('SIM 1 · Jazz'));
      await tester.tap(find.text('SIM 1 · Jazz'));
      await tester.pumpAndSettle();
      expect(container.read(appPreferencesProvider).offlineSmsSimSlot, 0);
      await tester.tap(find.text('SIM 2 · Zong'));
      await tester.pumpAndSettle();
      expect(container.read(appPreferencesProvider).offlineSmsSimSlot, 1);
    } finally {
      FlutterError.onError = prevOnError;
    }
    expect(
      errors,
      isEmpty,
      reason: errors.map((e) => e.exceptionAsString()).join('\n---\n'),
    );
  });

  testWidgets(
      'SafetyCenterScreen renders Black-Box Audio status strip cleanly in both Dark and Light themes',
      (tester) async {
    for (final mode in [ThemeMode.dark, ThemeMode.light]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(initialTheme: mode, microphone: false),
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            home: const SafetyCenterScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Mic permission off — Turn On for 15s SOS audio'),
        findsOneWidget,
      );
      expect(find.text('Allow Mic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
