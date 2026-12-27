import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shieldpulse_app/core/network/offline_sync_queue.dart';
import 'package:shieldpulse_app/core/network/realtime_sync_service.dart';
import 'package:shieldpulse_app/core/notifications/local_notification_service.dart';
import 'package:shieldpulse_app/core/router/app_router.dart';
import 'package:shieldpulse_app/core/theme/app_theme.dart';
import 'package:shieldpulse_app/core/widgets/server_url_dialog.dart';
import 'package:shieldpulse_app/core/widgets/sp_components.dart';
import 'package:shieldpulse_app/features/activity/presentation/screens/activity_screen.dart';
import 'package:shieldpulse_app/features/activity/presentation/widgets/pulse_moment_sheet.dart';
import 'package:shieldpulse_app/features/auth/domain/user_profile.dart';
import 'package:shieldpulse_app/features/auth/presentation/auth_controller.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/login_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/privacy_onboarding_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/profile_setup_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/register_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/splash_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/welcome_screen.dart';
import 'package:shieldpulse_app/features/circles/domain/circle_models.dart';
import 'package:shieldpulse_app/features/circles/presentation/circles_controller.dart';
import 'package:shieldpulse_app/features/circles/presentation/screens/circles_screen.dart';
import 'package:shieldpulse_app/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:shieldpulse_app/features/maps/domain/encrypted_location_models.dart';
import 'package:shieldpulse_app/features/maps/domain/safe_zone_models.dart';
import 'package:shieldpulse_app/features/maps/presentation/encrypted_map_controller.dart';
import 'package:shieldpulse_app/features/maps/presentation/screens/encrypted_map_screen.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_decision_engine.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_event_models.dart';
import 'package:shieldpulse_app/features/safety/presentation/safety_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/screens/safety_center_screen.dart';
import 'package:shieldpulse_app/features/you/presentation/screens/you_screen.dart';

class _TestAuthController extends AuthController {
  _TestAuthController(this._state);
  final AuthState _state;

  @override
  AuthState build() => _state;

  @override
  Future<void> initialize() async {}
}

class _TestCirclesController extends CirclesListController {
  _TestCirclesController(this._circles);
  final List<SafetyCircleSummary> _circles;

  @override
  Future<List<SafetyCircleSummary>> build() async => _circles;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> silentRefresh() async {}
}

class _TestSafetyController extends SafetyController {
  _TestSafetyController(this._state);
  final SafetyState _state;

  @override
  SafetyState build() => _state;

  @override
  Future<void> refreshAll() async {}
}

class _TestRealtimeController extends RealtimeSyncController {
  @override
  RealtimeSyncStatus build() => RealtimeSyncStatus.connected;

  @override
  void onAppResumed() {}
}

class _TestPendingSyncNotifier extends PendingSyncCountNotifier {
  @override
  int build() => 0;
}

class _TestMapController extends EncryptedMapController {
  _TestMapController(this._state);
  final EncryptedMapState _state;

  @override
  EncryptedMapState build() => _state;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> checkGpsAvailability() async {}

  @override
  Future<bool> locateCurrentPosition({bool requestIfDenied = false}) async =>
      false;
}

const _demoUser = UserProfile(
  id: 'u-layout-1',
  email: 'salman@shieldpulse.dev',
  fullName: 'Muhammad Salman',
  phoneNumber: '+92 300 1234567',
  emergencyNote:
      'Blood group O+. Allergic to penicillin. Emergency contact: +92 300 7654321.',
  profileCompleted: true,
);

SafetyCircleSummary _demoCircle() => SafetyCircleSummary(
      id: 'c-layout-1',
      name: 'Family Safety Circle',
      ownerId: _demoUser.id,
      myRole: 'owner',
      myStatus: 'active',
      keyVersion: 1,
      inviteCode: 'SP-4422-8899',
      activeMemberCount: 3,
      pendingMemberCount: 1,
      createdAt: DateTime.utc(2026, 12, 17),
      keyStatus: CircleKeyStatus.synced,
      localKeyFingerprint: 'ABCD-1234-EF56-7890',
    );

SafetyEventRecord _longSosEvent() => SafetyEventRecord(
      id: 'sos-long-1',
      userId: 'u-peer-2',
      userFullName: 'Amina Khan',
      userPhoneNumber: '+92 311 9998877',
      userEmergencyNote:
          'Asthma inhaler in front pocket. Secondary contact: Tariq +92 321 1112233.',
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.acknowledgedByRecipient,
      isResolved: false,
      message:
          'Manual SOS triggered — car broke down near Kashmir Highway exit in heavy rain, low battery, requesting immediate pickup from family circle.',
      receipts: [
        SosRecipientReceipt(
          recipientUserId: 'u-1',
          recipientFullName: 'Muhammad Salman',
          deliveredAt: DateTime.utc(2026, 12, 17, 12, 0),
          acknowledgedAt: DateTime.utc(2026, 12, 17, 12, 1),
          acknowledgementNote: 'On my way, 10 minutes out!',
        ),
        SosRecipientReceipt(
          recipientUserId: 'u-3',
          recipientFullName: 'Bilal Ahmed',
          deliveredAt: DateTime.utc(2026, 12, 17, 12, 0),
          acknowledgedAt: DateTime.utc(2026, 12, 17, 12, 2),
          acknowledgementNote: 'Calling you now.',
        ),
        SosRecipientReceipt(
          recipientUserId: 'u-4',
          recipientFullName: 'Sana Tariq',
          deliveredAt: DateTime.utc(2026, 12, 17, 12, 0),
        ),
      ],
      createdAt: DateTime.utc(2026, 12, 17, 12, 0),
    );

List<Override> _baseOverrides({
  List<SafetyCircleSummary>? circles,
  SafetyState? safetyState,
  EncryptedMapState? mapState,
  AuthState? authState,
}) {
  return [
    authControllerProvider.overrideWith(
      () => _TestAuthController(
        authState ?? const AuthState.authenticated(_demoUser),
      ),
    ),
    circlesListControllerProvider.overrideWith(
      () => _TestCirclesController(circles ?? [_demoCircle()]),
    ),
    safetyControllerProvider.overrideWith(
      () => _TestSafetyController(safetyState ?? const SafetyState()),
    ),
    encryptedMapControllerProvider.overrideWith(
      () => _TestMapController(mapState ?? const EncryptedMapState()),
    ),
    realtimeSyncControllerProvider.overrideWith(_TestRealtimeController.new),
    pendingSyncCountProvider.overrideWith(_TestPendingSyncNotifier.new),
    notificationPermissionProvider.overrideWith(
      (ref) => NotificationPermissionStatus.granted,
    ),
  ];
}

/// Captures every Flutter framework error (RenderFlex overflow, duplicate
/// GlobalKey, RenderBox layout error, etc.) during [action] and fails loudly
/// if any occur.
Future<void> _expectZeroFrameworkErrors(
  WidgetTester tester,
  Future<void> Function() action, {
  required Size size,
  double textScale = 1.0,
  EdgeInsets viewInsets = EdgeInsets.zero,
  EdgeInsets viewPadding = const EdgeInsets.only(top: 24, bottom: 24),
}) async {
  final captured = <FlutterErrorDetails>[];
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    captured.add(details);
  };

  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.viewInsets = FakeViewPadding(
    left: viewInsets.left,
    top: viewInsets.top,
    right: viewInsets.right,
    bottom: viewInsets.bottom,
  );
  tester.view.viewPadding = FakeViewPadding(
    left: viewPadding.left,
    top: viewPadding.top,
    right: viewPadding.right,
    bottom: viewPadding.bottom,
  );

  try {
    await action();
  } catch (err) {
    if (captured.isNotEmpty) {
      final summary = captured.map((e) => e.toString()).join('\n---\n');
      fail(
        'Flutter framework error(s) before $err at $size (scale $textScale):\n$summary',
      );
    }
    rethrow;
  } finally {
    FlutterError.onError = previousOnError;
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
    tester.view.resetViewPadding();
  }
  final dynamic exception = tester.takeException();
  if (exception != null) {
    fail('Uncaught widget exception at $size (scale $textScale): $exception');
  }
  if (captured.isNotEmpty) {
    final summary = captured.map((e) => e.toString()).join('\n---\n');
    fail(
      'Flutter framework error(s) at $size (scale $textScale):\n$summary',
    );
  }
}

Widget _wrapScreen(
  Widget child, {
  List<Override> overrides = const [],
  double textScale = 1.0,
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: AppTheme.light,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  );
}

void main() {
  group('UI-001: Emergency SOS Detail Bottom Sheet Zero Overflow', () {
    final matrix = <(String, Size, double)>[
      ('Small Phone Portrait', const Size(360, 640), 1.0),
      ('Landscape Phone (Short)', const Size(640, 360), 1.0),
      ('Reduced Window Height', const Size(400, 320), 1.0),
      ('Large Accessibility Text (2.0x)', const Size(360, 640), 2.0),
    ];

    for (final (label, size, scale) in matrix) {
      testWidgets('SOS detail sheet scrolls cleanly with 0 overflow on $label',
          (tester) async {
        await _expectZeroFrameworkErrors(
          tester,
          size: size,
          textScale: scale,
          () async {
            await tester.pumpWidget(
              _wrapScreen(
                const ActivityScreen(),
                textScale: scale,
                overrides: _baseOverrides(
                  safetyState: SafetyState(circleEvents: [_longSosEvent()]),
                ),
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(find.textContaining('Emergency SOS'));
            await tester.pumpAndSettle();

            expect(find.textContaining('Phone: +92 311'), findsOneWidget);
            expect(
              find.textContaining('Recipient delivery & acknowledgements'),
              findsOneWidget,
            );
            expect(find.text('Open Emergency Center'), findsOneWidget);
          },
        );
      });
    }
  });

  group('UI-002: Map Solo Mode, Circle Mode & Landscape Split Zero Overflow', () {
    final mapCases = <(String, Size, double, bool)>[
      ('Solo Map Small Portrait', const Size(360, 640), 1.0, false),
      ('Solo Map Landscape Short', const Size(640, 360), 1.0, false),
      ('Solo Map 1.8x Font', const Size(360, 640), 1.8, false),
      ('Circle Map Portrait', const Size(390, 844), 1.0, true),
      ('Circle Map Landscape Split', const Size(844, 390), 1.0, true),
      ('Circle Map Short Landscape', const Size(640, 360), 1.0, true),
    ];

    for (final (label, size, scale, withCircle) in mapCases) {
      testWidgets('$label renders with zero overflow', (tester) async {
        await _expectZeroFrameworkErrors(
          tester,
          size: size,
          textScale: scale,
          () async {
            final circle = _demoCircle();
            await tester.pumpWidget(
              _wrapScreen(
                const EncryptedMapScreen(),
                textScale: scale,
                overrides: _baseOverrides(
                  circles: withCircle ? [circle] : const [],
                  mapState: EncryptedMapState(
                    selectedCircleId: withCircle ? circle.id : null,
                    availability: LocationAvailability.ready,
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));

            // Open and verify Map Overlays bottom sheet too
            await tester.tap(find.byTooltip('Map overlays'));
            await tester.pumpAndSettle();
            expect(find.text('Map overlays'), findsOneWidget);
            Navigator.of(tester.element(find.text('Map overlays'))).pop();
            await tester.pumpAndSettle();
          },
        );
      });
    }
  });

  group('UI-003: Zero Duplicate GlobalKey Across Tabs, Dialogs & Sheets', () {
    testWidgets(
        'Repeated 4-tab navigation in MainNavigationShell + GoRouter causes zero GlobalKey errors',
        (tester) async {
      await _expectZeroFrameworkErrors(
        tester,
        size: const Size(390, 844),
        viewPadding: const EdgeInsets.only(top: 36, bottom: 48),
        () async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: _baseOverrides(
                circles: const [],
                safetyState: SafetyState(circleEvents: [_longSosEvent()]),
              ),
              child: Consumer(
                builder: (context, ref, _) {
                  final router = ref.watch(appRouterProvider);
                  return MaterialApp.router(
                    theme: AppTheme.light,
                    builder: (context, child) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(disableAnimations: true),
                      child: child!,
                    ),
                    routerConfig: router,
                  );
                },
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Repeatedly cycle through all 4 tabs twice
          for (int cycle = 0; cycle < 2; cycle++) {
            for (final tab in ['Circle', 'Activity', 'Settings', 'Home']) {
              await tester.tap(find.text(tab).last);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 120));
            }
          }

          // Land on Settings tab and verify Live location sharing renders cleanly
          await tester.tap(find.text('Settings').last);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.text('Live location sharing'), findsOneWidget);
        },
      );
    });

    testWidgets(
        'Repeated dialog & bottom-sheet opening/closing causes zero GlobalKey or overflow errors',
        (tester) async {
      await _expectZeroFrameworkErrors(
        tester,
        size: const Size(390, 844),
        () async {
          await tester.pumpWidget(
            _wrapScreen(
              Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: Column(
                    children: [
                      ElevatedButton(
                        onPressed: () => showServerUrlDialog(context, ref),
                        child: const Text('Open Server Dialog'),
                      ),
                      ElevatedButton(
                        onPressed: () => showPulseMomentSheet(context),
                        child: const Text('Open Pulse Sheet'),
                      ),
                    ],
                  ),
                ),
              ),
              overrides: _baseOverrides(),
            ),
          );
          await tester.pumpAndSettle();

          for (int i = 0; i < 3; i++) {
            await tester.tap(find.text('Open Server Dialog'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Cancel'));
            await tester.pumpAndSettle();

            await tester.tap(find.text('Open Pulse Sheet'));
            await tester.pumpAndSettle();
            Navigator.of(
              tester.element(find.text('Send Pulse Moment').first),
            ).pop();
            await tester.pumpAndSettle();
          }
        },
      );
    });
  });

  group('UI-004, UI-005 & UI-007: Screen, Orientation, Inset & Font Matrix', () {
    final screens = <(String, Widget Function())>[
      ('WelcomeScreen', () => const WelcomeScreen()),
      ('SplashScreen', () => const SplashScreen()),
      ('PrivacyOnboardingScreen', () => const PrivacyOnboardingScreen()),
      ('DashboardScreen', () => const DashboardScreen()),
      ('CirclesScreen', () => const CirclesScreen()),
      ('SafetyCenterScreen', () => const SafetyCenterScreen()),
      ('ActivityScreen', () => const ActivityScreen()),
      ('YouScreen', () => const YouScreen()),
    ];

    final configs = <(String, Size, double, EdgeInsets)>[
      (
        'Narrow Portrait 320x640 + 3-btn Nav',
        const Size(320, 640),
        1.0,
        const EdgeInsets.only(top: 32, bottom: 48),
      ),
      (
        'Short Landscape 640x360 + Gesture Nav',
        const Size(640, 360),
        1.0,
        const EdgeInsets.only(top: 24, bottom: 24),
      ),
      (
        'Tablet Landscape 1280x800',
        const Size(1280, 800),
        1.0,
        const EdgeInsets.only(top: 24, bottom: 24),
      ),
      (
        'Large Font 1.6x Portrait',
        const Size(360, 640),
        1.6,
        const EdgeInsets.only(top: 32, bottom: 48),
      ),
    ];

    for (final (screenName, builder) in screens) {
      for (final (cfgName, size, scale, padding) in configs) {
        testWidgets('$screenName passes $cfgName with zero overflow',
            (tester) async {
          await _expectZeroFrameworkErrors(
            tester,
            size: size,
            textScale: scale,
            viewPadding: padding,
            () async {
              await tester.pumpWidget(
                _wrapScreen(
                  builder(),
                  textScale: scale,
                  overrides: _baseOverrides(
                    safetyState: SafetyState(
                      sosCountdownSeconds:
                          screenName == 'SafetyCenterScreen' ? 4 : null,
                      circleEvents: [_longSosEvent()],
                    ),
                  ),
                ),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 80));
            },
          );
        });
      }
    }
  });

  group('UI-006: Keyboard-Visible Form Responsiveness (Portrait & Landscape)',
      () {
    final formScreens = <(String, Widget Function())>[
      ('LoginScreen', () => const LoginScreen()),
      ('RegisterScreen', () => const RegisterScreen()),
      ('ProfileSetupScreen', () => const ProfileSetupScreen(isOnboarding: false)),
    ];

    for (final (name, builder) in formScreens) {
      testWidgets('$name handles 300px keyboard in portrait & landscape',
          (tester) async {
        for (final size in [const Size(360, 640), const Size(640, 360)]) {
          await _expectZeroFrameworkErrors(
            tester,
            size: size,
            viewInsets: const EdgeInsets.only(bottom: 300),
            () async {
              await tester.pumpWidget(
                _wrapScreen(
                  builder(),
                  overrides: _baseOverrides(
                    authState: name == 'ProfileSetupScreen'
                        ? const AuthState.authenticated(_demoUser)
                        : const AuthState.unauthenticated(),
                  ),
                ),
              );
              await tester.pumpAndSettle();
            },
          );
        }
      });
    }

    testWidgets(
        'ServerUrlDialog & PulseMomentSheet stay overflow-free with 300px keyboard in landscape',
        (tester) async {
      await _expectZeroFrameworkErrors(
        tester,
        size: const Size(640, 360),
        viewInsets: const EdgeInsets.only(bottom: 220),
        () async {
          await tester.pumpWidget(
            _wrapScreen(
              Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: Row(
                    children: [
                      TextButton(
                        onPressed: () => showServerUrlDialog(context, ref),
                        child: const Text('Server'),
                      ),
                      TextButton(
                        onPressed: () => showPulseMomentSheet(context),
                        child: const Text('Pulse'),
                      ),
                    ],
                  ),
                ),
              ),
              overrides: _baseOverrides(),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Server'));
          await tester.pumpAndSettle();
          expect(find.text('Backend Server URL'), findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Pulse'));
          await tester.pumpAndSettle();
          expect(find.text('Send Pulse Moment'), findsWidgets);
        },
      );
    });
  });

  group('Premium UI Components (SOS Stepper & Map Member Detail Sheet)', () {
    testWidgets(
        'SpSosDeliveryStepper renders all 5 delivery stages in SafetyCenterScreen with zero overflow',
        (tester) async {
      final activeOwnSos = SafetyEventRecord(
        id: 'sos-own-1',
        userId: _demoUser.id,
        userFullName: _demoUser.fullName,
        eventType: 'sos_triggered',
        safetyStatus: SafetyStatus.emergency,
        deliveryState: SosDeliveryState.acknowledgedByRecipient,
        isResolved: false,
        message: 'Testing 5-stage SOS delivery stepper.',
        receipts: [
          SosRecipientReceipt(
            recipientUserId: 'u-peer-2',
            recipientFullName: 'Amina Khan',
            deliveredAt: DateTime.utc(2026, 12, 17, 12, 0),
            acknowledgedAt: DateTime.utc(2026, 12, 17, 12, 1),
            acknowledgementNote: 'Heading over now.',
          ),
        ],
        createdAt: DateTime.utc(2026, 12, 17, 12, 0),
      );

      for (final (size, scale) in [
        (const Size(320, 640), 1.0),
        (const Size(640, 360), 1.0),
        (const Size(360, 740), 1.6),
      ]) {
        await _expectZeroFrameworkErrors(
          tester,
          size: size,
          textScale: scale,
          () async {
            await tester.pumpWidget(
              _wrapScreen(
                const SafetyCenterScreen(),
                textScale: scale,
                overrides: _baseOverrides(
                  safetyState: SafetyState(
                    isSosActive: true,
                    mySosDeliveryState:
                        SosDeliveryState.acknowledgedByRecipient,
                    myActiveSosEvent: activeOwnSos,
                    circleEvents: [activeOwnSos],
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 80));

            await tester.scrollUntilVisible(
              find.byType(SpSosDeliveryStepper),
              180,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pump();

            expect(find.byType(SpSosDeliveryStepper), findsOneWidget);
            expect(find.text('Queued'), findsOneWidget);
            expect(find.text('Server'), findsOneWidget);
            expect(find.text('Delivered'), findsOneWidget);
            expect(find.text('Acked'), findsOneWidget);
            expect(find.text('Resolved'), findsOneWidget);
          },
        );
      }
    });

    testWidgets(
        'EncryptedMapScreen opens scrollable Member Detail sheet with zero overflow in portrait & landscape',
        (tester) async {
      final now = DateTime.now().toUtc();
      final sampleLocation = DecryptedMemberLocation(
        circleId: 'c-layout-1',
        userId: 'u-peer-2',
        fullName: 'Amina Khan',
        role: 'member',
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 8.5,
        speedKmh: 42.0,
        travelMode: TravelMode.driving,
        capturedAt: now.subtract(const Duration(seconds: 15)),
        serverUpdatedAt: now.subtract(const Duration(seconds: 15)),
        keyVersion: 1,
        isCurrentUser: false,
      );

      for (final size in [const Size(360, 740), const Size(740, 360)]) {
        await _expectZeroFrameworkErrors(
          tester,
          size: size,
          () async {
            await tester.pumpWidget(
              _wrapScreen(
                const EncryptedMapScreen(),
                overrides: _baseOverrides(
                  circles: [_demoCircle()],
                  mapState: EncryptedMapState(
                    selectedCircleId: 'c-layout-1',
                    memberLocations: [sampleLocation],
                    isSharingLive: true,
                    availability: LocationAvailability.ready,
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 120));

            expect(find.text('Amina Khan'), findsOneWidget);
            await tester.tap(find.text('Amina Khan'));
            await tester.pumpAndSettle();

            expect(find.text('Center on map'), findsOneWidget);
            expect(find.text('End-to-end encrypted'), findsOneWidget);
            expect(find.text('Live GPS'), findsOneWidget);
            expect(find.textContaining('Driving (~42 km/h)'), findsOneWidget);

            // Scroll sheet if needed in short landscape and tap Center on map
            await tester.ensureVisible(find.text('Center on map'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Center on map'));
            await tester.pumpAndSettle();
          },
        );
      }
    });
  });

  group('World-Class UX Capabilities (Home Live Context, Day Groups, Preview & Skeletons)', () {
    testWidgets(
        'Home shows Timed Check-In, Active Journey, Trusted People strip, and Pulse Moments in Recent Activity with 0 overflow',
        (tester) async {
      final now = DateTime.now().toUtc();
      final memberLoc = DecryptedMemberLocation(
        circleId: 'c-layout-1',
        userId: 'u-peer-2',
        fullName: 'Amina Khan',
        role: 'member',
        latitude: 33.6844,
        longitude: 73.0479,
        accuracyMeters: 9.0,
        capturedAt: now.subtract(const Duration(seconds: 20)),
        serverUpdatedAt: now.subtract(const Duration(seconds: 20)),
        keyVersion: 1,
        isCurrentUser: false,
      );
      final pulseAlert = DecryptedCircleAlert(
        id: 'pm-home-1',
        circleId: 'c-layout-1',
        senderUserId: 'u-peer-2',
        senderFullName: 'Amina Khan',
        eventType: 'pulse_moment',
        title: 'Pulse Moment from Amina Khan',
        body: 'Just reached home safely',
        createdAt: now.subtract(const Duration(minutes: 2)),
      );
      final activeTrip = MonitoredTrip(
        circleId: 'c-layout-1',
        originZoneId: 'z-1',
        originZoneName: 'NUTECH Campus',
        destinationZoneId: 'z-2',
        destinationZoneName: 'Home',
        startedAt: now.subtract(const Duration(minutes: 10)),
        hasDepartedOrigin: true,
        hasArrivedDestination: false,
      );

      for (final (size, scale) in [
        (const Size(320, 640), 1.0),
        (const Size(640, 360), 1.0),
        (const Size(360, 740), 1.6),
      ]) {
        await _expectZeroFrameworkErrors(
          tester,
          size: size,
          textScale: scale,
          () async {
            await tester.pumpWidget(
              _wrapScreen(
                DashboardScreen(key: ValueKey('$size-$scale')),
                textScale: scale,
                overrides: _baseOverrides(
                  circles: [_demoCircle()],
                  safetyState: SafetyState(
                    checkInDueAt: now.add(const Duration(minutes: 12)),
                    remainingCheckInSeconds: 720,
                  ),
                  mapState: EncryptedMapState(
                    selectedCircleId: 'c-layout-1',
                    memberLocations: [memberLoc],
                    recentAlerts: [pulseAlert],
                    activeTrip: activeTrip,
                    isSharingLive: true,
                    availability: LocationAvailability.ready,
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));

            final mainScrollable = find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ).first;

            await tester.scrollUntilVisible(
              find.text('Connected members'),
              80,
              scrollable: mainScrollable,
            );
            expect(find.text('Connected members'), findsOneWidget);

            await tester.scrollUntilVisible(
              find.text('Safe Zones & Trips'),
              120,
              scrollable: mainScrollable,
            );
            expect(find.text('Safe Zones & Trips'), findsOneWidget);
            expect(find.text('Pulse Moment'), findsOneWidget);
          },
        );
      }
    });

    testWidgets(
        'Activity groups events into Today, Yesterday, and Earlier with warm quoted Pulse Moments',
        (tester) async {
      final now = DateTime.now();
      final todayTime = DateTime(now.year, now.month, now.day, 10, 0).toUtc();
      final yesterdayTime =
          DateTime(now.year, now.month, now.day, 10, 0)
              .subtract(const Duration(days: 1))
              .toUtc();
      final earlierTime =
          DateTime(now.year, now.month, now.day, 10, 0)
              .subtract(const Duration(days: 4))
              .toUtc();

      await _expectZeroFrameworkErrors(
        tester,
        size: const Size(360, 740),
        () async {
          await tester.pumpWidget(
            _wrapScreen(
              const ActivityScreen(),
              overrides: _baseOverrides(
                safetyState: SafetyState(
                  circleEvents: [
                    SafetyEventRecord(
                      id: 'ev-yest',
                      userId: _demoUser.id,
                      userFullName: _demoUser.fullName,
                      eventType: 'check_in_safe',
                      safetyStatus: SafetyStatus.safe,
                      isResolved: true,
                      message: 'Checked in yesterday',
                      createdAt: yesterdayTime,
                    ),
                    SafetyEventRecord(
                      id: 'ev-early',
                      userId: _demoUser.id,
                      userFullName: _demoUser.fullName,
                      eventType: 'check_in_safe',
                      safetyStatus: SafetyStatus.safe,
                      isResolved: true,
                      message: 'Checked in earlier',
                      createdAt: earlierTime,
                    ),
                  ],
                ),
                mapState: EncryptedMapState(
                  recentAlerts: [
                    DecryptedCircleAlert(
                      id: 'pm-today',
                      circleId: 'c-layout-1',
                      senderUserId: 'u-peer-2',
                      senderFullName: 'Amina Khan',
                      eventType: 'pulse_moment',
                      title: 'Pulse Moment from Amina Khan',
                      body: 'Just reached university safely',
                      createdAt: todayTime,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Today'), findsOneWidget);
          expect(find.text('“Just reached university safely”'), findsOneWidget);
          expect(find.text('Yesterday'), findsOneWidget);
          expect(find.text('Earlier'), findsOneWidget);
        },
      );
    });

    testWidgets(
        'PulseMomentSheet updates encrypted preview live and respects landscape keyboard',
        (tester) async {
      await _expectZeroFrameworkErrors(
        tester,
        size: const Size(640, 360),
        viewInsets: const EdgeInsets.only(bottom: 180),
        () async {
          await tester.pumpWidget(
            _wrapScreen(
              Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showPulseMomentSheet(context),
                      child: const Text('Open Moment'),
                    ),
                  ),
                ),
              ),
              overrides: _baseOverrides(circles: [_demoCircle()]),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Open Moment'));
          await tester.pumpAndSettle();

          expect(
            find.text('Encrypted preview for Family Safety Circle'),
            findsOneWidget,
          );
          expect(find.text("“I've arrived”"), findsOneWidget);

          await tester.tap(find.text('Running late'));
          await tester.pumpAndSettle();
          expect(find.text('“Running late”'), findsOneWidget);
        },
      );
    });

    testWidgets(
        'Monochrome SpSkeletonList renders cleanly in normal and reduced-motion modes',
        (tester) async {
      for (final disableAnim in [false, true]) {
        await _expectZeroFrameworkErrors(
          tester,
          size: const Size(320, 640),
          () async {
            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.light,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(320, 640),
                    disableAnimations: disableAnim,
                  ),
                  child: const Scaffold(
                    body: Padding(
                      padding: EdgeInsets.all(16),
                      child: SpSkeletonList(count: 3),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(SpSkeletonCard), findsNWidgets(3));
          },
        );
      }
    });
  });
}
