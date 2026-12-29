import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shieldpulse_app/core/network/offline_sync_queue.dart';
import 'package:shieldpulse_app/core/network/realtime_sync_service.dart';
import 'package:shieldpulse_app/core/notifications/local_notification_service.dart';
import 'package:shieldpulse_app/core/preferences/app_preferences.dart';
import 'package:shieldpulse_app/core/theme/app_theme.dart';
import 'package:shieldpulse_app/features/activity/presentation/screens/activity_screen.dart';
import 'package:shieldpulse_app/features/auth/domain/user_profile.dart';
import 'package:shieldpulse_app/features/auth/presentation/auth_controller.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/login_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/privacy_onboarding_screen.dart';
import 'package:shieldpulse_app/features/auth/presentation/screens/welcome_screen.dart';
import 'package:shieldpulse_app/features/circles/domain/circle_models.dart';
import 'package:shieldpulse_app/features/circles/presentation/circles_controller.dart';
import 'package:shieldpulse_app/features/circles/presentation/screens/circles_screen.dart';
import 'package:shieldpulse_app/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:shieldpulse_app/features/maps/domain/safe_zone_models.dart';
import 'package:shieldpulse_app/features/maps/presentation/encrypted_map_controller.dart';
import 'package:shieldpulse_app/features/maps/presentation/screens/encrypted_map_screen.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_decision_engine.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_event_models.dart';
import 'package:shieldpulse_app/features/safety/presentation/safety_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/screens/safety_center_screen.dart';
import 'package:shieldpulse_app/features/you/presentation/screens/you_screen.dart';

class _StubAuthController extends AuthController {
  _StubAuthController(this._initialState);

  final AuthState _initialState;

  @override
  AuthState build() => _initialState;
}

class _StubCirclesListController extends CirclesListController {
  _StubCirclesListController(this._circles);

  final List<SafetyCircleSummary> _circles;

  @override
  Future<List<SafetyCircleSummary>> build() async => _circles;
}

class _StubRealtimeSyncController extends RealtimeSyncController {
  @override
  RealtimeSyncStatus build() => RealtimeSyncStatus.connected;
}

class _StubSafetyController extends SafetyController {
  _StubSafetyController(this._initialState);

  final SafetyState _initialState;

  @override
  SafetyState build() => _initialState;

  @override
  Future<void> refreshAll() async {}
}

class _StubPendingSyncCountNotifier extends PendingSyncCountNotifier {
  @override
  int build() => 0;
}

class _StubEncryptedMapController extends EncryptedMapController {
  _StubEncryptedMapController(this._initial);
  final EncryptedMapState _initial;

  @override
  EncryptedMapState build() => _initial;

  @override
  Future<void> initialize() async {}
}

void main() {
  testWidgets('LoginScreen validates empty inputs before submitting',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.unauthenticated()),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const LoginScreen(),
        ),
      ),
    );

    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();

    expect(find.text('Email address is required.'), findsOneWidget);
    expect(find.text('Password is required.'), findsOneWidget);
  });

  testWidgets('DashboardScreen displays real user name and live circle summary',
      (tester) async {
    const mockUser = UserProfile(
      id: 'user-1',
      email: 'amina@example.com',
      fullName: 'Amina Khan',
      phoneNumber: '+1 555 019 2834',
      emergencyNote: 'Type O+',
      profileCompleted: true,
    );

    final mockCircle = SafetyCircleSummary(
      id: 'circle-1',
      name: 'Family Safety',
      ownerId: 'user-1',
      myRole: 'owner',
      myStatus: 'active',
      keyVersion: 1,
      inviteCode: 'SP-8F4K-2M9Q',
      activeMemberCount: 2,
      pendingMemberCount: 1,
      createdAt: DateTime.utc(2026, 12, 17),
      keyStatus: CircleKeyStatus.synced,
      localKeyFingerprint: 'A1B2-C3D4-E5F6-0718',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.authenticated(mockUser)),
          ),
          circlesListControllerProvider.overrideWith(
            () => _StubCirclesListController([mockCircle]),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(const SafetyState()),
          ),
          pendingSyncCountProvider.overrideWith(
            () => _StubPendingSyncCountNotifier(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const DashboardScreen(),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Amina Khan'), findsWidgets);
    expect(find.text('SOS'), findsOneWidget);
    expect(find.text("I'm Safe"), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Connected members'), findsOneWidget);
    expect(find.text('1 circle'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Share a Pulse Moment'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Share a Pulse Moment'), findsOneWidget);
    expect(find.text('Safe Zones & Trips'), findsNothing);
    expect(find.text('Safety Center'), findsNothing);
  });

  testWidgets('CirclesScreen renders zero-knowledge circles and E2EE status',
      (tester) async {
    final mockCircle = SafetyCircleSummary(
      id: 'circle-1',
      name: 'Family Safety',
      description: 'Home & daily commute',
      ownerId: 'user-1',
      myRole: 'owner',
      myStatus: 'active',
      keyVersion: 1,
      inviteCode: 'SP-8F4K-2M9Q',
      activeMemberCount: 2,
      pendingMemberCount: 1,
      createdAt: DateTime.utc(2026, 12, 17),
      keyStatus: CircleKeyStatus.synced,
      localKeyFingerprint: 'A1B2-C3D4-E5F6-0718',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          circlesListControllerProvider.overrideWith(
            () => _StubCirclesListController([mockCircle]),
          ),
          deviceIdentityFingerprintProvider.overrideWith(
            (ref) async => '99AA-BBCC-DDEE-1122',
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const CirclesScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Family Safety'), findsOneWidget);
    expect(find.text('E2EE Key Synced'), findsOneWidget);
    expect(find.text('Your Trusted Circle'), findsOneWidget);
    expect(find.textContaining('Private & encrypted'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('Create Circle'), findsOneWidget);
    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.text('Have an invite code? Enter manually'), findsOneWidget);

    // Verify Create Circle dialog opens and cancels cleanly without controller disposal errors.
    await tester.tap(find.text('Create Circle'));
    await tester.pumpAndSettle();
    expect(find.text('Create Safety Circle'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Create Safety Circle'), findsNothing);
  });

  testWidgets('SafetyCenterScreen renders Rule Engine, SOS trigger, and timers',
      (tester) async {
    const mockUser = UserProfile(
      id: 'user-1',
      email: 'amina@example.com',
      fullName: 'Amina Khan',
      emergencyNote: 'Asthma inhaler in pocket',
      profileCompleted: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.authenticated(mockUser)),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(const SafetyState()),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SafetyCenterScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Safety Center & SOS'), findsOneWidget);
    expect(find.text('Trigger Emergency SOS'), findsOneWidget);
    expect(find.text('Timed Safety Check-In'), findsOneWidget);
    expect(find.text('Emergency Note included: Asthma inhaler in pocket'),
        findsOneWidget);
  });

  testWidgets(
      'SP-002: SafetyCenterScreen clearly distinguishes queued offline SOS from live delivery',
      (tester) async {
    const mockUser = UserProfile(
      id: 'user-1',
      email: 'amina@example.com',
      fullName: 'Amina Khan',
      profileCompleted: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.authenticated(mockUser)),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(
              const SafetyState(
                isSosActive: true,
                mySosDeliveryState: SosDeliveryState.queuedLocally,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SafetyCenterScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SOS Queued Locally — Not Sent Yet'), findsOneWidget);
    expect(find.textContaining('notified live'), findsNothing);
  });

  testWidgets(
      'SP-002: SafetyCenterScreen displays peer SOS delivery state and Acknowledge button',
      (tester) async {
    const mockUser = UserProfile(
      id: 'user-1',
      email: 'amina@example.com',
      fullName: 'Amina Khan',
      profileCompleted: true,
    );

    final peerSos = SafetyEventRecord(
      id: 'sos-peer-1',
      userId: 'user-2',
      userFullName: 'Bilal Peer',
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.deliveredToRecipient,
      deliveredCount: 1,
      message: 'Help needed',
      isResolved: false,
      createdAt: DateTime.utc(2026, 12, 17, 12, 0),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.authenticated(mockUser)),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(
              SafetyState(circleEvents: [peerSos]),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const SafetyCenterScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Status: Delivered to Recipient'), findsOneWidget);
    expect(find.text('Acknowledge'), findsOneWidget);
  });

  testWidgets(
      'SP-012: DashboardScreen warns clearly when Android notifications are denied',
      (tester) async {
    final user = UserProfile(
      id: 'user-notif',
      email: 'salman@shieldpulse.dev',
      fullName: 'Muhammad Salman',
      phoneNumber: '+92 300 0000000',
      emergencyNote: 'Blood group O+',
      profileCompleted: true,
      createdAt: DateTime.utc(2026, 1, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(
              AuthState(status: AuthStatus.authenticated, user: user),
            ),
          ),
          circlesListControllerProvider.overrideWith(
            () => _StubCirclesListController(const []),
          ),
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(const SafetyState()),
          ),
          realtimeSyncControllerProvider.overrideWith(
            () => _StubRealtimeSyncController(),
          ),
          pendingSyncCountProvider.overrideWith(
            () => _StubPendingSyncCountNotifier(),
          ),
          notificationPermissionProvider.overrideWith(
            (ref) => NotificationPermissionStatus.denied,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      find.textContaining('Notifications are disabled'),
      findsOneWidget,
    );
    expect(find.text('Enable'), findsOneWidget);
  });

  testWidgets('UX: WelcomeScreen presents calm monochrome entry actions',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: const WelcomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ShieldPulse'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(
      find.textContaining('Private by design'),
      findsOneWidget,
    );
  });

  testWidgets('UX: PrivacyOnboardingScreen explains consent and stop-sharing',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: const PrivacyOnboardingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Location sharing is opt-in'), findsOneWidget);
    expect(find.text('End-to-end encrypted by default'), findsOneWidget);
    expect(find.text('Stop sharing anytime'), findsOneWidget);
  });

  testWidgets('UX: ActivityScreen merges events and filters Pulse Moments',
      (tester) async {
    final safetyEvent = SafetyEventRecord(
      id: 'ev-check-1',
      userId: 'user-1',
      userFullName: 'Amina Khan',
      eventType: 'check_in_ok',
      safetyStatus: SafetyStatus.safe,
      isResolved: true,
      message: 'Reached home safely',
      createdAt: DateTime.utc(2026, 12, 17, 10, 0),
    );
    final pulseAlert = DecryptedCircleAlert(
      id: 'alert-pulse-1',
      circleId: 'circle-1',
      senderUserId: 'user-2',
      senderFullName: 'Bilal',
      eventType: 'pulse_moment',
      title: 'Pulse Moment from Bilal',
      body: 'Running late by 10 minutes',
      createdAt: DateTime.utc(2026, 12, 17, 11, 0),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          safetyControllerProvider.overrideWith(
            () => _StubSafetyController(
              SafetyState(circleEvents: [safetyEvent]),
            ),
          ),
          encryptedMapControllerProvider.overrideWith(
            () => _StubEncryptedMapController(
              EncryptedMapState(recentAlerts: [pulseAlert]),
            ),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
          pendingSyncCountProvider.overrideWith(
            _StubPendingSyncCountNotifier.new,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const ActivityScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both events visible under "All"
    expect(find.text('Bilal'), findsOneWidget);
    expect(find.text('“Running late by 10 minutes”'), findsOneWidget);
    expect(find.textContaining('Safety check-in'), findsOneWidget);

    // Filter to Pulse Moments only (scroll horizontal filter bar into view first)
    await tester.ensureVisible(find.text('Pulse Moments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pulse Moments'));
    await tester.pumpAndSettle();
    expect(find.text('Bilal'), findsOneWidget);
    expect(find.text('“Running late by 10 minutes”'), findsOneWidget);
    expect(find.textContaining('Safety check-in'), findsNothing);
  });

  testWidgets('UX: YouScreen renders Privacy Dashboard and switches Appearance',
      (tester) async {
    const user = UserProfile(
      id: 'user-you',
      email: 'amina@example.com',
      fullName: 'Amina Khan',
      phoneNumber: '+92 300 1234567',
      emergencyNote: 'Blood O+',
      profileCompleted: true,
    );

    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(
          () => _StubAuthController(const AuthState.authenticated(user)),
        ),
        circlesListControllerProvider.overrideWith(
          () => _StubCirclesListController(const []),
        ),
        encryptedMapControllerProvider.overrideWith(
          () => _StubEncryptedMapController(const EncryptedMapState()),
        ),
        realtimeSyncControllerProvider.overrideWith(
          _StubRealtimeSyncController.new,
        ),
        safetyControllerProvider.overrideWith(
          () => _StubSafetyController(const SafetyState()),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const YouScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Location & sharing'), findsOneWidget);
    expect(find.text('Share location with circles'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Preferences'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Reduced motion'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(container.read(appPreferencesProvider).themeMode, ThemeMode.dark);
  });

  testWidgets('UX: EncryptedMapScreen always renders live Map even with 0 circles',
      (tester) async {
    const user = UserProfile(
      id: 'user-solo',
      email: 'solo@example.com',
      fullName: 'Solo User',
      profileCompleted: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(
            () => _StubAuthController(const AuthState.authenticated(user)),
          ),
          circlesListControllerProvider.overrideWith(
            () => _StubCirclesListController(const []),
          ),
          encryptedMapControllerProvider.overrideWith(
            () => _StubEncryptedMapController(const EncryptedMapState()),
          ),
          realtimeSyncControllerProvider.overrideWith(
            _StubRealtimeSyncController.new,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const EncryptedMapScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Your Private Map'), findsOneWidget);
    expect(find.text('Local Private Map'), findsOneWidget);
  });
}
