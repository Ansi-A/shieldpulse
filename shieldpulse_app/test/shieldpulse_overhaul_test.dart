import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shieldpulse_app/core/hardware/device_hardware_service.dart';
import 'package:shieldpulse_app/core/network/realtime_sync_service.dart';
import 'package:shieldpulse_app/core/preferences/app_preferences.dart';
import 'package:shieldpulse_app/core/storage/secure_storage_service.dart';
import 'package:shieldpulse_app/core/theme/app_theme.dart';
import 'package:shieldpulse_app/features/auth/domain/user_profile.dart';
import 'package:shieldpulse_app/features/auth/presentation/auth_controller.dart';
import 'package:shieldpulse_app/features/circles/domain/circle_models.dart';
import 'package:shieldpulse_app/features/circles/presentation/circles_controller.dart';
import 'package:shieldpulse_app/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:shieldpulse_app/features/maps/domain/encrypted_location_models.dart';
import 'package:shieldpulse_app/features/maps/domain/safe_zone_models.dart';
import 'package:shieldpulse_app/features/maps/presentation/encrypted_map_controller.dart';
import 'package:shieldpulse_app/features/maps/presentation/widgets/offline_location_ping_dialog.dart';
import 'package:shieldpulse_app/features/safety/data/safety_repository.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_decision_engine.dart';
import 'package:shieldpulse_app/features/safety/domain/safety_event_models.dart';
import 'package:shieldpulse_app/features/safety/presentation/safety_controller.dart';
import 'package:shieldpulse_app/features/safety/presentation/widgets/sos_countdown_modal.dart';
import 'package:shieldpulse_app/core/widgets/shieldpulse_logo.dart';

class _FakeAuthController extends AuthController {
  @override
  AuthState build() => AuthState(
        status: AuthStatus.authenticated,
        user: UserProfile(
          id: 'user-1',
          email: 'amina@shieldpulse.local',
          fullName: 'Amina Khan',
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
  Future<List<SafetyCircleSummary>> build() async => [
        SafetyCircleSummary(
          id: 'circle-1',
          name: 'Family',
          ownerId: 'user-1',
          myRole: 'owner',
          myStatus: 'active',
          keyVersion: 1,
          activeMemberCount: 2,
          pendingMemberCount: 0,
          createdAt: DateTime.utc(2026, 1, 1),
          keyStatus: CircleKeyStatus.synced,
        ),
      ];

  @override
  Future<void> refresh() async {}

  @override
  Future<void> silentRefresh() async {}
}

class _FakeRealtimeController extends RealtimeSyncController {
  @override
  RealtimeSyncStatus build() => RealtimeSyncStatus.connected;

  @override
  void onAppResumed() {}
}

class _FakeHardwareService extends DeviceHardwareService {
  String? lastPingPhone;
  int? lastPingSimSlot;

  @override
  Future<NativeHardwarePermissions> checkRuntimePermissions() async =>
      const NativeHardwarePermissions(
        accessibility: true,
        microphone: false,
        sms: true,
        camera: true,
      );

  @override
  Future<OfflineLocationPingResult> sendOfflineLocationPing({
    required String phoneNumber,
    String? circleId,
    required int simSlot,
  }) async {
    lastPingPhone = phoneNumber;
    lastPingSimSlot = simSlot;
    return const OfflineLocationPingResult(ok: true);
  }
}

class _FakeMapController extends EncryptedMapController {
  @override
  EncryptedMapState build() => EncryptedMapState(
        availability: LocationAvailability.ready,
        isSharingLive: true,
        memberLocations: [
          DecryptedMemberLocation(
            circleId: 'circle-1',
            userId: 'user-2',
            fullName: 'Bilal Khan',
            role: 'member',
            latitude: 33.6844,
            longitude: 73.0479,
            accuracyMeters: 8,
            capturedAt: DateTime.now().toUtc(),
            serverUpdatedAt: DateTime.now().toUtc(),
            keyVersion: 1,
            isCurrentUser: false,
            travelMode: TravelMode.walking,
            batteryPercent: 84,
          ),
        ],
      );

  @override
  Future<void> initialize() async {}
}

class _InMemorySafetyRepository implements SafetyRepository {
  final List<SafetyEventRecord> events = [];
  int _seq = 0;

  @override
  Future<SafetyEventRecord> acknowledgeSos(
    String eventId, {
    String? note,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> clearLocalAuditLog() async {}

  @override
  Future<List<SosAudioClueRecord>> fetchAudioClues(String safetyEventId) async =>
      const [];

  @override
  Future<SafetyEventRecord?> markSosDelivered(String eventId) async => null;

  @override
  Future<SafetyEventRecord> recordCheckIn({
    String? circleId,
    String? note,
    int? nextCheckInMinutes,
  }) =>
      throw UnimplementedError();

  @override
  Future<SafetyEventRecord> reportCheckInOverdue({
    String? circleId,
    String? note,
  }) =>
      throw UnimplementedError();

  @override
  Future<SosAudioClueRecord> uploadEncryptedAudioClue({
    required String safetyEventId,
    required String circleId,
    required int keyVersion,
    required String nonceB64,
    required String ciphertextB64,
    required String macB64,
    required int durationSeconds,
    required int byteSize,
  }) =>
      throw UnimplementedError();

  @override
  Future<PendingOfflineSosSnapshot> getPendingOfflineSosState() async =>
      const PendingOfflineSosSnapshot(
        hasPendingSos: false,
        hasPendingResolve: false,
      );

  @override
  Future<List<SafetyEventRecord>> fetchCircleSafetyEvents({
    int limit = 40,
  }) async =>
      List<SafetyEventRecord>.from(events.reversed);

  @override
  Future<List<LocalSafetyAuditEntry>> loadLocalAuditLog({
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> logLocalEvent({
    required String eventType,
    required String statusCode,
    required String detail,
    DateTime? createdAt,
  }) async {}

  @override
  Future<SafetyEventRecord> triggerSos({
    String? circleId,
    String? note,
    bool includeEmergencyNote = true,
    String? clientEventId,
  }) async {
    _seq++;
    final rec = SafetyEventRecord(
      id: 'sos-uuid-$_seq',
      userId: 'user-1',
      userFullName: 'Amina Khan',
      circleId: circleId,
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.acceptedByServer,
      message: note ?? 'SOS #$_seq',
      isResolved: false,
      createdAt: DateTime.now().toUtc().add(Duration(seconds: _seq)),
    );
    events.add(rec);
    return rec;
  }

  @override
  Future<SafetyEventRecord> resolveSos({
    String? sosEventId,
    String? resolutionNote,
  }) async {
    final idx = events.indexWhere((e) => e.id == sosEventId);
    if (idx >= 0) {
      final old = events[idx];
      events[idx] = SafetyEventRecord(
        id: old.id,
        userId: old.userId,
        userFullName: old.userFullName,
        circleId: old.circleId,
        eventType: old.eventType,
        safetyStatus: old.safetyStatus,
        deliveryState: SosDeliveryState.resolved,
        message: old.message,
        isResolved: true,
        createdAt: old.createdAt,
      );
    }
    return SafetyEventRecord(
      id: 'res-$sosEventId',
      userId: 'user-1',
      userFullName: 'Amina Khan',
      eventType: 'sos_resolved',
      safetyStatus:
          events.any((e) => e.isActiveSos) ? SafetyStatus.emergency : SafetyStatus.safe,
      deliveryState: SosDeliveryState.resolved,
      message: resolutionNote ?? 'Resolved',
      isResolved: true,
      createdAt: DateTime.now().toUtc(),
    );
  }
}

class _PresetSafetyController extends SafetyController {
  _PresetSafetyController(this._initial);
  final SafetyState _initial;

  @override
  SafetyState build() => _initial;

  @override
  Future<void> refreshAll() async {}
}

class _FakeSecureStorage extends SecureStorageService {
  DateTime? _dueAt;

  @override
  Future<DateTime?> readActiveCheckInDueAt(String userId) async => _dueAt;

  @override
  Future<void> writeActiveCheckInDueAt(String userId, DateTime dueAtUtc) async {
    _dueAt = dueAtUtc;
  }

  @override
  Future<void> deleteActiveCheckInDueAt(String userId) async {
    _dueAt = null;
  }
}

void main() {
  test(
      'Per-SOS independence: triggering SOS #1 and #2 then resolving #1 leaves #2 active',
      () async {
    final fakeRepo = _InMemorySafetyRepository();
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_FakeAuthController.new),
        circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
        realtimeSyncControllerProvider.overrideWith(_FakeRealtimeController.new),
        deviceHardwareServiceProvider.overrideWith((_) => _FakeHardwareService()),
        secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
        safetyRepositoryProvider.overrideWith((_) => fakeRepo),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(safetyControllerProvider.notifier);
    await notifier.confirmSosNow(noteOverride: 'First SOS', bypassCooldown: true);
    await notifier.confirmSosNow(
      noteOverride: 'Second SOS',
      bypassCooldown: true,
    );

    final stateBoth = container.read(safetyControllerProvider);
    expect(stateBoth.activeSosById.length, 2);
    expect(stateBoth.activeSosById.containsKey('sos-uuid-1'), isTrue);
    expect(stateBoth.activeSosById.containsKey('sos-uuid-2'), isTrue);
    expect(stateBoth.isSosActive, isTrue);

    // Resolve ONLY SOS #1
    await notifier.resolveSosById('sos-uuid-1');

    final stateAfter = container.read(safetyControllerProvider);
    expect(stateAfter.activeSosById.containsKey('sos-uuid-1'), isFalse);
    expect(stateAfter.activeSosById.containsKey('sos-uuid-2'), isTrue);
    expect(stateAfter.isSosActive, isTrue);

    // Now resolve SOS #2 -> finally all clear
    await notifier.resolveSosById('sos-uuid-2');
    final stateClear = container.read(safetyControllerProvider);
    expect(stateClear.activeSosById, isEmpty);
    expect(stateClear.isSosActive, isFalse);
  });

  testWidgets(
      'DashboardScreen renders ONE ShieldPulseLogo, live member battery %, and interactive logo bottom sheet',
      (tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeRepo = _InMemorySafetyRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_FakeAuthController.new),
          circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
          realtimeSyncControllerProvider
              .overrideWith(_FakeRealtimeController.new),
          encryptedMapControllerProvider.overrideWith(_FakeMapController.new),
          deviceHardwareServiceProvider
              .overrideWith((_) => _FakeHardwareService()),
          secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
          safetyRepositoryProvider.overrideWith((_) => fakeRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: const Size(412, 892),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Strict zero duplicate logos check
    expect(find.byType(ShieldPulseLogo), findsOneWidget);
    // Clean affordance-driven member cards (no stacked inline buttons; tap opens action sheet)
    expect(find.text('Bilal Khan'), findsOneWidget);
    expect(find.text('84%'), findsOneWidget);
    expect(find.text('Refresh GPS'), findsNothing);
    expect(find.text('Offline SMS'), findsNothing);

    // Tap Bilal Khan -> Member Action Sheet displays Refresh Location & Locate via Cellular
    await tester.tap(find.text('Bilal Khan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Refresh Location'), findsOneWidget);
    expect(find.text('Locate via Cellular'), findsOneWidget);
    Navigator.of(tester.element(find.text('Locate via Cellular'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    // Server X-Ray eye button is removed
    expect(find.byIcon(Icons.visibility_outlined), findsNothing);
    // Map expand/collapse & recenter controls present
    expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);
    expect(find.byIcon(Icons.my_location_rounded), findsWidgets);

    // Tap logo -> sleek ShieldPulse About bottom sheet opens
    await tester.tap(find.byType(ShieldPulseLogo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ShieldPulse'), findsOneWidget);
    expect(find.text('Zero-Knowledge Personal Safety'), findsOneWidget);
    expect(find.textContaining('AES-256-GCM'), findsWidgets);

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DashboardScreen renders cleanly in landscape phone viewport with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeRepo = _InMemorySafetyRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_FakeAuthController.new),
          circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
          realtimeSyncControllerProvider
              .overrideWith(_FakeRealtimeController.new),
          encryptedMapControllerProvider.overrideWith(_FakeMapController.new),
          deviceHardwareServiceProvider
              .overrideWith((_) => _FakeHardwareService()),
          secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
          safetyRepositoryProvider.overrideWith((_) => fakeRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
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

    expect(find.byType(ShieldPulseLogo), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '3-second SOS countdown modal cancels cleanly without firing, and fires after 3 seconds',
      (tester) async {
    final fakeRepo = _InMemorySafetyRepository();
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_FakeAuthController.new),
        circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
        realtimeSyncControllerProvider.overrideWith(_FakeRealtimeController.new),
        deviceHardwareServiceProvider.overrideWith((_) => _FakeHardwareService()),
        secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
        safetyRepositoryProvider.overrideWith((_) => fakeRepo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showSosCountdownModal(context, ref),
                  child: const Text('Open Modal'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 1. Open and cancel before 3 seconds -> 0 SOS fired
    await tester.tap(find.text('Open Modal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Cancel SOS'), findsOneWidget);
    await tester.tap(find.text('Cancel SOS'));
    await tester.pumpAndSettle();
    expect(fakeRepo.events, isEmpty);

    // 2. Open and let timer complete -> 1 SOS fired
    await tester.tap(find.text('Open Modal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pumpAndSettle();
    expect(fakeRepo.events.length, 1);
  });

  testWidgets(
      'DashboardScreen uses full-color OSM tiles, swipeable SOS carousel, and collapsible acknowledged tray',
      (tester) async {
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now().toUtc();
    final ackedPeerSos = SafetyEventRecord(
      id: 'b3ae54b4-0000-0000-0000-000000000001',
      userId: 'user-2',
      userFullName: 'Mian',
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.acknowledgedByRecipient,
      acknowledgedCount: 1,
      receipts: [
        SosRecipientReceipt(
          recipientUserId: 'user-1',
          recipientFullName: 'Amina Khan',
          deliveredAt: now.subtract(const Duration(minutes: 4)),
          acknowledgedAt: now.subtract(const Duration(minutes: 2)),
        ),
      ],
      isResolved: false,
      createdAt: now.subtract(const Duration(minutes: 5)),
    );
    final unackedPeerSos1 = SafetyEventRecord(
      id: '1440d77c-0000-0000-0000-000000000002',
      userId: 'user-2',
      userFullName: 'Mian',
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.deliveredToRecipient,
      isResolved: false,
      createdAt: now.subtract(const Duration(minutes: 2)),
    );
    final unackedPeerSos2 = SafetyEventRecord(
      id: '4e8f6554-0000-0000-0000-000000000003',
      userId: 'user-3',
      userFullName: 'Zain',
      eventType: 'sos_triggered',
      safetyStatus: SafetyStatus.emergency,
      deliveryState: SosDeliveryState.acceptedByServer,
      isResolved: false,
      createdAt: now.subtract(const Duration(minutes: 1)),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_FakeAuthController.new),
          circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
          realtimeSyncControllerProvider
              .overrideWith(_FakeRealtimeController.new),
          encryptedMapControllerProvider.overrideWith(_FakeMapController.new),
          deviceHardwareServiceProvider
              .overrideWith((_) => _FakeHardwareService()),
          secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
          safetyControllerProvider.overrideWith(
            () => _PresetSafetyController(
              SafetyState(
                circleEvents: [ackedPeerSos, unackedPeerSos1, unackedPeerSos2],
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: const Size(412, 892),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // 1. Plain full-color OpenStreetMap (no dark color-filter tileBuilder)
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');
    expect(tileLayer.tileBuilder, isNull);

    // 2. Two unacknowledged SOS alerts render in horizontal swipeable PageView
    expect(find.text('Active SOS (2)'), findsOneWidget);
    expect(find.text('1 / 2 • Swipe'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);

    // 3. Already-acknowledged peer SOS is collapsed into tray (no Acknowledge button for it)
    expect(find.text('1 acknowledged alert'), findsOneWidget);
    expect(find.text('Mian • SOS #b3ae54b4'), findsNothing);

    // Expand acknowledged tray -> shows Acknowledged pill, NOT Acknowledge button
    await tester.tap(find.text('1 acknowledged alert'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Mian • SOS #b3ae54b4'), findsOneWidget);
    expect(find.text('Acknowledged'), findsOneWidget);

    // Swipe acknowledged alert away cleanly via Dismissible
    final dismissibleFinder =
        find.byKey(const ValueKey('ack-sos-b3ae54b4-0000-0000-0000-000000000001'));
    expect(dismissibleFinder, findsOneWidget);
    await tester.drag(dismissibleFinder, const Offset(500, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Mian • SOS #b3ae54b4'), findsNothing);
    expect(find.text('1 acknowledged alert'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  test(
      'Phase A: 16s SOS cooldown, max 5 active SOS cap, and optional sosAudioEnabled toggle',
      () async {
    final fakeRepo = _InMemorySafetyRepository();
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_FakeAuthController.new),
        circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
        realtimeSyncControllerProvider.overrideWith(_FakeRealtimeController.new),
        deviceHardwareServiceProvider.overrideWith((_) => _FakeHardwareService()),
        secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
        safetyRepositoryProvider.overrideWith((_) => fakeRepo),
      ],
    );
    addTearDown(container.dispose);

    // Disable optional 15s SOS audio
    await container
        .read(appPreferencesProvider.notifier)
        .setSosAudioEnabled(false);
    expect(container.read(appPreferencesProvider).sosAudioEnabled, isFalse);

    final notifier = container.read(safetyControllerProvider.notifier);

    // 1. First SOS succeeds; immediate second without bypass is blocked by 16s cooldown
    final firstOk = await notifier.confirmSosNow(noteOverride: 'SOS 1');
    expect(firstOk, isTrue);
    final blockedCooldown = await notifier.confirmSosNow(noteOverride: 'SOS 2');
    expect(blockedCooldown, isFalse);
    expect(
      container.read(safetyControllerProvider).errorMessage,
      contains('Please wait'),
    );

    // 2. Reaching 5 active SOS succeeds; 6th is blocked by max-5 cap
    for (int i = 2; i <= 5; i++) {
      final ok = await notifier.confirmSosNow(
        noteOverride: 'SOS $i',
        bypassCooldown: true,
      );
      expect(ok, isTrue);
    }
    expect(container.read(safetyControllerProvider).activeSosById.length, 5);
    final blockedMax = await notifier.confirmSosNow(
      noteOverride: 'SOS 6',
      bypassCooldown: true,
    );
    expect(blockedMax, isFalse);
    expect(
      container.read(safetyControllerProvider).errorMessage,
      contains('Maximum 5'),
    );
  });

  testWidgets(
      'Phase B: Offline SMS Location Ping dialog sends authenticated ping and map controller plots SMS reply pin',
      (tester) async {
    final fakeHw = _FakeHardwareService();
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_FakeAuthController.new),
        circlesListControllerProvider.overrideWith(_FakeCirclesController.new),
        realtimeSyncControllerProvider.overrideWith(_FakeRealtimeController.new),
        deviceHardwareServiceProvider.overrideWith((_) => fakeHw),
        secureStorageProvider.overrideWith((_) => _FakeSecureStorage()),
      ],
    );
    addTearDown(container.dispose);

    // 1. Verify EncryptedMapController plots an incoming offline SMS GPS reply pin
    container.read(encryptedMapControllerProvider.notifier)
        .applyOfflineSmsLocationReply(
          DeviceHardwareEvent(
            type: 'sms_location_reply',
            senderPhone: '+923001234567',
            latitude: 33.6844,
            longitude: 73.0479,
            batteryPercent: 72,
            receivedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          ),
        );
    final locs = container.read(encryptedMapControllerProvider).memberLocations;
    expect(locs.length, 1);
    expect(locs.first.fullName, 'SMS Pin (+923001234567)');
    expect(locs.first.batteryPercent, 72);
    expect(locs.first.latitude, closeTo(33.6844, 0.0001));

    // 2. Verify Offline SMS Location Ping dialog dispatches cleanly
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showOfflineLocationPingDialog(
                    context,
                    ref,
                    circleId: 'circle-1',
                    memberName: 'Bilal',
                    initialPhoneNumber: '+923001234567',
                  ),
                  child: const Text('Ping Member'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ping Member'));
    await tester.pumpAndSettle();
    expect(find.text('Locate Bilal via Cellular'), findsOneWidget);
    await tester.tap(find.text('Locate via Cellular'));
    await tester.pumpAndSettle();

    expect(fakeHw.lastPingPhone, '+923001234567');
    expect(fakeHw.lastPingSimSlot, 1);
    expect(tester.takeException(), isNull);
  });
}
