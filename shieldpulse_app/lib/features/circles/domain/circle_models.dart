import '../../safety/domain/safety_decision_engine.dart';

/// On-device zero-knowledge encryption key readiness for a circle.
enum CircleKeyStatus {
  /// Symmetric AES-256-GCM circle key is unsealed & stored locally in secure storage.
  synced,

  /// Membership is pending owner approval & E2EE key delivery.
  pendingApproval,

  /// Active membership, but local symmetric key could not be unsealed on this device.
  unavailable,
}

SafetyStatus parseSafetyStatus(String? raw) {
  return switch (raw?.toLowerCase()) {
    'safe' => SafetyStatus.safe,
    'attention' => SafetyStatus.attention,
    'emergency' => SafetyStatus.emergency,
    _ => SafetyStatus.offline,
  };
}

class CircleMemberInfo {
  const CircleMemberInfo({
    required this.id,
    required this.userId,
    required this.fullName,
    required this.email,
    this.phoneNumber,
    this.emergencyNote,
    this.publicKeyBase64,
    this.publicKeyFingerprint,
    required this.role,
    required this.status,
    required this.safetyStatus,
    this.isSharingLocation = false,
    this.locationUpdatedAt,
    required this.hasEncryptedKey,
    required this.joinedAt,
  });

  final String id;
  final String userId;
  final String fullName;
  final String email;
  final String? phoneNumber;
  final String? emergencyNote;
  final String? publicKeyBase64;
  final String? publicKeyFingerprint;
  final String role;
  final String status;
  final SafetyStatus safetyStatus;
  final bool isSharingLocation;
  final DateTime? locationUpdatedAt;
  final bool hasEncryptedKey;
  final DateTime joinedAt;

  bool get isOwner => role == 'owner';
  bool get isPending => status == 'pending';
  bool get isActive => status == 'active';

  String get initials {
    final parts = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'SP';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  CircleMemberInfo copyWith({String? publicKeyFingerprint}) {
    return CircleMemberInfo(
      id: id,
      userId: userId,
      fullName: fullName,
      email: email,
      phoneNumber: phoneNumber,
      emergencyNote: emergencyNote,
      publicKeyBase64: publicKeyBase64,
      publicKeyFingerprint: publicKeyFingerprint ?? this.publicKeyFingerprint,
      role: role,
      status: status,
      safetyStatus: safetyStatus,
      isSharingLocation: isSharingLocation,
      locationUpdatedAt: locationUpdatedAt,
      hasEncryptedKey: hasEncryptedKey,
      joinedAt: joinedAt,
    );
  }

  factory CircleMemberInfo.fromJson(Map<String, dynamic> json) {
    return CircleMemberInfo(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      fullName: json['full_name'] as String,
      email: json['email'] as String,
      phoneNumber: json['phone_number'] as String?,
      emergencyNote: json['emergency_note'] as String?,
      publicKeyBase64: json['public_key_b64'] as String?,
      role: json['role'] as String,
      status: json['status'] as String,
      safetyStatus: parseSafetyStatus(json['safety_status'] as String?),
      isSharingLocation: (json['is_sharing_location'] as bool?) ?? false,
      locationUpdatedAt: json['location_updated_at'] is String
          ? DateTime.tryParse(json['location_updated_at'] as String)
          : null,
      hasEncryptedKey: (json['has_encrypted_key'] as bool?) ?? false,
      joinedAt: DateTime.tryParse((json['joined_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

class SafetyCircleSummary {
  const SafetyCircleSummary({
    required this.id,
    required this.name,
    this.description,
    required this.ownerId,
    this.ownerPublicKeyBase64,
    required this.myRole,
    required this.myStatus,
    this.myEncryptedKeyEnvelope,
    required this.keyVersion,
    this.keyRotationRequired = false,
    this.inviteCode,
    this.inviteExpiresAt,
    required this.activeMemberCount,
    required this.pendingMemberCount,
    required this.createdAt,
    this.keyStatus = CircleKeyStatus.unavailable,
    this.localKeyFingerprint,
  });

  final String id;
  final String name;
  final String? description;
  final String ownerId;
  final String? ownerPublicKeyBase64;
  final String myRole;
  final String myStatus;
  final String? myEncryptedKeyEnvelope;
  final int keyVersion;
  final bool keyRotationRequired;
  final String? inviteCode;
  final DateTime? inviteExpiresAt;
  final int activeMemberCount;
  final int pendingMemberCount;
  final DateTime createdAt;
  final CircleKeyStatus keyStatus;
  final String? localKeyFingerprint;

  bool get isOwner => myRole == 'owner';
  bool get isActive => myStatus == 'active';
  bool get isPending => myStatus == 'pending';

  SafetyCircleSummary copyWith({
    CircleKeyStatus? keyStatus,
    String? localKeyFingerprint,
  }) {
    return SafetyCircleSummary(
      id: id,
      name: name,
      description: description,
      ownerId: ownerId,
      ownerPublicKeyBase64: ownerPublicKeyBase64,
      myRole: myRole,
      myStatus: myStatus,
      myEncryptedKeyEnvelope: myEncryptedKeyEnvelope,
      keyVersion: keyVersion,
      keyRotationRequired: keyRotationRequired,
      inviteCode: inviteCode,
      inviteExpiresAt: inviteExpiresAt,
      activeMemberCount: activeMemberCount,
      pendingMemberCount: pendingMemberCount,
      createdAt: createdAt,
      keyStatus: keyStatus ?? this.keyStatus,
      localKeyFingerprint: localKeyFingerprint ?? this.localKeyFingerprint,
    );
  }

  factory SafetyCircleSummary.fromJson(Map<String, dynamic> json) {
    return SafetyCircleSummary(
      id: json['id'] as String,
      name: json['name'] as String,
      description: json['description'] as String?,
      ownerId: json['owner_id'] as String,
      ownerPublicKeyBase64: json['owner_public_key_b64'] as String?,
      myRole: json['my_role'] as String,
      myStatus: json['my_status'] as String,
      myEncryptedKeyEnvelope: json['my_encrypted_key_envelope'] as String?,
      keyVersion: (json['key_version'] as num?)?.toInt() ?? 1,
      keyRotationRequired: (json['key_rotation_required'] as bool?) ?? false,
      inviteCode: json['invite_code'] as String?,
      inviteExpiresAt: json['invite_expires_at'] is String
          ? DateTime.tryParse(json['invite_expires_at'] as String)
          : null,
      activeMemberCount: (json['active_member_count'] as num?)?.toInt() ?? 1,
      pendingMemberCount: (json['pending_member_count'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

class SafetyCircleDetail extends SafetyCircleSummary {
  const SafetyCircleDetail({
    required super.id,
    required super.name,
    super.description,
    required super.ownerId,
    super.ownerPublicKeyBase64,
    required super.myRole,
    required super.myStatus,
    super.myEncryptedKeyEnvelope,
    required super.keyVersion,
    super.keyRotationRequired,
    super.inviteCode,
    super.inviteExpiresAt,
    required super.activeMemberCount,
    required super.pendingMemberCount,
    required super.createdAt,
    super.keyStatus,
    super.localKeyFingerprint,
    required this.members,
  });

  final List<CircleMemberInfo> members;

  List<CircleMemberInfo> get activeMembers =>
      members.where((m) => m.isActive).toList(growable: false);

  List<CircleMemberInfo> get pendingMembers =>
      members.where((m) => m.isPending).toList(growable: false);

  @override
  SafetyCircleDetail copyWith({
    CircleKeyStatus? keyStatus,
    String? localKeyFingerprint,
    List<CircleMemberInfo>? members,
  }) {
    return SafetyCircleDetail(
      id: id,
      name: name,
      description: description,
      ownerId: ownerId,
      ownerPublicKeyBase64: ownerPublicKeyBase64,
      myRole: myRole,
      myStatus: myStatus,
      myEncryptedKeyEnvelope: myEncryptedKeyEnvelope,
      keyVersion: keyVersion,
      keyRotationRequired: keyRotationRequired,
      inviteCode: inviteCode,
      inviteExpiresAt: inviteExpiresAt,
      activeMemberCount: activeMemberCount,
      pendingMemberCount: pendingMemberCount,
      createdAt: createdAt,
      keyStatus: keyStatus ?? this.keyStatus,
      localKeyFingerprint: localKeyFingerprint ?? this.localKeyFingerprint,
      members: members ?? this.members,
    );
  }

  factory SafetyCircleDetail.fromJson(Map<String, dynamic> json) {
    final base = SafetyCircleSummary.fromJson(json);
    final rawMembers = (json['members'] as List<dynamic>?) ?? const [];
    return SafetyCircleDetail(
      id: base.id,
      name: base.name,
      description: base.description,
      ownerId: base.ownerId,
      ownerPublicKeyBase64: base.ownerPublicKeyBase64,
      myRole: base.myRole,
      myStatus: base.myStatus,
      myEncryptedKeyEnvelope: base.myEncryptedKeyEnvelope,
      keyVersion: base.keyVersion,
      inviteCode: base.inviteCode,
      inviteExpiresAt: base.inviteExpiresAt,
      activeMemberCount: base.activeMemberCount,
      pendingMemberCount: base.pendingMemberCount,
      createdAt: base.createdAt,
      members: rawMembers
          .cast<Map<String, dynamic>>()
          .map(CircleMemberInfo.fromJson)
          .toList(growable: false),
    );
  }
}
