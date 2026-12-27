/// Authenticated ShieldPulse Core user profile.
class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.fullName,
    this.phoneNumber,
    this.emergencyNote,
    this.publicKeyBase64,
    required this.profileCompleted,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String email;
  final String fullName;
  final String? phoneNumber;
  final String? emergencyNote;
  final String? publicKeyBase64;
  final bool profileCompleted;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get firstName {
    final trimmed = fullName.trim();
    if (trimmed.isEmpty) return 'User';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  String get initials {
    final parts = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'SP';
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: json['id'] as String,
      email: json['email'] as String,
      fullName: json['full_name'] as String,
      phoneNumber: json['phone_number'] as String?,
      emergencyNote: json['emergency_note'] as String?,
      publicKeyBase64: json['public_key_b64'] as String?,
      profileCompleted: (json['profile_completed'] as bool?) ?? false,
      isActive: (json['is_active'] as bool?) ?? true,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      updatedAt: json['updated_at'] is String
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
    );
  }
}

/// Auth response returned by `/api/v1/auth/register` and `/api/v1/auth/login`.
class AuthSessionResult {
  const AuthSessionResult({
    required this.accessToken,
    required this.expiresInSeconds,
    required this.user,
  });

  final String accessToken;
  final int expiresInSeconds;
  final UserProfile user;

  factory AuthSessionResult.fromJson(Map<String, dynamic> json) {
    return AuthSessionResult(
      accessToken: json['access_token'] as String,
      expiresInSeconds: (json['expires_in'] as num?)?.toInt() ?? 0,
      user: UserProfile.fromJson(json['user'] as Map<String, dynamic>),
    );
  }
}
