import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../maps/domain/safe_zone_models.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';

/// Premium compact OpenStreetMap preview for the Home hybrid dashboard.
///
/// Strictly honors ShieldPulse's real-GPS rule: only renders user/member pins
/// when real GNSS fixes exist; never fabricates coordinates.
class LiveMapPreviewCard extends StatelessWidget {
  const LiveMapPreviewCard({
    super.key,
    required this.mapState,
    required this.onTapOpenMap,
  });

  final EncryptedMapState mapState;
  final VoidCallback onTapOpenMap;

  LatLng _resolveCenter() {
    if (mapState.myRealFix != null) {
      return LatLng(
        mapState.myRealFix!.latitude,
        mapState.myRealFix!.longitude,
      );
    }
    if (mapState.memberLocations.isNotEmpty) {
      final first = mapState.memberLocations.first;
      return LatLng(first.latitude, first.longitude);
    }
    for (final zone in mapState.zones) {
      final fp = zone.focalPoint;
      if (fp != null) {
        return LatLng(fp.latitude, fp.longitude);
      }
    }
    return const LatLng(33.6844, 73.0479);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasAnyRealPin =
        mapState.myRealFix != null || mapState.memberLocations.isNotEmpty;
    final center = _resolveCenter();
    final pinCount = mapState.memberLocations.length;

    return SpSurfaceCard(
      onTap: onTapOpenMap,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Live rounded OpenStreetMap frame
          SizedBox(
            height: 158,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: hasAnyRealPin ? 14.5 : 11.5,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.none,
                      ),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.shieldpulse.shieldpulse_app',
                      ),
                      if (mapState.zones.isNotEmpty)
                        PolygonLayer(
                          polygons: [
                            for (final z in mapState.zones)
                              if (z.shapeType == ZoneShapeType.polygon &&
                                  z.polygonPoints.length >= 3)
                                Polygon(
                                  points: z.polygonPoints
                                      .map((p) => LatLng(p.latitude, p.longitude))
                                      .toList(growable: false),
                                  color: AppColors.nearBlack
                                      .withValues(alpha: 0.12),
                                  borderColor: AppColors.nearBlack,
                                  borderStrokeWidth: 2,
                                ),
                          ],
                        ),
                      if (mapState.zones.isNotEmpty)
                        CircleLayer(
                          circles: [
                            for (final z in mapState.zones)
                              if (z.shapeType == ZoneShapeType.circle &&
                                  z.centerLatitude != null &&
                                  z.centerLongitude != null &&
                                  z.radiusMeters != null)
                                CircleMarker(
                                  point: LatLng(
                                    z.centerLatitude!,
                                    z.centerLongitude!,
                                  ),
                                  radius: z.radiusMeters!,
                                  useRadiusInMeter: true,
                                  color: AppColors.nearBlack
                                      .withValues(alpha: 0.12),
                                  borderColor: AppColors.nearBlack,
                                  borderStrokeWidth: 1.8,
                                ),
                          ],
                        ),
                      MarkerLayer(
                        markers: [
                          if (mapState.myRealFix != null)
                            Marker(
                              point: LatLng(
                                mapState.myRealFix!.latitude,
                                mapState.myRealFix!.longitude,
                              ),
                              width: 24,
                              height: 24,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.nearBlack,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.white,
                                    width: 2.5,
                                  ),
                                ),
                              ),
                            ),
                          for (final loc in mapState.memberLocations)
                            Marker(
                              point: LatLng(loc.latitude, loc.longitude),
                              width: 28,
                              height: 28,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.statusSafe,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.white,
                                    width: 2.5,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    loc.fullName.isNotEmpty
                                        ? loc.fullName[0].toUpperCase()
                                        : '?',
                                    style: const TextStyle(
                                      color: AppColors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                // Top floating status pill & expand CTA
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: scheme.outline),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                mapState.isSharingLive
                                    ? Icons.location_on_rounded
                                    : Icons.location_off_outlined,
                                size: 13,
                                color: mapState.isSharingLive
                                    ? context.statusColors.safe
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  mapState.isSharingLive
                                      ? 'Live E2EE GPS'
                                      : (mapState.myRealFix != null
                                          ? 'Local GPS'
                                          : 'GPS Standby'),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.nearBlack.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Expand',
                              style: TextStyle(
                                color: AppColors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(width: 4),
                            Icon(
                              Icons.open_in_full_rounded,
                              size: 12,
                              color: AppColors.white,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Clean footer metadata bar
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(top: BorderSide(color: scheme.outline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Live Map & Safe Zones',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            mapState.isSharingLive
                                ? 'Sharing encrypted GPS • $pinCount live ${pinCount == 1 ? 'pin' : 'pins'}'
                                : (pinCount > 0
                                    ? '$pinCount circle ${pinCount == 1 ? 'member' : 'members'} visible • ${mapState.zones.length} safe ${mapState.zones.length == 1 ? 'zone' : 'zones'}'
                                    : 'Tap to view live map, draw safe zones, or start a journey'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (mapState.activeTrip != null) ...[
                  const SizedBox(height: 10),
                  SpStatusPill(
                    label:
                        'Journey: ${mapState.activeTrip!.originZoneName} → ${mapState.activeTrip!.destinationZoneName}',
                    icon: Icons.route_outlined,
                    tone: SpTone.safe,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
