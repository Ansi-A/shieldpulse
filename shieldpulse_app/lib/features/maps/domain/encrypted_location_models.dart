import '../../safety/domain/safety_decision_engine.dart';
import 'safe_zone_models.dart';

/// Real Android GPS permission & service availability state.
enum LocationAvailability {
  checking,
  ready,
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
}

/// Freshness bucket for a decrypted member location packet.
enum LocationFreshness {
  /// Updated within the last 2 minutes (Green).
  live,

  /// Updated 2–10 minutes ago (Amber).
  stale,

  /// Older than 10 minutes (Grey).
  offline,
}

/// Plaintext coordinate payload serialized inside an AES-256-GCM packet.
///
/// This structure exists ONLY in client RAM during encryption/decryption and is
/// NEVER transmitted to or stored on the backend in plaintext.
class DecryptedLocationPayload {
  const DecryptedLocationPayload({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
    this.speedMetersPerSecond,
    this.headingDegrees,
    this.travelMode = TravelMode.unknown,
    this.speedKmh,
    this.batteryPercent,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;
  final double? speedMetersPerSecond;
  final double? headingDegrees;
  final TravelMode travelMode;
  final double? speedKmh;
  final int? batteryPercent;

  Map<String, dynamic> toJson() => {
        'lat': latitude,
        'lng': longitude,
        'acc': accuracyMeters,
        'ts': capturedAt.toUtc().toIso8601String(),
        if (speedMetersPerSecond != null) 'spd': speedMetersPerSecond,
        if (headingDegrees != null) 'hdg': headingDegrees,
        if (travelMode != TravelMode.unknown) 'mode': travelMode.name,
        if (speedKmh != null) 'kmh': speedKmh,
        if (batteryPercent != null) 'bat': batteryPercent,
      };

  factory DecryptedLocationPayload.fromJson(Map<String, dynamic> json) {
    final rawBat = json['bat'];
    return DecryptedLocationPayload(
      latitude: (json['lat'] as num).toDouble(),
      longitude: (json['lng'] as num).toDouble(),
      accuracyMeters: (json['acc'] as num?)?.toDouble() ?? 0,
      capturedAt: DateTime.tryParse((json['ts'] as String?) ?? '') ??
          DateTime.now().toUtc(),
      speedMetersPerSecond: (json['spd'] as num?)?.toDouble(),
      headingDegrees: (json['hdg'] as num?)?.toDouble(),
      travelMode: parseTravelMode(json['mode'] as String?),
      speedKmh: (json['kmh'] as num?)?.toDouble(),
      batteryPercent: rawBat is num ? rawBat.toInt().clamp(0, 100) : null,
    );
  }
}

/// A decrypted, authenticated circle member fix rendered on the map.
class DecryptedMemberLocation {
  const DecryptedMemberLocation({
    required this.circleId,
    required this.userId,
    required this.fullName,
    required this.role,
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
    required this.serverUpdatedAt,
    required this.keyVersion,
    required this.isCurrentUser,
    this.speedMetersPerSecond,
    this.headingDegrees,
    this.travelMode = TravelMode.unknown,
    this.speedKmh,
    this.batteryPercent,
  });

  final String circleId;
  final String userId;
  final String fullName;
  final String role;
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;
  final DateTime serverUpdatedAt;
  final int keyVersion;
  final bool isCurrentUser;
  final double? speedMetersPerSecond;
  final double? headingDegrees;
  final TravelMode travelMode;
  final double? speedKmh;
  final int? batteryPercent;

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

  LocationFreshness freshnessAt(DateTime nowUtc) {
    final age = nowUtc.difference(capturedAt.toUtc());
    if (age.inMinutes < 2) return LocationFreshness.live;
    if (age.inMinutes < 10) return LocationFreshness.stale;
    return LocationFreshness.offline;
  }

  SafetyStatus safetyStatusAt(DateTime nowUtc) {
    return switch (freshnessAt(nowUtc)) {
      LocationFreshness.live => SafetyStatus.safe,
      LocationFreshness.stale => SafetyStatus.attention,
      LocationFreshness.offline => SafetyStatus.offline,
    };
  }

  String relativeAgeLabel(DateTime nowUtc) {
    final diff = nowUtc.difference(capturedAt.toUtc());
    if (diff.inSeconds < 45) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
