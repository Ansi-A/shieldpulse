/// Shape of a user-drawn Safe Zone boundary on the map.
enum ZoneShapeType {
  circle,
  polygon,
}

/// Deterministic travel mode inferred from real GNSS velocity (no ML/AI).
enum TravelMode {
  unknown,
  stationary,
  walking,
  cycling,
  driving,
}

TravelMode parseTravelMode(String? raw) {
  return switch (raw?.toLowerCase()) {
    'stationary' => TravelMode.stationary,
    'walking' => TravelMode.walking,
    'cycling' => TravelMode.cycling,
    'driving' => TravelMode.driving,
    _ => TravelMode.unknown,
  };
}

extension TravelModeDisplay on TravelMode {
  String get label {
    return switch (this) {
      TravelMode.stationary => 'Stationary',
      TravelMode.walking => 'Walking',
      TravelMode.cycling => 'Cycling',
      TravelMode.driving => 'Driving',
      TravelMode.unknown => 'Standby',
    };
  }
}

class SafeZonePoint {
  const SafeZonePoint({
    required this.latitude,
    required this.longitude,
  });

  final double latitude;
  final double longitude;

  Map<String, dynamic> toJson() => {
        'lat': latitude,
        'lng': longitude,
      };

  factory SafeZonePoint.fromJson(Map<String, dynamic> json) {
    return SafeZonePoint(
      latitude: (json['lat'] as num).toDouble(),
      longitude: (json['lng'] as num).toDouble(),
    );
  }
}

/// Decrypted Safe Zone boundary (exists in plaintext ONLY on approved devices).
class SafeZoneDefinition {
  const SafeZoneDefinition({
    required this.id,
    required this.circleId,
    required this.createdByUserId,
    required this.createdByName,
    required this.name,
    required this.shapeType,
    this.centerLatitude,
    this.centerLongitude,
    this.radiusMeters,
    this.polygonPoints = const [],
    this.notifyOnEnter = true,
    this.notifyOnExit = true,
    this.keyVersion = 1,
    required this.createdAt,
  });

  final String id;
  final String circleId;
  final String createdByUserId;
  final String createdByName;
  final String name;
  final ZoneShapeType shapeType;
  final double? centerLatitude;
  final double? centerLongitude;
  final double? radiusMeters;
  final List<SafeZonePoint> polygonPoints;
  final bool notifyOnEnter;
  final bool notifyOnExit;
  final int keyVersion;
  final DateTime createdAt;

  /// Computes a representative center point for camera focus & label placement.
  SafeZonePoint? get focalPoint {
    if (shapeType == ZoneShapeType.circle &&
        centerLatitude != null &&
        centerLongitude != null) {
      return SafeZonePoint(
        latitude: centerLatitude!,
        longitude: centerLongitude!,
      );
    }
    if (polygonPoints.isEmpty) return null;
    double latSum = 0;
    double lngSum = 0;
    for (final pt in polygonPoints) {
      latSum += pt.latitude;
      lngSum += pt.longitude;
    }
    return SafeZonePoint(
      latitude: latSum / polygonPoints.length,
      longitude: lngSum / polygonPoints.length,
    );
  }

  Map<String, dynamic> toEncryptedPayloadJson() => {
        'name': name,
        'shape': shapeType.name,
        if (centerLatitude != null) 'clat': centerLatitude,
        if (centerLongitude != null) 'clng': centerLongitude,
        if (radiusMeters != null) 'rad': radiusMeters,
        if (polygonPoints.isNotEmpty)
          'pts': polygonPoints.map((p) => p.toJson()).toList(growable: false),
        'on_enter': notifyOnEnter,
        'on_exit': notifyOnExit,
      };

  factory SafeZoneDefinition.fromDecryptedPayload({
    required String id,
    required String circleId,
    required String createdByUserId,
    required String createdByName,
    required int keyVersion,
    required DateTime createdAt,
    required Map<String, dynamic> payload,
  }) {
    final shapeRaw = (payload['shape'] as String?) ?? 'circle';
    final shape = shapeRaw == 'polygon'
        ? ZoneShapeType.polygon
        : ZoneShapeType.circle;
    final rawPts = (payload['pts'] as List<dynamic>?) ?? const [];

    return SafeZoneDefinition(
      id: id,
      circleId: circleId,
      createdByUserId: createdByUserId,
      createdByName: createdByName,
      name: (payload['name'] as String?) ?? 'Safe Zone',
      shapeType: shape,
      centerLatitude: (payload['clat'] as num?)?.toDouble(),
      centerLongitude: (payload['clng'] as num?)?.toDouble(),
      radiusMeters: (payload['rad'] as num?)?.toDouble(),
      polygonPoints: rawPts
          .cast<Map<String, dynamic>>()
          .map(SafeZonePoint.fromJson)
          .toList(growable: false),
      notifyOnEnter: (payload['on_enter'] as bool?) ?? true,
      notifyOnExit: (payload['on_exit'] as bool?) ?? true,
      keyVersion: keyVersion,
      createdAt: createdAt,
    );
  }
}

/// Active Origin -> Destination monitored trip (e.g. NUTECH -> Target Institute).
class MonitoredTrip {
  const MonitoredTrip({
    required this.circleId,
    required this.originZoneId,
    required this.originZoneName,
    required this.destinationZoneId,
    required this.destinationZoneName,
    required this.startedAt,
    this.hasDepartedOrigin = false,
    this.hasArrivedDestination = false,
    this.departedAt,
    this.arrivedAt,
  });

  final String circleId;
  final String originZoneId;
  final String originZoneName;
  final String destinationZoneId;
  final String destinationZoneName;
  final DateTime startedAt;
  final bool hasDepartedOrigin;
  final bool hasArrivedDestination;
  final DateTime? departedAt;
  final DateTime? arrivedAt;

  MonitoredTrip copyWith({
    bool? hasDepartedOrigin,
    bool? hasArrivedDestination,
    DateTime? departedAt,
    DateTime? arrivedAt,
  }) {
    return MonitoredTrip(
      circleId: circleId,
      originZoneId: originZoneId,
      originZoneName: originZoneName,
      destinationZoneId: destinationZoneId,
      destinationZoneName: destinationZoneName,
      startedAt: startedAt,
      hasDepartedOrigin: hasDepartedOrigin ?? this.hasDepartedOrigin,
      hasArrivedDestination:
          hasArrivedDestination ?? this.hasArrivedDestination,
      departedAt: departedAt ?? this.departedAt,
      arrivedAt: arrivedAt ?? this.arrivedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'circle_id': circleId,
        'origin_zone_id': originZoneId,
        'origin_zone_name': originZoneName,
        'destination_zone_id': destinationZoneId,
        'destination_zone_name': destinationZoneName,
        'started_at': startedAt.toUtc().toIso8601String(),
        'has_departed_origin': hasDepartedOrigin,
        'has_arrived_destination': hasArrivedDestination,
        if (departedAt != null) 'departed_at': departedAt!.toUtc().toIso8601String(),
        if (arrivedAt != null) 'arrived_at': arrivedAt!.toUtc().toIso8601String(),
      };

  factory MonitoredTrip.fromJson(Map<String, dynamic> json) {
    return MonitoredTrip(
      circleId: json['circle_id'] as String,
      originZoneId: json['origin_zone_id'] as String,
      originZoneName: json['origin_zone_name'] as String,
      destinationZoneId: json['destination_zone_id'] as String,
      destinationZoneName: json['destination_zone_name'] as String,
      startedAt: DateTime.tryParse((json['started_at'] as String?) ?? '')
              ?.toUtc() ??
          DateTime.now().toUtc(),
      hasDepartedOrigin: (json['has_departed_origin'] as bool?) ?? false,
      hasArrivedDestination: (json['has_arrived_destination'] as bool?) ?? false,
      departedAt: json['departed_at'] is String
          ? DateTime.tryParse(json['departed_at'] as String)?.toUtc()
          : null,
      arrivedAt: json['arrived_at'] is String
          ? DateTime.tryParse(json['arrived_at'] as String)?.toUtc()
          : null,
    );
  }
}

/// Decrypted end-to-end encrypted notification alert for a Trusted Safety Circle.
class DecryptedCircleAlert {
  const DecryptedCircleAlert({
    required this.id,
    required this.circleId,
    required this.senderUserId,
    required this.senderFullName,
    required this.eventType,
    required this.title,
    required this.body,
    this.zoneName,
    this.travelMode,
    this.speedKmh,
    required this.createdAt,
  });

  final String id;
  final String circleId;
  final String senderUserId;
  final String senderFullName;
  final String eventType;
  final String title;
  final String body;
  final String? zoneName;
  final TravelMode? travelMode;
  final double? speedKmh;
  final DateTime createdAt;

  Map<String, dynamic> toEncryptedPayloadJson() => {
        'event_type': eventType,
        'title': title,
        'body': body,
        if (zoneName != null) 'zone_name': zoneName,
        if (travelMode != null) 'travel_mode': travelMode!.name,
        if (speedKmh != null) 'speed_kmh': speedKmh,
      };

  factory DecryptedCircleAlert.fromDecryptedPayload({
    required String id,
    required String circleId,
    required String senderUserId,
    required String senderFullName,
    required DateTime createdAt,
    required Map<String, dynamic> payload,
  }) {
    return DecryptedCircleAlert(
      id: id,
      circleId: circleId,
      senderUserId: senderUserId,
      senderFullName: senderFullName,
      eventType: (payload['event_type'] as String?) ?? 'zone_event',
      title: (payload['title'] as String?) ?? 'ShieldPulse Alert',
      body: (payload['body'] as String?) ?? '',
      zoneName: payload['zone_name'] as String?,
      travelMode: payload['travel_mode'] is String
          ? parseTravelMode(payload['travel_mode'] as String)
          : null,
      speedKmh: (payload['speed_kmh'] as num?)?.toDouble(),
      createdAt: createdAt,
    );
  }
}
