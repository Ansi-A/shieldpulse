import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../circles/domain/circle_models.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../safety/domain/safety_decision_engine.dart';
import '../../data/cached_osm_tile_provider.dart';
import '../../domain/encrypted_location_models.dart';
import '../../domain/safe_zone_models.dart';
import '../encrypted_map_controller.dart';

class EncryptedMapScreen extends ConsumerStatefulWidget {
  const EncryptedMapScreen({super.key});

  @override
  ConsumerState<EncryptedMapScreen> createState() => _EncryptedMapScreenState();
}

class _EncryptedMapScreenState extends ConsumerState<EncryptedMapScreen>
    with WidgetsBindingObserver {
  final MapController _mapController = MapController();
  final CachedOsmTileProvider _tileProvider = CachedOsmTileProvider();
  bool _hasCenteredInitialFix = false;

  // Interactive Safe Zone boundary drawing state
  bool _isDrawingZone = false;
  ZoneShapeType _drawShape = ZoneShapeType.polygon;
  final List<LatLng> _draftPolygonPoints = [];
  LatLng? _draftCircleCenter;
  double _draftCircleRadiusMeters = 250;

  // Bottom drawer tab: 0 = Members, 1 = Safe Zones, 2 = Encrypted Alerts
  int _bottomTabIndex = 0;

  // Map overlay controls (Spec §11)
  bool _showSafeZoneOverlays = true;
  bool _showAccuracyRings = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(
      () => ref.read(encryptedMapControllerProvider.notifier).initialize(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(encryptedMapControllerProvider.notifier).checkGpsAvailability();
    }
  }

  void _focusLatLng(double lat, double lng, {double zoom = 16}) {
    _mapController.move(LatLng(lat, lng), zoom);
  }

  void _showMemberDetailSheet(
    BuildContext context,
    DecryptedMemberLocation loc,
    DateTime nowUtc,
  ) {
    SpHaptics.selection();
    final freshness = loc.freshnessAt(nowUtc);
    final isSmsPin = loc.isOfflineSmsPin;
    final (freshLabel, freshTone) = isSmsPin
        ? ('Cellular Locate • Arrived Offline', SpTone.attention)
        : switch (freshness) {
            LocationFreshness.live => ('Live GPS', SpTone.safe),
            LocationFreshness.stale => ('Stale location', SpTone.attention),
            LocationFreshness.offline => ('Location unavailable', SpTone.offline),
          };

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SpSheetHeader(
                  title: loc.fullName,
                  subtitle: 'Updated ${loc.relativeAgeLabel(nowUtc)}',
                ),
                const SizedBox(height: 16),
                SpSurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SpAvatar(
                            name: loc.fullName,
                            radius: 22,
                            statusTone: freshTone,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  loc.fullName,
                                  style: Theme.of(sheetCtx).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isSmsPin
                                      ? 'Source: GSM SMS snapshot (accuracy unavailable)'
                                      : 'GPS accuracy: ±${loc.accuracyMeters.round()} m',
                                  style: Theme.of(sheetCtx).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          SpStatusPill(
                            label: freshLabel,
                            icon: Icons.my_location_outlined,
                            tone: freshTone,
                          ),
                          if (loc.travelMode != TravelMode.unknown)
                            SpStatusPill(
                              label: loc.speedKmh != null && loc.speedKmh! >= 1
                                  ? '${loc.travelMode.label} (~${loc.speedKmh!.round()} km/h)'
                                  : loc.travelMode.label,
                              icon: Icons.directions_car_outlined,
                              tone: SpTone.neutral,
                            ),
                          SpStatusPill(
                            label: isSmsPin
                                ? 'Plaintext GSM SMS (not E2EE)'
                                : 'End-to-end encrypted',
                            icon: isSmsPin
                                ? Icons.sms_outlined
                                : Icons.lock_outline_rounded,
                            tone: isSmsPin ? SpTone.attention : SpTone.neutral,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    _focusLatLng(loc.latitude, loc.longitude);
                  },
                  icon: const Icon(Icons.center_focus_strong_rounded, size: 18),
                  label: const Text('Center on map'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _startDrawingMode() {
    setState(() {
      _isDrawingZone = true;
      _draftPolygonPoints.clear();
      _draftCircleCenter = null;
    });
  }

  void _cancelDrawingMode() {
    setState(() {
      _isDrawingZone = false;
      _draftPolygonPoints.clear();
      _draftCircleCenter = null;
    });
  }

  void _onMapTap(TapPosition tapPosition, LatLng point) {
    if (!_isDrawingZone) return;
    SpHaptics.light();
    setState(() {
      if (_drawShape == ZoneShapeType.polygon) {
        _draftPolygonPoints.add(point);
      } else {
        _draftCircleCenter = point;
      }
    });
  }

  bool get _canSaveDraftZone {
    if (_drawShape == ZoneShapeType.polygon) {
      return _draftPolygonPoints.length >= 3;
    }
    return _draftCircleCenter != null;
  }

  Future<void> _openSaveZoneDialog() async {
    if (!_canSaveDraftZone) return;

    final result = await showDialog<_ZoneMetadataResult>(
      context: context,
      builder: (_) => const _SaveSafeZoneDialog(),
    );
    if (result == null || !mounted) return;

    final ok =
        await ref.read(encryptedMapControllerProvider.notifier).createSafeZone(
              name: result.name,
              shapeType: _drawShape,
              centerLatitude: _drawShape == ZoneShapeType.circle
                  ? _draftCircleCenter!.latitude
                  : null,
              centerLongitude: _drawShape == ZoneShapeType.circle
                  ? _draftCircleCenter!.longitude
                  : null,
              radiusMeters: _drawShape == ZoneShapeType.circle
                  ? _draftCircleRadiusMeters
                  : null,
              polygonPoints: _drawShape == ZoneShapeType.polygon
                  ? _draftPolygonPoints
                      .map(
                        (p) => SafeZonePoint(
                          latitude: p.latitude,
                          longitude: p.longitude,
                        ),
                      )
                      .toList(growable: false)
                  : const [],
              notifyOnEnter: result.notifyOnEnter,
              notifyOnExit: result.notifyOnExit,
            );

    if (ok && mounted) {
      _cancelDrawingMode();
      setState(() => _bottomTabIndex = 1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Encrypted safe zone "${result.name}" saved with AES-256-GCM.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openStartTripDialog(List<SafeZoneDefinition> zones) async {
    if (zones.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Draw at least 2 Safe Zones first (e.g. Origin University & Destination Institute).',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final selection = await showDialog<(SafeZoneDefinition, SafeZoneDefinition)>(
      context: context,
      builder: (_) => _StartTripDialog(zones: zones),
    );
    if (selection == null || !mounted) return;

    await ref
        .read(encryptedMapControllerProvider.notifier)
        .startMonitoredTrip(
          origin: selection.$1,
          destination: selection.$2,
        );
  }

  @override
  Widget build(BuildContext context) {
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final mapState = ref.watch(encryptedMapControllerProvider);
    final mapNotifier = ref.read(encryptedMapControllerProvider.notifier);
    final syncStatus = ref.watch(realtimeSyncControllerProvider);

    final syncedCircles = (circlesAsync.valueOrNull ?? const [])
        .where((c) => c.isActive && c.keyStatus == CircleKeyStatus.synced)
        .toList(growable: false);

    if (syncedCircles.isNotEmpty &&
        (mapState.selectedCircleId == null ||
            !syncedCircles.any((c) => c.id == mapState.selectedCircleId))) {
      Future.microtask(() => mapNotifier.selectCircle(syncedCircles.first.id));
    }

    final primaryPoint = _resolvePrimaryPoint(mapState);
    if (primaryPoint != null && !_hasCenteredInitialFix) {
      _hasCenteredInitialFix = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusLatLng(primaryPoint.latitude, primaryPoint.longitude);
        }
      });
    } else if (primaryPoint == null) {
      _hasCenteredInitialFix = false;
    }

    final nowUtc = DateTime.now().toUtc();
    final hasSyncedCircles = syncedCircles.isNotEmpty;
    // Always plot the user's own pin from fresh local `myRealFix` (matching
    // Home Map 1:1) so Home and Zones NEVER disagree on your location.
    final showLocalSelfPin = mapState.myRealFix != null;
    // Always render the interactive OpenStreetMap (even in Solo Mode with 0 circles).
    // No user marker is EVER fabricated unless a real device GNSS fix exists!
    final initialMapCenter = primaryPoint ??
        _firstZoneCenter(mapState.zones) ??
        const LatLng(33.6844, 73.0479);

    final mapAppBar = AppBar(
      title: Text(_isDrawingZone ? 'Draw Safe Zone' : 'Safe Zones & Trips'),
        actions: [
          if (!_isDrawingZone) ...[
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _LiveSyncDot(status: syncStatus),
              ),
            ),
            IconButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (sheetCtx) => StatefulBuilder(
                    builder: (sheetCtx, setSheetState) => SafeArea(
                      top: false,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
                        ),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Map overlays',
                                style: Theme.of(sheetCtx).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 12),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Safe zone boundaries'),
                                subtitle: const Text(
                                  'Show drawn polygons, circles, and labels',
                                ),
                                value: _showSafeZoneOverlays,
                                onChanged: (v) {
                                  setState(() => _showSafeZoneOverlays = v);
                                  setSheetState(() {});
                                },
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('GPS accuracy rings'),
                                subtitle: const Text(
                                  'Show real GNSS uncertainty radius per member',
                                ),
                                value: _showAccuracyRings,
                                onChanged: (v) {
                                  setState(() => _showAccuracyRings = v);
                                  setSheetState(() {});
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.layers_outlined),
              tooltip: 'Map overlays',
            ),
            IconButton(
              onPressed: mapState.selectedCircleId == null
                  ? null
                  : () {
                      mapNotifier.refreshMemberLocations();
                      mapNotifier.refreshZonesAndAlerts();
                    },
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Sync map & zones now',
            ),
          ] else
            TextButton(
              onPressed: _cancelDrawingMode,
              child: const Text('Cancel'),
            ),
        ],
      );
    final controlsHeader = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
          if (!hasSyncedCircles)
            // Solo Mode Header Bar: Map stays visible at all times even when it's just you!
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your Private Map',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mapState.myRealFix != null
                              ? 'Only you can see this map (±${mapState.myRealFix!.accuracyMeters.round()}m). Connect a circle whenever you are ready to share.'
                              : 'Only you can see this map. Tap Locate to center on yourself, or connect a circle when ready.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => context.go('/circles'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: const Text('Circles'),
                  ),
                ],
              ),
            )
          else
            // Circle Mode Control Bar — Light-first Google monochrome surface
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_isDrawingZone) ...[
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 38,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: syncedCircles.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (context, index) {
                                final circle = syncedCircles[index];
                                final selected =
                                    circle.id == mapState.selectedCircleId;
                                final scheme = Theme.of(context).colorScheme;
                                return ChoiceChip(
                                  label: Text(circle.name),
                                  selected: selected,
                                  onSelected: (_) =>
                                      mapNotifier.selectCircle(circle.id),
                                  selectedColor: scheme.primary,
                                  backgroundColor: scheme.surfaceContainer,
                                  labelStyle: TextStyle(
                                    color: selected
                                        ? scheme.onPrimary
                                        : scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                  side: BorderSide(
                                    color: selected
                                        ? scheme.primary
                                        : scheme.outline,
                                  ),
                                  showCheckmark: false,
                                );
                              },
                            ),
                          ),
                        ),
                        if (mapState.selectedCircleId != null) ...[
                          const SizedBox(width: 6),
                          IconButton.outlined(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => context.push(
                              '/circles/${mapState.selectedCircleId}',
                            ),
                            icon: const Icon(Icons.qr_code_2_rounded, size: 19),
                            tooltip: 'Circle QR & encryption keys',
                          ),
                        ],
                      ],
                    ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    SafetyStatusBadge(
                                      status: mapState.isSharingLive
                                          ? SafetyStatus.safe
                                          : SafetyStatus.offline,
                                      label: mapState.isSharingLive
                                          ? 'Live E2EE GPS'
                                          : 'GPS Standby',
                                    ),
                                    if (syncedCircles
                                        .where(
                                          (c) =>
                                              c.id ==
                                              mapState.selectedCircleId,
                                        )
                                        .firstOrNull case final activeCircle?)
                                      SpStatusPill(
                                        label:
                                            'Key v${activeCircle.keyVersion}',
                                        icon: Icons.key_outlined,
                                        tone: SpTone.safe,
                                      ),
                                    if (mapState.isSharingLive &&
                                        mapState.myGpsQualityProb != null)
                                      SpStatusPill(
                                        label: mapState.myGpsReliable == false
                                            ? 'Drift filtered'
                                            : 'GPS ${(mapState.myGpsQualityProb! * 100).round()}%',
                                        icon: Icons.verified_outlined,
                                        tone: mapState.myGpsReliable == false
                                            ? SpTone.attention
                                            : SpTone.safe,
                                      ),
                                    if (mapState.isSharingLive &&
                                        mapState.myTravelMode !=
                                            TravelMode.unknown)
                                      _TravelModePill(
                                        mode: mapState.myTravelMode,
                                        speedKmh: mapState.mySpeedKmh,
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (mapState.isBusy)
                                const ShieldPulseLoader(size: 22)
                              else
                                Switch(
                                  value: mapState.isSharingLive,
                                  onChanged: (enabled) {
                                    if (enabled) {
                                      mapNotifier.startLiveSharing();
                                    } else {
                                      mapNotifier.stopLiveSharing();
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Quick Actions: Draw Safe Zone + Start Origin->Destination Trip
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final textScale =
                                MediaQuery.textScalerOf(context).scale(1.0);
                            final drawBtn = OutlinedButton.icon(
                              onPressed: _startDrawingMode,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 40),
                              ),
                              icon: const Icon(
                                Icons.polyline_rounded,
                                size: 17,
                              ),
                              label: const Text('Draw Zone'),
                            );
                            final tripBtn = OutlinedButton.icon(
                              onPressed: () =>
                                  _openStartTripDialog(mapState.zones),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 40),
                              ),
                              icon: const Icon(
                                Icons.route_rounded,
                                size: 17,
                              ),
                              label: const Text('Start Trip'),
                            );
                            if (constraints.maxWidth < 310 || textScale > 1.3) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  drawBtn,
                                  const SizedBox(height: 8),
                                  tripBtn,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: drawBtn),
                                const SizedBox(width: 10),
                                Expanded(child: tripBtn),
                              ],
                            );
                          },
                        ),
                      ] else ...[
                        // Interactive Boundary Drawing Toolbar
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ChoiceChip(
                              label: const Text('Polygon'),
                              selected: _drawShape == ZoneShapeType.polygon,
                              onSelected: (_) => setState(() {
                                _drawShape = ZoneShapeType.polygon;
                                _draftCircleCenter = null;
                              }),
                              showCheckmark: false,
                            ),
                            ChoiceChip(
                              label: const Text('Circle Range'),
                              selected: _drawShape == ZoneShapeType.circle,
                              onSelected: (_) => setState(() {
                                _drawShape = ZoneShapeType.circle;
                                _draftPolygonPoints.clear();
                              }),
                              showCheckmark: false,
                            ),
                            if (_drawShape == ZoneShapeType.polygon &&
                                _draftPolygonPoints.isNotEmpty)
                              IconButton(
                                onPressed: () => setState(
                                  () => _draftPolygonPoints.removeLast(),
                                ),
                                icon: const Icon(Icons.undo_rounded),
                                tooltip: 'Undo last point',
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _drawShape == ZoneShapeType.polygon
                              ? 'Tap 3+ corners around the boundary on the map (${_draftPolygonPoints.length} points placed).'
                              : _draftCircleCenter == null
                                  ? 'Tap the center of the area on the map, then adjust radius.'
                                  : 'Radius: ${_draftCircleRadiusMeters.round()} meters',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (_drawShape == ZoneShapeType.circle)
                          Slider(
                            value: _draftCircleRadiusMeters,
                            min: 100,
                            max: 2000,
                            divisions: 19,
                            activeColor: AppColors.primaryBlueLight,
                            onChanged: (v) =>
                                setState(() => _draftCircleRadiusMeters = v),
                          ),
                        const SizedBox(height: 4),
                        FilledButton.icon(
                          onPressed:
                              _canSaveDraftZone ? _openSaveZoneDialog : null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(42),
                          ),
                          icon: const Icon(Icons.lock_outline_rounded, size: 18),
                          label: const Text('Encrypt & Save Safe Zone'),
                        ),
                      ],
                    ],
                  ),
                ),

                // Active Monitored Trip Banner (Origin -> Destination)
                if (mapState.activeTrip != null && !_isDrawingZone)
                  _ActiveTripBanner(
                    trip: mapState.activeTrip!,
                    onCancel: mapNotifier.cancelMonitoredTrip,
                  ),

                // Real Android Permission / GPS Service Banner
                if (!_isDrawingZone &&
                    mapState.availability != LocationAvailability.ready &&
                    mapState.availability != LocationAvailability.checking)
                  _GpsPermissionBanner(
                    availability: mapState.availability,
                    onRequestPermission: mapNotifier.requestLocationPermission,
                    onOpenLocationSettings: mapNotifier.openLocationSettings,
                    onOpenAppSettings: mapNotifier.openAppSettings,
                  ),

                if (mapState.errorMessage != null)
                  Container(
                    width: double.infinity,
                    color: AppColors.statusEmergencyContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      mapState.errorMessage!,
                      style: const TextStyle(
                        color: Color(0xFF991B1B),
                        fontSize: 12.5,
                      ),
                    ),
                  ),
      ],
    );

    final mapViewport = Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: initialMapCenter,
            initialZoom: primaryPoint != null ? 15.5 : 13.0,
            minZoom: 3,
            maxZoom: 19,
            onTap: _onMapTap,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.shieldpulse.shieldpulse_app',
              tileProvider: _tileProvider,
              keepBuffer: 3,
              panBuffer: 1,
            ),
                                // Saved & Draft Polygon Safe Zones
                                PolygonLayer(
                                  polygons: [
                                    if (_showSafeZoneOverlays)
                                      for (final z in mapState.zones)
                                        if (z.shapeType ==
                                                ZoneShapeType.polygon &&
                                            z.polygonPoints.length >= 3)
                                          Polygon(
                                            points: z.polygonPoints
                                                .map(
                                                  (p) => LatLng(
                                                    p.latitude,
                                                    p.longitude,
                                                  ),
                                                )
                                                .toList(growable: false),
                                            color: AppColors.primaryBlue
                                                .withValues(alpha: 0.16),
                                            borderColor: AppColors.primaryBlue,
                                            borderStrokeWidth: 2.5,
                                          ),
                                    if (_isDrawingZone &&
                                        _drawShape == ZoneShapeType.polygon &&
                                        _draftPolygonPoints.length >= 3)
                                      Polygon(
                                        points: _draftPolygonPoints,
                                        color: AppColors.statusAttention
                                            .withValues(alpha: 0.22),
                                        borderColor: AppColors.statusAttention,
                                        borderStrokeWidth: 2.5,
                                      ),
                                  ],
                                ),
                                // Saved Circle Zones, Draft Circle Zone & Real Member Accuracy Circles
                                CircleLayer(
                                  circles: [
                                    if (_showSafeZoneOverlays)
                                      for (final z in mapState.zones)
                                        if (z.shapeType ==
                                                ZoneShapeType.circle &&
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
                                            color: AppColors.primaryBlue
                                                .withValues(alpha: 0.14),
                                            borderColor: AppColors.primaryBlue,
                                            borderStrokeWidth: 2.2,
                                          ),
                                    if (_isDrawingZone &&
                                        _drawShape == ZoneShapeType.circle &&
                                        _draftCircleCenter != null)
                                      CircleMarker(
                                        point: _draftCircleCenter!,
                                        radius: _draftCircleRadiusMeters,
                                        useRadiusInMeter: true,
                                        color: AppColors.statusAttention
                                            .withValues(alpha: 0.22),
                                        borderColor: AppColors.statusAttention,
                                        borderStrokeWidth: 2.5,
                                      ),
                                    if (_showAccuracyRings && showLocalSelfPin)
                                      CircleMarker(
                                        point: LatLng(
                                          mapState.myRealFix!.latitude,
                                          mapState.myRealFix!.longitude,
                                        ),
                                        radius: mapState
                                            .myRealFix!.accuracyMeters
                                            .clamp(8.0, 250.0),
                                        useRadiusInMeter: true,
                                        color: AppColors.nearBlack
                                            .withValues(alpha: 0.12),
                                        borderColor: AppColors.nearBlack
                                            .withValues(alpha: 0.55),
                                        borderStrokeWidth: 1.5,
                                      ),
                                    if (_showAccuracyRings)
                                      for (final loc
                                          in mapState.memberLocations)
                                        CircleMarker(
                                          point: LatLng(
                                            loc.latitude,
                                            loc.longitude,
                                          ),
                                          radius: loc.accuracyMeters
                                              .clamp(8.0, 250.0),
                                          useRadiusInMeter: true,
                                          color: _freshnessColor(
                                            loc.freshnessAt(nowUtc),
                                          ).withValues(alpha: 0.16),
                                          borderColor: _freshnessColor(
                                            loc.freshnessAt(nowUtc),
                                          ).withValues(alpha: 0.65),
                                          borderStrokeWidth: 1.5,
                                        ),
                                  ],
                                ),
                                // Zone labels, draft vertices, and REAL decrypted member markers
                                MarkerLayer(
                                  markers: [
                                    if (_showSafeZoneOverlays)
                                      for (final z in mapState.zones)
                                      if (z.focalPoint != null)
                                        Marker(
                                          point: LatLng(
                                            z.focalPoint!.latitude,
                                            z.focalPoint!.longitude,
                                          ),
                                          width: 130,
                                          height: 28,
                                          child: Center(
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.primaryBlue
                                                    .withValues(alpha: 0.92),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                z.name,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: AppColors.white,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    if (_isDrawingZone)
                                      for (final pt in _draftPolygonPoints)
                                        Marker(
                                          point: pt,
                                          width: 16,
                                          height: 16,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: AppColors.statusAttention,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: AppColors.white,
                                                width: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                    if (showLocalSelfPin)
                                      Marker(
                                        point: LatLng(
                                          mapState.myRealFix!.latitude,
                                          mapState.myRealFix!.longitude,
                                        ),
                                        width: 96,
                                        height: 58,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.nearBlack,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: const Text(
                                                'You',
                                                style: TextStyle(
                                                  color: AppColors.white,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Container(
                                              width: 24,
                                              height: 24,
                                              decoration: BoxDecoration(
                                                color: AppColors.nearBlack,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: AppColors.white,
                                                  width: 2.5,
                                                ),
                                              ),
                                              child: const Icon(
                                                Icons.my_location_rounded,
                                                color: AppColors.white,
                                                size: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    for (final loc in mapState.memberLocations)
                                      if (!loc.isCurrentUser || !showLocalSelfPin)
                                        Marker(
                                        point: LatLng(
                                          loc.latitude,
                                          loc.longitude,
                                        ),
                                        width: 118,
                                        height: 66,
                                        child: GestureDetector(
                                          onTap: () => _showMemberDetailSheet(
                                            context,
                                            loc,
                                            nowUtc,
                                          ),
                                          child: _MemberMapMarker(
                                            location: loc,
                                            freshness: loc.freshnessAt(nowUtc),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            Positioned(
                              top: 10,
                              left: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.navyDeep
                                      .withValues(alpha: 0.88),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      hasSyncedCircles
                                          ? Icons.lock_rounded
                                          : Icons.shield_outlined,
                                      color: AppColors.statusSafe,
                                      size: 13,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      hasSyncedCircles
                                          ? 'Zero-Knowledge E2EE Map'
                                          : 'Local Private Map',
                                      style: const TextStyle(
                                        color: AppColors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              right: 12,
                              bottom: 12,
                              child: FloatingActionButton.small(
                                heroTag: 'recenter_map_fab',
                                backgroundColor: AppColors.navyDeep,
                                foregroundColor: AppColors.white,
                                onPressed: () async {
                                  if (primaryPoint != null) {
                                    _focusLatLng(
                                      primaryPoint.latitude,
                                      primaryPoint.longitude,
                                    );
                                  } else {
                                    final ok = await mapNotifier
                                        .locateCurrentPosition(
                                      requestIfDenied: true,
                                    );
                                    if (!mounted) return;
                                    final fix = ref
                                        .read(encryptedMapControllerProvider)
                                        .myRealFix;
                                    if (ok && fix != null) {
                                      _focusLatLng(fix.latitude, fix.longitude);
                                    }
                                  }
                                },
                                tooltip: primaryPoint != null
                                    ? 'Center on active GPS fix'
                                    : 'Find my real GPS position',
                                child: mapState.isBusy
                                    ? const ShieldPulseLoader(
                                        size: 18,
                                        showBackground: false,
                                      )
                                    : const Icon(Icons.my_location_rounded),
                              ),
                            ),
                          ],
                        );

    final bottomPanel = Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outline),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment<int>(
                    value: 0,
                    label: Text(
                      'Live (${mapState.memberLocations.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    label: Text(
                      'Zones (${mapState.zones.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  ButtonSegment<int>(
                    value: 2,
                    label: Text(
                      'Alerts (${mapState.recentAlerts.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
                selected: {_bottomTabIndex},
                onSelectionChanged: (s) =>
                    setState(() => _bottomTabIndex = s.first),
              ),
            ),
          ),
          Expanded(
            child: switch (_bottomTabIndex) {
              0 => _MembersLocationList(
                  locations: mapState.memberLocations,
                  nowUtc: nowUtc,
                  onTapLocation: (loc) => _showMemberDetailSheet(
                    context,
                    loc,
                    nowUtc,
                  ),
                ),
              1 => _SafeZonesList(
                  zones: mapState.zones,
                  onFocusZone: (zone) {
                    final fp = zone.focalPoint;
                    if (fp != null) {
                      _focusLatLng(fp.latitude, fp.longitude);
                    }
                  },
                  onDeleteZone: mapNotifier.deleteSafeZone,
                ),
              _ => _DecryptedAlertsList(
                  alerts: mapState.recentAlerts,
                ),
            },
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: mapAppBar,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isLandscapeSplit =
              constraints.maxHeight < 480 && constraints.maxWidth >= 560;
          if (isLandscapeSplit) {
            return Row(
              children: [
                Expanded(flex: 6, child: mapViewport),
                Expanded(
                  flex: 5,
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    ),
                    child: Column(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: hasSyncedCircles && !_isDrawingZone
                                ? constraints.maxHeight * 0.52
                                : constraints.maxHeight,
                          ),
                          child: SingleChildScrollView(child: controlsHeader),
                        ),
                        if (!_isDrawingZone && hasSyncedCircles)
                          Expanded(child: bottomPanel),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.44,
                ),
                child: SingleChildScrollView(child: controlsHeader),
              ),
              Expanded(
                flex: hasSyncedCircles && !_isDrawingZone ? 6 : 1,
                child: mapViewport,
              ),
              if (!_isDrawingZone && hasSyncedCircles)
                Expanded(flex: 4, child: bottomPanel),
            ],
          );
        },
      ),
    );
  }

  LatLng? _resolvePrimaryPoint(EncryptedMapState state) {
    if (state.myRealFix != null) {
      return LatLng(state.myRealFix!.latitude, state.myRealFix!.longitude);
    }
    if (state.memberLocations.isNotEmpty) {
      final first = state.memberLocations.first;
      return LatLng(first.latitude, first.longitude);
    }
    return null;
  }

  LatLng? _firstZoneCenter(List<SafeZoneDefinition> zones) {
    for (final z in zones) {
      final fp = z.focalPoint;
      if (fp != null) return LatLng(fp.latitude, fp.longitude);
    }
    return null;
  }

  Color _freshnessColor(LocationFreshness freshness) {
    return switch (freshness) {
      LocationFreshness.live => AppColors.statusSafe,
      LocationFreshness.stale => AppColors.statusAttention,
      LocationFreshness.offline => AppColors.statusOffline,
    };
  }
}

class _ZoneMetadataResult {
  const _ZoneMetadataResult({
    required this.name,
    required this.notifyOnEnter,
    required this.notifyOnExit,
  });

  final String name;
  final bool notifyOnEnter;
  final bool notifyOnExit;
}

class _SaveSafeZoneDialog extends StatefulWidget {
  const _SaveSafeZoneDialog();

  @override
  State<_SaveSafeZoneDialog> createState() => _SaveSafeZoneDialogState();
}

class _SaveSafeZoneDialogState extends State<_SaveSafeZoneDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  bool _notifyOnExit = true;
  bool _notifyOnEnter = true;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Save Encrypted Safe Zone'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Zone Name',
                  hintText: 'e.g. NUTECH University, Home, Institute',
                  prefixIcon: Icon(Icons.place_outlined),
                ),
                validator: (v) =>
                    (v?.trim().length ?? 0) < 2 ? 'Enter a zone name.' : null,
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Alert when leaving zone'),
                value: _notifyOnExit,
                onChanged: (v) => setState(() => _notifyOnExit = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Alert when arriving at zone'),
                value: _notifyOnEnter,
                onChanged: (v) => setState(() => _notifyOnEnter = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.of(context).pop(
              _ZoneMetadataResult(
                name: _nameController.text.trim(),
                notifyOnEnter: _notifyOnEnter,
                notifyOnExit: _notifyOnExit,
              ),
            );
          },
          style: FilledButton.styleFrom(minimumSize: const Size(100, 42)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _StartTripDialog extends StatefulWidget {
  const _StartTripDialog({required this.zones});

  final List<SafeZoneDefinition> zones;

  @override
  State<_StartTripDialog> createState() => _StartTripDialogState();
}

class _StartTripDialogState extends State<_StartTripDialog> {
  late SafeZoneDefinition _origin;
  late SafeZoneDefinition _destination;

  @override
  void initState() {
    super.initState();
    _origin = widget.zones.first;
    _destination = widget.zones.length > 1 ? widget.zones[1] : widget.zones.first;
  }

  @override
  Widget build(BuildContext context) {
    final sameZone = _origin.id == _destination.id;
    return AlertDialog(
      scrollable: true,
      title: const Text('Start Monitored Trip'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your circle will receive encrypted notifications on departure from Origin and arrival at Destination.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _origin.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Origin Zone (Depart From)',
                prefixIcon: Icon(Icons.trip_origin_rounded),
              ),
              items: [
                for (final z in widget.zones)
                  DropdownMenuItem(value: z.id, child: Text(z.name)),
              ],
              onChanged: (id) {
                if (id == null) return;
                setState(
                  () => _origin = widget.zones.firstWhere((z) => z.id == id),
                );
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _destination.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Destination Zone (Arrive At)',
                prefixIcon: Icon(Icons.flag_outlined),
              ),
              items: [
                for (final z in widget.zones)
                  DropdownMenuItem(value: z.id, child: Text(z.name)),
              ],
              onChanged: (id) {
                if (id == null) return;
                setState(
                  () =>
                      _destination = widget.zones.firstWhere((z) => z.id == id),
                );
              },
            ),
            if (sameZone) ...[
              const SizedBox(height: 8),
              const Text(
                'Select two different zones for Origin and Destination.',
                style:
                    TextStyle(color: AppColors.statusEmergency, fontSize: 12.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: sameZone
              ? null
              : () => Navigator.of(context).pop((_origin, _destination)),
          style: FilledButton.styleFrom(minimumSize: const Size(110, 42)),
          child: const Text('Start Trip'),
        ),
      ],
    );
  }
}

class _ActiveTripBanner extends StatelessWidget {
  const _ActiveTripBanner({
    required this.trip,
    required this.onCancel,
  });

  final MonitoredTrip trip;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = trip.hasArrivedDestination
        ? AppColors.statusSafeContainer
        : scheme.surfaceContainerLow;
    final fg = trip.hasArrivedDestination
        ? const Color(0xFF166534)
        : scheme.onSurface;
    final statusText = trip.hasArrivedDestination
        ? 'Arrived safely at ${trip.destinationZoneName}!'
        : trip.hasDepartedOrigin
            ? 'En route: Left ${trip.originZoneName} → ${trip.destinationZoneName}'
            : 'Trip armed: ${trip.originZoneName} → ${trip.destinationZoneName}';

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: scheme.outline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(
            trip.hasArrivedDestination
                ? Icons.check_circle_rounded
                : Icons.route_rounded,
            color: fg,
            size: 19,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              statusText,
              style: TextStyle(
                color: fg,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ),
          TextButton(
            onPressed: onCancel,
            child: Text(trip.hasArrivedDestination ? 'Done' : 'End'),
          ),
        ],
      ),
    );
  }
}

class _MembersLocationList extends StatelessWidget {
  const _MembersLocationList({
    required this.locations,
    required this.nowUtc,
    required this.onTapLocation,
  });

  final List<DecryptedMemberLocation> locations;
  final DateTime nowUtc;
  final ValueChanged<DecryptedMemberLocation> onTapLocation;

  @override
  Widget build(BuildContext context) {
    if (locations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No circle members are broadcasting live encrypted GPS right now.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      itemCount: locations.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final loc = locations[index];
        final freshness = loc.freshnessAt(nowUtc);
        final ageLabel = loc.relativeAgeLabel(nowUtc);
        final avatarTone = switch (freshness) {
          LocationFreshness.live => SpTone.safe,
          LocationFreshness.stale => SpTone.attention,
          LocationFreshness.offline => SpTone.offline,
        };
        final travelText = loc.travelMode != TravelMode.unknown
            ? ' • ${loc.travelMode.label}${loc.speedKmh != null && loc.travelMode == TravelMode.driving ? ' (${loc.speedKmh!.round()} km/h)' : ''}'
            : '';

        return SpSurfaceCard(
          onTap: () => onTapLocation(loc),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              SpAvatar(
                name: loc.fullName,
                radius: 20,
                statusTone: avatarTone,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${loc.fullName}${loc.isCurrentUser ? ' (You)' : ''}',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '±${loc.accuracyMeters.round()}m • $ageLabel$travelText',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SafetyStatusBadge(
                status: loc.safetyStatusAt(nowUtc),
                label: switch (freshness) {
                  LocationFreshness.live => 'Live',
                  LocationFreshness.stale => 'Stale',
                  LocationFreshness.offline => 'Offline',
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SafeZonesList extends StatelessWidget {
  const _SafeZonesList({
    required this.zones,
    required this.onFocusZone,
    required this.onDeleteZone,
  });

  final List<SafeZoneDefinition> zones;
  final ValueChanged<SafeZoneDefinition> onFocusZone;
  final ValueChanged<String> onDeleteZone;

  @override
  Widget build(BuildContext context) {
    if (zones.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No Safe Zones yet. Tap "Draw Zone" above to draw a custom boundary around a university, home, or destination.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      itemCount: zones.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final zone = zones[index];
        final shapeSummary = zone.shapeType == ZoneShapeType.polygon
            ? 'Polygon (${zone.polygonPoints.length} pts)'
            : 'Circle (${zone.radiusMeters?.round() ?? 0}m)';
        final rules = [
          if (zone.notifyOnExit) 'Exit alert',
          if (zone.notifyOnEnter) 'Arrival alert',
        ].join(' • ');

        final scheme = Theme.of(context).colorScheme;
        return SpSurfaceCard(
          onTap: () => onFocusZone(zone),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outline),
                ),
                child: Icon(
                  zone.shapeType == ZoneShapeType.polygon
                      ? Icons.polyline_rounded
                      : Icons.radar_rounded,
                  color: scheme.onSurface,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zone.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$shapeSummary${rules.isNotEmpty ? ' • $rules' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => onDeleteZone(zone.id),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.statusEmergency,
                  size: 20,
                ),
                tooltip: 'Delete safe zone',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DecryptedAlertsList extends StatelessWidget {
  const _DecryptedAlertsList({required this.alerts});

  final List<DecryptedCircleAlert> alerts;

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No encrypted zone or driving alerts yet. Alerts are decrypted on-device before triggering Android notifications.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      itemCount: alerts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final alert = alerts[index];
        final isDriving = alert.eventType == 'driving_started';
        final isExit = alert.eventType.contains('exit') ||
            alert.eventType.contains('depart');
        final scheme = Theme.of(context).colorScheme;
        return SpSurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  isDriving
                      ? Icons.directions_car_rounded
                      : isExit
                          ? Icons.logout_rounded
                          : Icons.place_rounded,
                  size: 18,
                  color: isExit
                      ? AppColors.statusAttention
                      : isDriving
                          ? scheme.onSurface
                          : AppColors.statusSafe,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      alert.title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      alert.body,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TravelModePill extends StatelessWidget {
  const _TravelModePill({required this.mode, this.speedKmh});

  final TravelMode mode;
  final double? speedKmh;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (mode) {
      TravelMode.driving => Icons.directions_car_rounded,
      TravelMode.cycling => Icons.directions_bike_rounded,
      TravelMode.walking => Icons.directions_walk_rounded,
      _ => Icons.accessibility_new_rounded,
    };
    final text = mode == TravelMode.driving && speedKmh != null
        ? 'Driving • ${speedKmh!.round()} km/h'
        : mode.label;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurface),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveSyncDot extends StatelessWidget {
  const _LiveSyncDot({required this.status});

  final RealtimeSyncStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: switch (status) {
                RealtimeSyncStatus.connected => AppColors.statusSafe,
                RealtimeSyncStatus.connecting => AppColors.statusAttention,
                RealtimeSyncStatus.disconnected => AppColors.statusOffline,
              },
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            switch (status) {
              RealtimeSyncStatus.connected => 'Live',
              RealtimeSyncStatus.connecting => 'Syncing',
              RealtimeSyncStatus.disconnected => 'Offline',
            },
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _MemberMapMarker extends StatelessWidget {
  const _MemberMapMarker({
    required this.location,
    required this.freshness,
  });

  final DecryptedMemberLocation location;
  final LocationFreshness freshness;

  @override
  Widget build(BuildContext context) {
    final color = switch (freshness) {
      LocationFreshness.live => AppColors.statusSafe,
      LocationFreshness.stale => AppColors.statusAttention,
      LocationFreshness.offline => AppColors.statusOffline,
    };
    final shortName =
        location.isCurrentUser ? 'You' : location.fullName.split(' ').first;
    final tag = location.travelMode == TravelMode.driving
        ? '$shortName • Car'
        : shortName;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.navyDeep,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            tag,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.white, width: 2.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Center(
            child: Icon(
              location.travelMode == TravelMode.driving
                  ? Icons.directions_car_rounded
                  : Icons.person_rounded,
              color: AppColors.white,
              size: 15,
            ),
          ),
        ),
      ],
    );
  }
}

class _GpsPermissionBanner extends StatelessWidget {
  const _GpsPermissionBanner({
    required this.availability,
    required this.onRequestPermission,
    required this.onOpenLocationSettings,
    required this.onOpenAppSettings,
  });

  final LocationAvailability availability;
  final VoidCallback onRequestPermission;
  final VoidCallback onOpenLocationSettings;
  final VoidCallback onOpenAppSettings;

  @override
  Widget build(BuildContext context) {
    final (String text, String actionLabel, VoidCallback action) =
        switch (availability) {
      LocationAvailability.serviceDisabled => (
          'Android Location (GPS) is turned off.',
          'Enable GPS',
          onOpenLocationSettings,
        ),
      LocationAvailability.permissionDeniedForever => (
          'Location permission is permanently denied in Android settings.',
          'App Settings',
          onOpenAppSettings,
        ),
      _ => (
          'Location permission is required to read real GNSS fixes.',
          'Allow GPS',
          onRequestPermission,
        ),
    };

    return Container(
      width: double.infinity,
      color: AppColors.statusAttentionContainer,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          const Icon(
            Icons.gps_off_rounded,
            color: AppColors.statusAttention,
            size: 19,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFF92400E),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: action,
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}
