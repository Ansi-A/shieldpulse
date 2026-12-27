import '../../circles/domain/circle_models.dart';
import 'safety_decision_engine.dart';

/// Explicit end-to-end delivery lifecycle for an Emergency SOS event (SP-002).
enum SosDeliveryState {
  /// Stored locally in Drift offline queue; has NOT reached the backend yet.
  queuedLocally,

  /// Committed on the backend server; awaiting confirmation from recipient devices.
  acceptedByServer,

  /// Confirmed received on at least one authorized circle recipient's device.
  deliveredToRecipient,

  /// Explicitly acknowledged by at least one authorized circle recipient.
  acknowledgedByRecipient,

  /// Resolved by the sender.
  resolved,
}

SosDeliveryState parseSosDeliveryState(
  String? raw, {
  bool isResolved = false,
}) {
  return switch (raw?.toLowerCase()) {
    'queued_locally' => SosDeliveryState.queuedLocally,
    'accepted_by_server' => SosDeliveryState.acceptedByServer,
    'delivered_to_recipient' => SosDeliveryState.deliveredToRecipient,
    'acknowledged_by_recipient' => SosDeliveryState.acknowledgedByRecipient,
    'resolved' => SosDeliveryState.resolved,
    _ => isResolved
        ? SosDeliveryState.resolved
        : SosDeliveryState.acceptedByServer,
  };
}

extension SosDeliveryStateDisplay on SosDeliveryState {
  String get shortLabel {
    return switch (this) {
      SosDeliveryState.queuedLocally => 'Queued Locally (Not Sent)',
      SosDeliveryState.acceptedByServer => 'Accepted by Server',
      SosDeliveryState.deliveredToRecipient => 'Delivered to Recipient',
      SosDeliveryState.acknowledgedByRecipient => 'Acknowledged',
      SosDeliveryState.resolved => 'Resolved',
    };
  }
}

/// Per-recipient delivery and explicit acknowledgement receipt for an SOS alert.
class SosRecipientReceipt {
  const SosRecipientReceipt({
    required this.recipientUserId,
    required this.recipientFullName,
    required this.deliveredAt,
    this.acknowledgedAt,
    this.acknowledgementNote,
  });

  final String recipientUserId;
  final String recipientFullName;
  final DateTime deliveredAt;
  final DateTime? acknowledgedAt;
  final String? acknowledgementNote;

  bool get isAcknowledged => acknowledgedAt != null;

  factory SosRecipientReceipt.fromJson(Map<String, dynamic> json) {
    return SosRecipientReceipt(
      recipientUserId: json['recipient_user_id'] as String,
      recipientFullName:
          (json['recipient_full_name'] as String?) ?? 'Circle Member',
      deliveredAt: DateTime.tryParse((json['delivered_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
      acknowledgedAt: json['acknowledged_at'] is String
          ? DateTime.tryParse(json['acknowledged_at'] as String)
          : null,
      acknowledgementNote: json['acknowledgement_note'] as String?,
    );
  }
}

/// Server-synced safety event (check-in, overdue escalation, SOS alert/resolve).
class SafetyEventRecord {
  const SafetyEventRecord({
    required this.id,
    required this.userId,
    required this.userFullName,
    this.userPhoneNumber,
    this.userEmergencyNote,
    this.circleId,
    this.clientEventId,
    required this.eventType,
    required this.safetyStatus,
    this.deliveryState = SosDeliveryState.acceptedByServer,
    this.deliveredCount = 0,
    this.acknowledgedCount = 0,
    this.receipts = const [],
    this.message,
    this.checkInDueAt,
    required this.isResolved,
    required this.createdAt,
  });

  final String id;
  final String userId;
  final String userFullName;
  final String? userPhoneNumber;
  final String? userEmergencyNote;
  final String? circleId;
  final String? clientEventId;
  final String eventType;
  final SafetyStatus safetyStatus;
  final SosDeliveryState deliveryState;
  final int deliveredCount;
  final int acknowledgedCount;
  final List<SosRecipientReceipt> receipts;
  final String? message;
  final DateTime? checkInDueAt;
  final bool isResolved;
  final DateTime createdAt;

  bool get isEmergencyEvent =>
      eventType == 'sos_triggered' ||
      eventType == 'device_shutdown_gasp' ||
      eventType == 'deadman_forced_poweroff' ||
      eventType == 'deadman_battery_loss';

  bool get isActiveSos =>
      (eventType == 'sos_triggered' ||
          eventType == 'device_shutdown_gasp' ||
          eventType == 'deadman_forced_poweroff') &&
      !isResolved;

  bool isDeliveredTo(String recipientUserId) =>
      receipts.any((r) => r.recipientUserId == recipientUserId);

  bool isAcknowledgedBy(String recipientUserId) => receipts.any(
        (r) => r.recipientUserId == recipientUserId && r.isAcknowledged,
      );

  List<SosRecipientReceipt> get acknowledgedReceipts =>
      receipts.where((r) => r.isAcknowledged).toList(growable: false);

  String get displayTitle {
    return switch (eventType) {
      'sos_triggered' => 'Emergency SOS Triggered',
      'device_shutdown_gasp' => 'Forced Power-Off SOS',
      'deadman_forced_poweroff' => 'Dead-Man Switch Triggered',
      'deadman_battery_loss' => 'Phone Died During Emergency',
      'sos_resolved' => 'SOS Resolved (Safe)',
      'check_in_overdue' => 'Missed Timed Check-In',
      'check_in_started' => 'Timed Check-In Started',
      'check_in_ok' => 'Checked In Safe',
      _ => 'Safety Update',
    };
  }

  factory SafetyEventRecord.fromJson(Map<String, dynamic> json) {
    final isResolved = (json['is_resolved'] as bool?) ?? false;
    final rawReceipts = (json['receipts'] as List<dynamic>?) ?? const [];
    final receipts = rawReceipts
        .cast<Map<String, dynamic>>()
        .map(SosRecipientReceipt.fromJson)
        .toList(growable: false);
    final deliveredCount =
        (json['delivered_count'] as num?)?.toInt() ?? receipts.length;
    final acknowledgedCount = (json['acknowledged_count'] as num?)?.toInt() ??
        receipts.where((r) => r.isAcknowledged).length;

    return SafetyEventRecord(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      userFullName: json['user_full_name'] as String,
      userPhoneNumber: json['user_phone_number'] as String?,
      userEmergencyNote: json['user_emergency_note'] as String?,
      circleId: json['circle_id'] as String?,
      clientEventId: json['client_event_id'] as String?,
      eventType: json['event_type'] as String,
      safetyStatus: parseSafetyStatus(json['safety_status'] as String?),
      deliveryState: parseSosDeliveryState(
        json['delivery_state'] as String?,
        isResolved: isResolved,
      ),
      deliveredCount: deliveredCount,
      acknowledgedCount: acknowledgedCount,
      receipts: receipts,
      message: json['message'] as String?,
      checkInDueAt: json['check_in_due_at'] is String
          ? DateTime.tryParse(json['check_in_due_at'] as String)
          : null,
      isResolved: isResolved,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

/// Local Drift SQLite audit log row exposed to the Safety Center UI.
class LocalSafetyAuditEntry {
  const LocalSafetyAuditEntry({
    required this.id,
    required this.eventType,
    required this.status,
    required this.detail,
    required this.createdAt,
  });

  final int id;
  final String eventType;
  final SafetyStatus status;
  final String detail;
  final DateTime createdAt;
}
