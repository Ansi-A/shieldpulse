import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Semantic safety states corresponding to ShieldPulse Core's color system.
enum SafetyStatus {
  /// Green: Active protection healthy and recent check-in verified.
  safe,

  /// Amber: Needs attention (e.g., missed check-in, low battery, or delayed signal).
  attention,

  /// Red: Active emergency or manual SOS triggered.
  emergency,

  /// Grey: Offline, standby, or required sensor/permission unavailable.
  offline,
}

/// Real device coordinate fix (never fabricated by default).
class RealLocationFix {
  const RealLocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;
}

/// Snapshot of real device signals fed into a [SafetyDecisionEngine].
class SafetySignalSnapshot {
  const SafetySignalSnapshot({
    required this.evaluatedAt,
    required this.isMonitoringActive,
    required this.hasNetworkConnection,
    required this.manualSosTriggered,
    this.locationFix,
    this.batteryPercent,
    this.lastCheckInAt,
    this.checkInDueAt,
  });

  final DateTime evaluatedAt;
  final bool isMonitoringActive;
  final bool hasNetworkConnection;
  final bool manualSosTriggered;

  /// Null whenever real GPS is inactive or permission has not been granted.
  final RealLocationFix? locationFix;
  final int? batteryPercent;
  final DateTime? lastCheckInAt;
  final DateTime? checkInDueAt;
}

/// Immutable output produced by a [SafetyDecisionEngine].
class SafetyDecision {
  const SafetyDecision({
    required this.status,
    required this.headline,
    required this.reason,
    required this.evaluatedAt,
    required this.engineId,
  });

  final SafetyStatus status;
  final String headline;
  final String reason;
  final DateTime evaluatedAt;
  final String engineId;
}

/// Abstract safety evaluation contract.
///
/// ShieldPulse Core intentionally contains NO ML/AI models.
/// Phase 4 supplies [RuleBasedSafetyDecisionEngine], and future editions can
/// swap in alternative engines without touching UI or transport layers.
abstract interface class SafetyDecisionEngine {
  String get engineId;

  Future<SafetyDecision> evaluate(SafetySignalSnapshot snapshot);
}

/// Phase 1 baseline standby engine (kept for unit test backwards compatibility).
class Phase1StandbySafetyEngine implements SafetyDecisionEngine {
  const Phase1StandbySafetyEngine();

  @override
  String get engineId => 'shieldpulse.standby.v1';

  @override
  Future<SafetyDecision> evaluate(SafetySignalSnapshot snapshot) async {
    if (snapshot.manualSosTriggered) {
      return SafetyDecision(
        status: SafetyStatus.emergency,
        headline: 'Emergency Triggered',
        reason: 'Manual SOS flag is active.',
        evaluatedAt: snapshot.evaluatedAt,
        engineId: engineId,
      );
    }

    if (!snapshot.isMonitoringActive) {
      return SafetyDecision(
        status: SafetyStatus.offline,
        headline: 'Standby (Monitoring Off)',
        reason:
            'Real-time GPS sharing and rule-based check-ins are currently off.',
        evaluatedAt: snapshot.evaluatedAt,
        engineId: engineId,
      );
    }

    if (!snapshot.hasNetworkConnection) {
      return SafetyDecision(
        status: SafetyStatus.attention,
        headline: 'Connection Unavailable',
        reason: 'Monitoring is active locally, waiting for network reconnect.',
        evaluatedAt: snapshot.evaluatedAt,
        engineId: engineId,
      );
    }

    return SafetyDecision(
      status: SafetyStatus.safe,
      headline: 'Protected',
      reason: 'Safety monitoring is active and connected.',
      evaluatedAt: snapshot.evaluatedAt,
      engineId: engineId,
    );
  }
}

/// Phase 4 deterministic, non-ML rule-based [SafetyDecisionEngine].
///
/// Priority order:
/// 1. Manual SOS active -> Emergency (Red)
/// 2. Timed check-in deadline expired -> Attention (Amber)
/// 3. Active monitoring without network -> Attention (Amber)
/// 4. Active monitoring with battery <= 15% -> Attention (Amber)
/// 5. Active monitoring, scheduled check-in, or recent safe check-in (<4h) -> Safe (Green)
/// 6. Otherwise -> Standby / Offline (Grey), never fabricating GPS fixes
class RuleBasedSafetyDecisionEngine implements SafetyDecisionEngine {
  const RuleBasedSafetyDecisionEngine({
    this.lowBatteryThreshold = 15,
    this.recentCheckInWindow = const Duration(hours: 4),
  });

  final int lowBatteryThreshold;
  final Duration recentCheckInWindow;

  @override
  String get engineId => 'shieldpulse.rules.v1';

  @override
  Future<SafetyDecision> evaluate(SafetySignalSnapshot snapshot) async {
    final now = snapshot.evaluatedAt.toUtc();

    // Rule 1: Manual SOS overrides everything.
    if (snapshot.manualSosTriggered) {
      return SafetyDecision(
        status: SafetyStatus.emergency,
        headline: 'Emergency SOS Active',
        reason:
            'Active SOS alert broadcast to your Trusted Safety Circles. Mark yourself safe when out of danger.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 2: Scheduled timed check-in missed.
    if (snapshot.checkInDueAt != null &&
        now.isAfter(snapshot.checkInDueAt!.toUtc())) {
      return SafetyDecision(
        status: SafetyStatus.attention,
        headline: 'Check-In Overdue',
        reason:
            'Your timed safety check-in deadline passed. Confirm you are safe or escalate to SOS.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 3: Network dropped during active monitoring or timed check-in.
    final hasActiveSession =
        snapshot.isMonitoringActive || snapshot.checkInDueAt != null;
    if (hasActiveSession && !snapshot.hasNetworkConnection) {
      return SafetyDecision(
        status: SafetyStatus.attention,
        headline: 'Connection Lost',
        reason:
            'Safety session is active locally, waiting for network reconnect to sync with circles.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 4: Low battery warning during active session.
    if (hasActiveSession &&
        snapshot.batteryPercent != null &&
        snapshot.batteryPercent! <= lowBatteryThreshold) {
      return SafetyDecision(
        status: SafetyStatus.attention,
        headline: 'Low Battery (${snapshot.batteryPercent}%)',
        reason:
            'Battery is running low during an active safety session. Connect a charger soon.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 5a: Live GPS sharing or active timed check-in running cleanly.
    if (snapshot.isMonitoringActive && snapshot.checkInDueAt != null) {
      return SafetyDecision(
        status: SafetyStatus.safe,
        headline: 'Protected • Live & Timed',
        reason:
            'Encrypted GPS sharing and a scheduled safety check-in timer are both active.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    if (snapshot.isMonitoringActive) {
      return SafetyDecision(
        status: SafetyStatus.safe,
        headline: 'Protected • Live GPS',
        reason:
            'Real-time AES-256-GCM encrypted location sharing is active with your circle.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    if (snapshot.checkInDueAt != null) {
      final remaining = snapshot.checkInDueAt!.toUtc().difference(now);
      final mins = remaining.inMinutes.clamp(0, 999);
      return SafetyDecision(
        status: SafetyStatus.safe,
        headline: 'Check-In Timer Active',
        reason:
            'Next scheduled check-in due in ${mins == 0 ? '<1 min' : '$mins min'}.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 5b: Recent manual check-in within the configured safe window.
    if (snapshot.lastCheckInAt != null &&
        now.difference(snapshot.lastCheckInAt!.toUtc()) <=
            recentCheckInWindow) {
      return SafetyDecision(
        status: SafetyStatus.safe,
        headline: 'Checked In Safe',
        reason:
            'Recent safety check-in recorded. Start a timed check-in or live GPS whenever needed.',
        evaluatedAt: now,
        engineId: engineId,
      );
    }

    // Rule 6: Default standby (strictly no fake GPS).
    return SafetyDecision(
      status: SafetyStatus.offline,
      headline: 'Standby (Monitoring Off)',
      reason:
          'Tap "I\'m Safe" to check in, start a timed check-in, or enable Live E2EE GPS on the Map tab.',
      evaluatedAt: now,
      engineId: engineId,
    );
  }
}

final safetyDecisionEngineProvider = Provider<SafetyDecisionEngine>(
  (ref) => const RuleBasedSafetyDecisionEngine(),
);
