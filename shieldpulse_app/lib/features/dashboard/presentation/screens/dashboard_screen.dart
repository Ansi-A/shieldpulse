import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/realtime_sync_service.dart';
import '../../../../core/notifications/local_notification_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../activity/presentation/widgets/pulse_moment_sheet.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../../circles/domain/circle_models.dart';
import '../../../circles/presentation/circles_controller.dart';
import '../../../maps/data/cached_osm_tile_provider.dart';
import '../../../maps/domain/encrypted_location_models.dart';
import '../../../maps/domain/safe_zone_models.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../maps/presentation/widgets/offline_location_ping_dialog.dart';
import '../../../safety/domain/safety_event_models.dart';
import '../../../safety/presentation/safety_controller.dart';
import '../../../safety/presentation/widgets/sos_countdown_modal.dart';

/// Precision-engineered, Life360-style full-screen map hub for ShieldPulse.
///
/// Layout:
/// - Edge-to-edge full-color OpenStreetMap `flutter_map` (zero API key required)
/// - Single tappable [ShieldPulseLogo] top-left + subtle live encryption pill top-right
/// - Floating right-edge map controls (Recenter, Expand/Collapse sheet, Safe Zones & Trips)
/// - Snapping `DraggableScrollableSheet` (Compact 0.22 ↔ Half 0.48 ↔ Full 0.88)
///   with prominent 1-tap SOS (3s animated countdown modal), swipeable independent
///   SOS carousel + collapsible acknowledged tray (swipe-to-hide), interactive GPS
///   toggle, and compact member cards with real encrypted battery %.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with TickerProviderStateMixin {
  static const double _compactSnap = 0.22;
  static const double _halfSnap = 0.48;
  static const double _fullSnap = 0.88;
  static const LatLng _fallbackCenter = LatLng(33.6844, 73.0479);
  static const String _osmTileUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  final MapController _mapController = MapController();
  final CachedOsmTileProvider _tileProvider = CachedOsmTileProvider();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final PageController _sosPageController =
      PageController(viewportFraction: 0.94);
  AnimationController? _mapMoveController;
  AnimationController? _pinGlideController;
  final ValueNotifier<int> _pinGlideTick = ValueNotifier<int>(0);
  bool _pinGlideScheduled = false;
  final Map<String, LatLng> _displayedPoints = <String, LatLng>{};
  final Map<String, LatLng> _glideFrom = <String, LatLng>{};
  final Map<String, LatLng> _glideTo = <String, LatLng>{};
  Timer? _checkInResetTimer;
  bool _checkInJustSent = false;
  final Set<String> _locallyAcknowledgedIds = <String>{};
  final Set<String> _dismissedAcknowledgedIds = <String>{};
  bool _showAcknowledgedDrawer = false;
  int _activeSosPage = 0;
  bool _isMapExpanded = false;
  bool _hasAutoCentered = false;

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_handleSheetChanged);
  }

  void _handleSheetChanged() {
    if (!_sheetController.isAttached) return;
    final expanded = _sheetController.size <= 0.28;
    if (expanded != _isMapExpanded && mounted) {
      setState(() => _isMapExpanded = expanded);
    }
  }

  @override
  void dispose() {
    _checkInResetTimer?.cancel();
    _mapMoveController?.dispose();
    _pinGlideController?.dispose();
    _pinGlideTick.dispose();
    _sheetController.removeListener(_handleSheetChanged);
    _sheetController.dispose();
    _sosPageController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  String _formatRelativeTime(DateTime utcTime) {
    final diff = DateTime.now().toUtc().difference(utcTime.toUtc());
    if (diff.inSeconds < 45) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  String _firstNameOf(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Member';
    return trimmed.split(RegExp(r'\s+')).first;
  }

  void _toggleMapExpand() {
    HapticFeedback.lightImpact();
    if (!_sheetController.isAttached) return;
    final target = _isMapExpanded ? _halfSnap : _compactSnap;
    _sheetController.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _recenterMap(LatLng? target) {
    HapticFeedback.lightImpact();
    if (target == null) {
      ref.read(encryptedMapControllerProvider.notifier).initialize();
      return;
    }
    _animateMapMove(target, 15.0);
  }

  void _animateMapMove(LatLng dest, double destZoom) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      try {
        _mapController.move(dest, destZoom);
      } catch (_) {}
      return;
    }
    try {
      final camera = _mapController.camera;
      final latTween = Tween<double>(
        begin: camera.center.latitude,
        end: dest.latitude,
      );
      final lngTween = Tween<double>(
        begin: camera.center.longitude,
        end: dest.longitude,
      );
      final zoomTween = Tween<double>(
        begin: camera.zoom,
        end: destZoom,
      );

      _mapMoveController?.dispose();
      final controller = AnimationController(
        duration: const Duration(milliseconds: 350),
        vsync: this,
      );
      _mapMoveController = controller;
      final animation = CurvedAnimation(
        parent: controller,
        curve: Curves.easeOutCubic,
      );
      controller.addListener(() {
        if (!mounted) return;
        try {
          _mapController.move(
            LatLng(
              latTween.evaluate(animation),
              lngTween.evaluate(animation),
            ),
            zoomTween.evaluate(animation),
          );
        } catch (_) {}
      });
      controller.addStatusListener((status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          if (_mapMoveController == controller) {
            _mapMoveController = null;
          }
          controller.dispose();
        }
      });
      controller.forward();
    } catch (_) {
      try {
        _mapController.move(dest, destZoom);
      } catch (_) {}
    }
  }

  LatLng _syncGlidedPoint(String key, LatLng target) {
    final current = _displayedPoints[key];
    if (current == null) {
      _displayedPoints[key] = target;
      return target;
    }
    final moved = (current.latitude - target.latitude).abs() > 0.000005 ||
        (current.longitude - target.longitude).abs() > 0.000005;
    if (!moved) return current;

    if (MediaQuery.disableAnimationsOf(context)) {
      _displayedPoints[key] = target;
      return target;
    }

    final existingTarget = _glideTo[key];
    if (existingTarget != null &&
        (existingTarget.latitude - target.latitude).abs() < 0.000005 &&
        (existingTarget.longitude - target.longitude).abs() < 0.000005) {
      return current;
    }

    _glideFrom[key] = current;
    _glideTo[key] = target;
    if (!_pinGlideScheduled) {
      _pinGlideScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pinGlideScheduled = false;
        if (!mounted || _glideTo.isEmpty) return;
        _startPinGlide();
      });
    }
    return current;
  }

  void _pruneStaleDisplayedPoints(Set<String> activeKeys) {
    _displayedPoints.removeWhere((k, _) => !activeKeys.contains(k));
    _glideFrom.removeWhere((k, _) => !activeKeys.contains(k));
    _glideTo.removeWhere((k, _) => !activeKeys.contains(k));
  }

  void _startPinGlide() {
    _pinGlideController?.dispose();
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _pinGlideController = ctrl;
    final curve = CurvedAnimation(parent: ctrl, curve: Curves.easeOutCubic);
    ctrl.addListener(() {
      if (!mounted) return;
      final t = curve.value;
      for (final entry in _glideTo.entries) {
        final from = _glideFrom[entry.key] ?? entry.value;
        _displayedPoints[entry.key] = LatLng(
          from.latitude + (entry.value.latitude - from.latitude) * t,
          from.longitude + (entry.value.longitude - from.longitude) * t,
        );
      }
      _pinGlideTick.value++;
    });
    ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        if (_pinGlideController == ctrl) {
          for (final entry in _glideTo.entries) {
            _displayedPoints[entry.key] = entry.value;
          }
          _pinGlideController = null;
          _glideFrom.clear();
          _glideTo.clear();
          if (mounted) {
            _pinGlideTick.value++;
          }
        }
        ctrl.dispose();
      }
    });
    ctrl.forward();
  }

  static const List<Color> _peerPinPalette = <Color>[
    Color(0xFF2563EB), // Cobalt Blue
    Color(0xFF0D9488), // Teal
    Color(0xFF7C3AED), // Violet
    Color(0xFFD97706), // Amber
    Color(0xFFE11D48), // Rose
    Color(0xFF0284C7), // Sky
  ];

  Color _peerPinColor(String userId) {
    var hash = 0;
    for (final code in userId.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return _peerPinPalette[hash % _peerPinPalette.length];
  }

  LatLng? _primaryPoint(EncryptedMapState mapState) {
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
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider.select((s) => s.user));
    final mapState = ref.watch(encryptedMapControllerProvider);
    final safetyState = ref.watch(safetyControllerProvider);
    final syncStatus = ref.watch(realtimeSyncControllerProvider);
    final circlesAsync = ref.watch(circlesListControllerProvider);
    final connectedMembers = ref.watch(connectedCircleMembersProvider);
    final notifPermission = ref.watch(notificationPermissionProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final statusColors = context.statusColors;
    final nowUtc = DateTime.now().toUtc();

    final primaryPoint = _primaryPoint(mapState);
    if (primaryPoint != null && !_hasAutoCentered) {
      _hasAutoCentered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          try {
            _mapController.move(primaryPoint, 14.5);
          } catch (_) {}
        }
      });
    }

    final activeCircles = (circlesAsync.valueOrNull ?? const [])
        .where((c) => c.isActive)
        .toList(growable: false);
    final activeSosAlerts = safetyState.activeSosAlerts;
    final currentUserId = user?.id ?? '';
    final actionableSosAlerts = activeSosAlerts.where((alert) {
      final isMine = alert.userId == user?.id || alert.userId == 'local';
      if (isMine) return true;
      final alreadyAcked = alert.isAcknowledgedBy(currentUserId) ||
          _locallyAcknowledgedIds.contains(alert.id);
      return !alreadyAcked;
    }).toList(growable: false);
    final acknowledgedPeerAlerts = activeSosAlerts.where((alert) {
      final isMine = alert.userId == user?.id || alert.userId == 'local';
      if (isMine) return false;
      final alreadyAcked = alert.isAcknowledgedBy(currentUserId) ||
          _locallyAcknowledgedIds.contains(alert.id);
      return alreadyAcked && !_dismissedAcknowledgedIds.contains(alert.id);
    }).toList(growable: false);
    final clampedSosPage = actionableSosAlerts.isEmpty
        ? 0
        : _activeSosPage.clamp(0, actionableSosAlerts.length - 1);
    final memberRows = _buildMemberRows(
      currentUser: user,
      circles: activeCircles,
      connectedMembers: connectedMembers,
      mapState: mapState,
      activeSosAlerts: activeSosAlerts,
      syncStatus: syncStatus,
    );

    final (connLabel, connTone, connIcon) = switch (syncStatus) {
      RealtimeSyncStatus.connected => (
          'Encrypted • Online',
          SpTone.safe,
          Icons.lock_outline_rounded,
        ),
      RealtimeSyncStatus.connecting => (
          'Syncing',
          SpTone.attention,
          Icons.sync_rounded,
        ),
      RealtimeSyncStatus.disconnected => (
          'Offline',
          SpTone.offline,
          Icons.cloud_off_rounded,
        ),
    };

    final sheetBg = isDark ? const Color(0xFF0D0E12) : AppColors.white;
    final sheetBorder =
        isDark ? Colors.white.withValues(alpha: 0.10) : AppColors.borderLight;

    return Scaffold(
      body: Stack(
        children: [
          // 1. Edge-to-edge full-screen dark/light map (RepaintBoundary isolates
          // tile/polygon rasterization from bottom-sheet drag & status dot animations)
          Positioned.fill(
            child: RepaintBoundary(
              child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: primaryPoint ?? _fallbackCenter,
                initialZoom: primaryPoint != null ? 14.5 : 11.5,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
              ),
              children: [
                TileLayer(
                  urlTemplate: _osmTileUrl,
                  userAgentPackageName: 'com.shieldpulse.shieldpulse_app',
                  tileProvider: _tileProvider,
                  keepBuffer: 3,
                  panBuffer: 1,
                ),
                // Saved Safe Zone circles & polygons
                CircleLayer(
                  circles: [
                    for (final zone in mapState.zones)
                      if (zone.shapeType == ZoneShapeType.circle &&
                          zone.centerLatitude != null &&
                          zone.centerLongitude != null &&
                          zone.radiusMeters != null)
                        CircleMarker(
                          point: LatLng(
                            zone.centerLatitude!,
                            zone.centerLongitude!,
                          ),
                          radius: zone.radiusMeters!,
                          useRadiusInMeter: true,
                          color: AppColors.nearBlack.withValues(alpha: 0.12),
                          borderColor:
                              AppColors.nearBlack.withValues(alpha: 0.60),
                          borderStrokeWidth: 1.8,
                        ),
                  ],
                ),
                PolygonLayer(
                  polygons: [
                    for (final zone in mapState.zones)
                      if (zone.shapeType == ZoneShapeType.polygon &&
                          zone.polygonPoints.length >= 3)
                        Polygon(
                          points: zone.polygonPoints
                              .map((p) => LatLng(p.latitude, p.longitude))
                              .toList(growable: false),
                          color: AppColors.nearBlack.withValues(alpha: 0.12),
                          borderColor:
                              AppColors.nearBlack.withValues(alpha: 0.60),
                          borderStrokeWidth: 1.8,
                        ),
                  ],
                ),
                // Live user + Circle member markers (tappable for full telemetry & SMS Ping)
                // Scoped via ValueListenableBuilder so 380ms pin glide animations
                // rebuild ONLY MarkerLayer instead of the entire DashboardScreen.
                Builder(
                  builder: (context) {
                    final activePinKeys = <String>{
                      if (mapState.myRealFix != null) 'self',
                      for (final loc in mapState.memberLocations)
                        if (!loc.isCurrentUser) loc.userId,
                    };
                    _pruneStaleDisplayedPoints(activePinKeys);
                    if (mapState.myRealFix != null) {
                      _syncGlidedPoint(
                        'self',
                        LatLng(
                          mapState.myRealFix!.latitude,
                          mapState.myRealFix!.longitude,
                        ),
                      );
                    }
                    for (final loc in mapState.memberLocations) {
                      if (!loc.isCurrentUser) {
                        _syncGlidedPoint(
                          loc.userId,
                          LatLng(loc.latitude, loc.longitude),
                        );
                      }
                    }
                    return ValueListenableBuilder<int>(
                      valueListenable: _pinGlideTick,
                      builder: (context, _, __) => MarkerLayer(
                        markers: [
                          if (mapState.myRealFix != null)
                            Marker(
                              point: _displayedPoints['self'] ??
                                  LatLng(
                                    mapState.myRealFix!.latitude,
                                    mapState.myRealFix!.longitude,
                                  ),
                              width: 76,
                              height: 74,
                              child: GestureDetector(
                                onTap: () {
                                  SpHaptics.selection();
                                  final selfRow = memberRows.firstOrNull;
                                  if (selfRow != null) {
                                    _showMemberInfoSheet(context, selfRow);
                                  }
                                },
                                child: _MapAvatarPin(
                                  initials: _initialsOf(user?.fullName ?? 'You'),
                                  label: 'You',
                                  borderColor: activeSosAlerts
                                          .any((e) => e.userId == user?.id)
                                      ? statusColors.emergency
                                      : statusColors.safe,
                                  isSelf: true,
                                  pulseHalo: mapState.isSharingLive ||
                                      activeSosAlerts
                                          .any((e) => e.userId == user?.id),
                                ),
                              ),
                            ),
                          for (final loc in mapState.memberLocations)
                            if (!loc.isCurrentUser)
                              Marker(
                                point: _displayedPoints[loc.userId] ??
                                    LatLng(loc.latitude, loc.longitude),
                                width: 76,
                                height: 74,
                                child: GestureDetector(
                                  onTap: () {
                                    SpHaptics.selection();
                                    final peerRow = memberRows
                                        .where((r) => r.userId == loc.userId)
                                        .firstOrNull;
                                    if (peerRow != null) {
                                      _showMemberInfoSheet(context, peerRow);
                                    }
                                  },
                                  child: _MapAvatarPin(
                                    initials: loc.initials,
                                    label: _firstNameOf(loc.fullName),
                                    borderColor: activeSosAlerts
                                            .any((e) => e.userId == loc.userId)
                                        ? statusColors.emergency
                                        : switch (loc.freshnessAt(nowUtc)) {
                                            LocationFreshness.live =>
                                              statusColors.safe,
                                            LocationFreshness.stale =>
                                              statusColors.attention,
                                            LocationFreshness.offline =>
                                              statusColors.offline,
                                          },
                                    isSelf: false,
                                    fillColor: _peerPinColor(loc.userId),
                                    pulseHalo: activeSosAlerts
                                            .any((e) => e.userId == loc.userId) ||
                                        loc.freshnessAt(nowUtc) ==
                                            LocationFreshness.live,
                                  ),
                                ),
                              ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
            ),
          ),

          // Subtle top gradient scrim so floating logo & status pill stay crisp over bright map tiles
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 112,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      (isDark ? Colors.black : Colors.white)
                          .withValues(alpha: isDark ? 0.52 : 0.65),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

          // 2. Minimal Top Floating Header (ONE tappable ShieldPulseLogo + connection pill)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Row(
                  children: [
                    _TactilePress(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ShieldPulseLogo(
                          size: 38,
                          onTap: () => showShieldPulseAboutSheet(context, ref),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: KeyedSubtree(
                            key: ValueKey(syncStatus),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Material(
                                color: isDark
                                    ? const Color(0xE60E0F13)
                                    : const Color(0xF2FFFFFF),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  side:
                                      BorderSide(color: sheetBorder, width: 1),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () =>
                                      showShieldPulseAboutSheet(context, ref),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 7,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _PulsingStatusDot(
                                          color: switch (connTone) {
                                            SpTone.safe => statusColors.safe,
                                            SpTone.attention =>
                                              statusColors.attention,
                                            SpTone.emergency =>
                                              statusColors.emergency,
                                            _ => statusColors.offline,
                                          },
                                          animate: syncStatus ==
                                              RealtimeSyncStatus.connected,
                                        ),
                                        const SizedBox(width: 7),
                                        Icon(
                                          connIcon,
                                          size: 13,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            connLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: scheme.onSurface,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 3. Floating Right-Edge Map Controls (Recenter, Expand/Collapse)
          Positioned(
            right: 14,
            top: MediaQuery.viewPaddingOf(context).top + 66,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FloatingMapIconButton(
                  icon: Icons.my_location_rounded,
                  tooltip: 'Recenter map',
                  onTap: () => _recenterMap(primaryPoint),
                  borderColor: sheetBorder,
                ),
                const SizedBox(height: 8),
                _FloatingMapIconButton(
                  icon: _isMapExpanded
                      ? Icons.close_fullscreen_rounded
                      : Icons.open_in_full_rounded,
                  tooltip: _isMapExpanded ? 'Show sheet' : 'Expand map',
                  onTap: _toggleMapExpand,
                  borderColor: sheetBorder,
                ),
              ],
            ),
          ),

          // 4. Snapping Draggable Bottom Sheet (Compact ↔ Half ↔ Full)
          DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: _halfSnap,
            minChildSize: _compactSnap,
            maxChildSize: _fullSnap,
            snap: true,
            snapSizes: const [_compactSnap, _halfSnap, _fullSnap],
            builder: (context, scrollController) {
              final effectiveSheetBorder = isDark
                  ? Colors.white.withValues(alpha: 0.11)
                  : sheetBorder;
              return Container(
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xF50D0F14) : sheetBg,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                  border: Border(
                    top: BorderSide(color: effectiveSheetBorder, width: 1),
                    left: BorderSide(color: effectiveSheetBorder, width: 1),
                    right: BorderSide(color: effectiveSheetBorder, width: 1),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.65 : 0.12),
                      blurRadius: 28,
                      offset: const Offset(0, -8),
                    ),
                  ],
                ),
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                  children: [
                    // Drag handle
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.24)
                              : Colors.black.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Primary action row: SOS Button + Quick Check-In
                    Row(
                      children: [
                        Expanded(
                          child: _TactilePress(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFEF4444),
                                    Color(0xFFDC2626),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: const Color(0x40F87171),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFEF4444)
                                        .withValues(alpha: isDark ? 0.34 : 0.22),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: FilledButton.icon(
                                onPressed: () =>
                                    showSosCountdownModal(context, ref),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.transparent,
                                  shadowColor: Colors.transparent,
                                  foregroundColor: AppColors.white,
                                  minimumSize: const Size(0, 50),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                icon: const Icon(Icons.sos_rounded, size: 20),
                                label: const Text(
                                  'SOS',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _TactilePress(
                            child: FilledButton(
                              onPressed: safetyState.isBusy
                                  ? null
                                  : () async {
                                      SpHaptics.confirm();
                                      final ok = await ref
                                          .read(
                                            safetyControllerProvider.notifier,
                                          )
                                          .checkInSafe();
                                      if (!context.mounted) return;
                                      if (ok) {
                                        _checkInResetTimer?.cancel();
                                        setState(() => _checkInJustSent = true);
                                        _checkInResetTimer = Timer(
                                          const Duration(milliseconds: 1600),
                                          () {
                                            if (mounted) {
                                              setState(
                                                () => _checkInJustSent = false,
                                              );
                                            }
                                          },
                                        );
                                      }
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          behavior: SnackBarBehavior.floating,
                                          content: Text(
                                            ok
                                                ? 'Checked in safe.'
                                                : 'Check-in queued locally.',
                                          ),
                                        ),
                                      );
                                    },
                              style: FilledButton.styleFrom(
                                backgroundColor: _checkInJustSent
                                    ? statusColors.safeContainer
                                    : scheme.surfaceContainerLow,
                                foregroundColor: _checkInJustSent
                                    ? statusColors.safe
                                    : scheme.onSurface,
                                minimumSize: const Size(0, 50),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: _checkInJustSent
                                        ? statusColors.safe
                                            .withValues(alpha: 0.45)
                                        : sheetBorder,
                                  ),
                                ),
                              ),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                  opacity: anim,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.9,
                                      end: 1.0,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                ),
                                child: _checkInJustSent
                                    ? Row(
                                        key: const ValueKey('checkin-sent'),
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.verified_rounded,
                                            size: 18,
                                            color: statusColors.safe,
                                          ),
                                          const SizedBox(width: 6),
                                          const Flexible(
                                            child: Text(
                                              'Sent',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : Row(
                                        key: const ValueKey('checkin-idle'),
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.check_circle_outline_rounded,
                                            size: 18,
                                            color: statusColors.safe,
                                          ),
                                          const SizedBox(width: 6),
                                          const Flexible(
                                            child: Text(
                                              "I'm Safe",
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Greeting & interactive live GPS toggle row
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: scheme.surfaceContainerHigh,
                          foregroundColor: scheme.onSurface,
                          child: Text(
                            _initialsOf(user?.fullName ?? 'You'),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user?.fullName ?? 'Welcome',
                                style: Theme.of(context).textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                actionableSosAlerts.isNotEmpty
                                    ? '${actionableSosAlerts.length} active SOS'
                                    : activeSosAlerts.isNotEmpty
                                        ? '${activeSosAlerts.length} active SOS (acknowledged)'
                                        : syncStatus ==
                                                RealtimeSyncStatus.disconnected
                                            ? 'Offline • Status may be outdated'
                                            : 'All clear • ${activeCircles.length} circle${activeCircles.length == 1 ? '' : 's'}',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: activeSosAlerts.isNotEmpty
                                          ? statusColors.emergency
                                          : scheme.onSurfaceVariant,
                                    ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: mapState.isBusy
                                ? null
                                : () {
                                    SpHaptics.selection();
                                    final mapNotifier = ref.read(
                                      encryptedMapControllerProvider.notifier,
                                    );
                                    if (mapState.isSharingLive) {
                                      // Never accidentally pause from Home;
                                      // tapping Live refreshes your GPS fix.
                                      _refreshMyOwnGps(context);
                                    } else if (activeCircles.isEmpty) {
                                      context.go('/circles');
                                    } else {
                                      mapNotifier.startLiveSharing();
                                    }
                                  },
                            child: SpStatusPill(
                              label: mapState.isSharingLive
                                  ? 'Live'
                                  : (mapState.availability !=
                                          LocationAvailability.ready
                                      ? 'GPS Off'
                                      : (activeCircles.isEmpty
                                          ? 'Ready'
                                          : 'Paused')),
                              icon: mapState.isSharingLive
                                  ? Icons.location_on_outlined
                                  : (mapState.availability !=
                                          LocationAvailability.ready
                                      ? Icons.location_off_outlined
                                      : Icons.pause_circle_outline_rounded),
                              tone: mapState.isSharingLive
                                  ? SpTone.safe
                                  : (mapState.availability !=
                                          LocationAvailability.ready
                                      ? SpTone.attention
                                      : SpTone.offline),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // SP-012: Honest warning if Android notification permission is denied
                    if (notifPermission ==
                        NotificationPermissionStatus.denied) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: statusColors.attentionContainer,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color:
                                statusColors.attention.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.notifications_off_outlined,
                              size: 18,
                              color: statusColors.attention,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Notifications are disabled — you may miss SOS and Safe Zone alerts.',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: scheme.onSurface),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () async {
                                await ref
                                    .read(localNotificationServiceProvider)
                                    .requestPermission();
                              },
                              child: const Text('Enable'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Independent actionable SOS carousel (strictly keyed by sos_id)
                    if (actionableSosAlerts.isNotEmpty) ...[
                      if (actionableSosAlerts.length == 1) ...[
                        Builder(
                          builder: (context) {
                            final alert = actionableSosAlerts.first;
                            final isMine = alert.userId == user?.id ||
                                alert.userId == 'local';
                            return _IndependentSosCard(
                              key: ValueKey('home-sos-${alert.id}'),
                              alert: alert,
                              isMine: isMine,
                              isResolving: safetyState.resolvingSosIds
                                  .contains(alert.id),
                              relativeTime:
                                  _formatRelativeTime(alert.createdAt),
                              onResolve: () => ref
                                  .read(safetyControllerProvider.notifier)
                                  .resolveSosById(alert.id),
                              onAcknowledge: () async {
                                SpHaptics.confirm();
                                setState(() {
                                  _locallyAcknowledgedIds.add(alert.id);
                                });
                                final ok = await ref
                                    .read(safetyControllerProvider.notifier)
                                    .acknowledgePeerSos(alert.id);
                                if (!context.mounted) return;
                                if (!ok) {
                                  setState(() {
                                    _locallyAcknowledgedIds.remove(alert.id);
                                  });
                                  _showTimedSnackBar(
                                    context,
                                    message:
                                        'Could not acknowledge SOS (check connection and retry).',
                                  );
                                  return;
                                }
                                _showTimedSnackBar(
                                  context,
                                  message:
                                      "Acknowledged ${alert.userFullName}'s SOS — moved to acknowledged",
                                );
                              },
                              onOpenDetails: () => context.push('/safety'),
                            );
                          },
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Active SOS (${actionableSosAlerts.length})',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelLarge
                                    ?.copyWith(color: statusColors.emergency),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${clampedSosPage + 1} / ${actionableSosAlerts.length} • Swipe',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Builder(
                          builder: (context) {
                            final textScale =
                                MediaQuery.textScalerOf(context).scale(1.0);
                            final cardHeight =
                                (108 * textScale.clamp(1.0, 1.8)) +
                                    (textScale > 1.3 ? 44 : 0);
                            return SizedBox(
                              height: cardHeight,
                              child: PageView.builder(
                                controller: _sosPageController,
                                padEnds: false,
                                itemCount: actionableSosAlerts.length,
                                onPageChanged: (index) {
                                  if (mounted) {
                                    setState(() => _activeSosPage = index);
                                  }
                                },
                                itemBuilder: (context, index) {
                                  final alert = actionableSosAlerts[index];
                                  final isMine = alert.userId == user?.id ||
                                      alert.userId == 'local';
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 10),
                                    child: _IndependentSosCard(
                                      key: ValueKey('home-sos-${alert.id}'),
                                      alert: alert,
                                      isMine: isMine,
                                      isResolving: safetyState.resolvingSosIds
                                          .contains(alert.id),
                                      relativeTime:
                                          _formatRelativeTime(alert.createdAt),
                                      onResolve: () => ref
                                          .read(
                                            safetyControllerProvider.notifier,
                                          )
                                          .resolveSosById(alert.id),
                                      onAcknowledge: () async {
                                        SpHaptics.confirm();
                                        setState(() {
                                          _locallyAcknowledgedIds.add(alert.id);
                                        });
                                        final ok = await ref
                                            .read(
                                              safetyControllerProvider.notifier,
                                            )
                                            .acknowledgePeerSos(alert.id);
                                        if (!context.mounted) return;
                                        if (!ok) {
                                          setState(() {
                                            _locallyAcknowledgedIds
                                                .remove(alert.id);
                                          });
                                          _showTimedSnackBar(
                                            context,
                                            message:
                                                'Could not acknowledge SOS (check connection and retry).',
                                          );
                                          return;
                                        }
                                        _showTimedSnackBar(
                                          context,
                                          message:
                                              "Acknowledged ${alert.userFullName}'s SOS — moved to acknowledged",
                                        );
                                      },
                                      onOpenDetails: () =>
                                          context.push('/safety'),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (int i = 0; i < actionableSosAlerts.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 3),
                                width: i == clampedSosPage ? 16 : 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: i == clampedSosPage
                                      ? statusColors.emergency
                                      : scheme.outlineVariant,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],

                    // Collapsible acknowledged peer SOS tray (swipe-to-hide, no repeat Acknowledge button)
                    if (acknowledgedPeerAlerts.isNotEmpty) ...[
                      Material(
                        color: scheme.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: statusColors.safe.withValues(alpha: 0.32),
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            SpHaptics.selection();
                            setState(
                              () => _showAcknowledgedDrawer =
                                  !_showAcknowledgedDrawer,
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 18,
                                  color: statusColors.safe,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${acknowledgedPeerAlerts.length} acknowledged alert${acknowledgedPeerAlerts.length == 1 ? '' : 's'}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    SpHaptics.selection();
                                    setState(() {
                                      for (final a in acknowledgedPeerAlerts) {
                                        _dismissedAcknowledgedIds.add(a.id);
                                      }
                                      _showAcknowledgedDrawer = false;
                                    });
                                  },
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 28),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text('Hide all'),
                                ),
                                Icon(
                                  _showAcknowledgedDrawer
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 20,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_showAcknowledgedDrawer) ...[
                        const SizedBox(height: 8),
                        for (final alert in acknowledgedPeerAlerts) ...[
                          Dismissible(
                            key: ValueKey('ack-sos-${alert.id}'),
                            direction: DismissDirection.horizontal,
                            onDismissed: (_) {
                              setState(
                                () => _dismissedAcknowledgedIds.add(alert.id),
                              );
                            },
                            background: Container(
                              alignment: Alignment.centerLeft,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.visibility_off_outlined,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Hide from Home',
                                    style:
                                        Theme.of(context).textTheme.labelMedium,
                                  ),
                                ],
                              ),
                            ),
                            secondaryBackground: Container(
                              alignment: Alignment.centerRight,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Hide from Home',
                                    style:
                                        Theme.of(context).textTheme.labelMedium,
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.visibility_off_outlined,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                            child: _AcknowledgedSosCard(
                              alert: alert,
                              relativeTime:
                                  _formatRelativeTime(alert.createdAt),
                              onOpenDetails: () => context.push('/safety'),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                      const SizedBox(height: 12),
                    ],

                    // Connected Members section (with per-person SMS Ping on peer cards)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Connected members',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                        Text(
                          '${activeCircles.length} circle${activeCircles.length == 1 ? '' : 's'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final row in memberRows) ...[
                      _ConnectedMemberCard(
                        row: row,
                        onTap: () {
                          SpHaptics.selection();
                          if (row.point != null) {
                            _recenterMap(row.point);
                          }
                          _showMemberInfoSheet(
                            context,
                            row,
                            fallbackCircleId: mapState.selectedCircleId,
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                    ],

                    if (activeCircles.isEmpty) ...[
                      const SizedBox(height: 4),
                      OutlinedButton.icon(
                        onPressed: () => context.go('/circles'),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                        label: const Text('Create or Join a Circle via QR'),
                      ),
                    ],

                    const SizedBox(height: 14),
                    Text(
                      'Quick actions',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    // Warm 1-tap Pulse Moment chip (duplicate nav shortcuts removed)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          backgroundColor: scheme.surfaceContainerLow,
                          side: BorderSide(color: sheetBorder),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          avatar: const Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 16,
                          ),
                          label: const Text('Share a Pulse Moment'),
                          onPressed: () => showPulseMomentSheet(context),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _initialsOf(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  List<_MemberCardData> _buildMemberRows({
    required dynamic currentUser,
    required List<SafetyCircleSummary> circles,
    required List<ConnectedCircleMember> connectedMembers,
    required EncryptedMapState mapState,
    required List<SafetyEventRecord> activeSosAlerts,
    required RealtimeSyncStatus syncStatus,
  }) {
    final rows = <_MemberCardData>[];
    final currentUserId = currentUser?.id?.toString() ?? '';
    final circleNameById = <String, String>{
      for (final c in circles) c.id: c.name,
    };

    // Index circle memberships by userId in O(M) so every member shows which
    // circle(s) they belong to — even when offline with no live GPS packet.
    final circleNamesByUser = <String, List<String>>{};
    final memberMetaByUser = <String, ConnectedCircleMember>{};
    for (final m in connectedMembers) {
      memberMetaByUser.putIfAbsent(m.userId, () => m);
      final list = circleNamesByUser.putIfAbsent(m.userId, () => <String>[]);
      if (!list.contains(m.circleName)) {
        list.add(m.circleName);
      }
    }

    final selfHasSos = currentUser != null &&
        activeSosAlerts.any((e) => e.userId == currentUser.id);
    final selfLoc = mapState.memberLocations
        .where((l) => l.isCurrentUser)
        .firstOrNull;
    final selfPoint = mapState.myRealFix != null
        ? LatLng(mapState.myRealFix!.latitude, mapState.myRealFix!.longitude)
        : (selfLoc != null
            ? LatLng(selfLoc.latitude, selfLoc.longitude)
            : null);
    final isOwner = circles.any((c) => c.isOwner);
    final selfCircleNames = circleNamesByUser[currentUserId] ??
        circles.map((c) => c.name).toList(growable: false);
    rows.add(
      _MemberCardData(
        userId: currentUserId.isNotEmpty ? currentUserId : 'self',
        circleId: selfLoc?.circleId ??
            mapState.selectedCircleId ??
            (circles.isNotEmpty ? circles.first.id : null),
        circleNames: selfCircleNames,
        isSelf: true,
        name: currentUser?.fullName ?? 'You',
        initials: _initialsOf(currentUser?.fullName ?? 'You'),
        roleLabel: isOwner ? 'Guardian' : 'Protected',
        statusText: selfHasSos
            ? 'Emergency SOS Active'
            : (mapState.isSharingLive
                ? _describeMovement(selfLoc)
                : (syncStatus == RealtimeSyncStatus.connected
                    ? 'Location off • Ready'
                    : 'Offline')),
        tone: selfHasSos
            ? SpTone.emergency
            : (mapState.isSharingLive ? SpTone.safe : SpTone.offline),
        batteryPercent: selfLoc?.batteryPercent,
        point: selfPoint,
        isLive: mapState.isSharingLive &&
            syncStatus == RealtimeSyncStatus.connected,
        updatedAt: mapState.myRealFix?.capturedAt ?? selfLoc?.capturedAt,
        accuracyMeters:
            mapState.myRealFix?.accuracyMeters ?? selfLoc?.accuracyMeters,
        keyVersion: selfLoc?.keyVersion,
      ),
    );

    final nowUtc = DateTime.now().toUtc();
    final seenPeers = <String>{};

    // 1. Add peers who currently have a live/cached encrypted GPS packet.
    for (final loc in mapState.memberLocations) {
      if (loc.isCurrentUser || seenPeers.contains(loc.userId)) continue;
      seenPeers.add(loc.userId);
      final peerSos = activeSosAlerts.any((e) => e.userId == loc.userId);
      final freshness = loc.freshnessAt(nowUtc);
      final tone = peerSos
          ? SpTone.emergency
          : switch (freshness) {
              LocationFreshness.live => SpTone.safe,
              LocationFreshness.stale => SpTone.attention,
              LocationFreshness.offline => SpTone.offline,
            };
      final cNames = List<String>.from(
        circleNamesByUser[loc.userId] ?? const <String>[],
      );
      final fallbackName = circleNameById[loc.circleId];
      if (fallbackName != null && !cNames.contains(fallbackName)) {
        cNames.add(fallbackName);
      }
      rows.add(
        _MemberCardData(
          userId: loc.userId,
          circleId: loc.circleId,
          circleNames: cNames,
          isSelf: false,
          name: loc.fullName,
          initials: loc.initials,
          roleLabel: loc.role == 'owner' ? 'Guardian' : 'Protected',
          statusText: peerSos ? 'Emergency SOS Active' : _describeMovement(loc),
          tone: tone,
          batteryPercent: loc.batteryPercent,
          point: LatLng(loc.latitude, loc.longitude),
          isLive: freshness == LocationFreshness.live,
          updatedAt: loc.capturedAt,
          accuracyMeters: loc.accuracyMeters,
          keyVersion: loc.keyVersion,
        ),
      );
    }

    // 2. Add ALL remaining connected circle members (even offline / GPS off).
    for (final entry in memberMetaByUser.entries) {
      final peerUserId = entry.key;
      final meta = entry.value;
      if (peerUserId == currentUserId || seenPeers.contains(peerUserId)) {
        continue;
      }
      seenPeers.add(peerUserId);
      final peerSos = activeSosAlerts.any((e) => e.userId == peerUserId);
      rows.add(
        _MemberCardData(
          userId: peerUserId,
          circleId: meta.circleId,
          circleNames: circleNamesByUser[peerUserId] ?? [meta.circleName],
          isSelf: false,
          name: meta.fullName,
          initials: _initialsOf(meta.fullName),
          roleLabel: meta.role == 'owner' ? 'Guardian' : 'Protected',
          statusText: peerSos
              ? 'Emergency SOS Active'
              : (meta.isSharingLocation
                  ? 'Connected • Waiting for GPS'
                  : 'Offline • Location off'),
          tone: peerSos ? SpTone.emergency : SpTone.offline,
          batteryPercent: null,
          point: null,
          isLive: false,
          updatedAt: meta.locationUpdatedAt,
          accuracyMeters: null,
          keyVersion: null,
        ),
      );
    }

    return rows;
  }

  void _showTimedSnackBar(
    BuildContext context, {
    required String message,
    SnackBarAction? action,
    Duration duration = const Duration(seconds: 5),
  }) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    final controller = messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        dismissDirection: DismissDirection.horizontal,
        duration: duration,
        showCloseIcon: true,
        content: Text(message),
        action: action,
      ),
    );
    // Guarantee auto-dismiss even when an Android AccessibilityService is active
    // (Flutter disables default auto-dismiss on SnackBars with an action when
    // MediaQuery.accessibleNavigation is true).
    Timer(duration, () {
      try {
        controller.close();
      } catch (_) {}
    });
  }

  Future<void> _refreshMyOwnGps(BuildContext context) async {
    SpHaptics.selection();
    final mapNotifier = ref.read(encryptedMapControllerProvider.notifier);
    final ok = await mapNotifier.locateCurrentPosition();
    final updatedState = ref.read(encryptedMapControllerProvider);
    if (ok && updatedState.myRealFix != null) {
      _recenterMap(
        LatLng(
          updatedState.myRealFix!.latitude,
          updatedState.myRealFix!.longitude,
        ),
      );
      if (updatedState.isSharingLive) {
        unawaited(mapNotifier.publishCurrentFixNow());
      }
    }
    if (!context.mounted) return;
    final acc = updatedState.myRealFix?.accuracyMeters;
    _showTimedSnackBar(
      context,
      message: ok
          ? (acc != null
              ? 'Updated your GPS location (±${acc.round()}m).'
              : 'Updated your GPS location.')
          : (updatedState.errorMessage ??
              'Could not get a GPS lock yet. Check Location permission or try near a window.'),
    );
  }

  Future<void> _requestMemberLiveNow(
    BuildContext context, {
    required _MemberCardData row,
    String? fallbackCircleId,
  }) async {
    final circleId = row.circleId ?? fallbackCircleId;
    if (circleId == null || circleId.isEmpty) return;
    SpHaptics.selection();
    final result = await ref
        .read(encryptedMapControllerProvider.notifier)
        .requestMemberLiveLocation(
          circleId: circleId,
          targetUserId: row.userId,
        );
    if (!context.mounted) return;
    final suggestOfflineSms = !result.isOk || !result.targetOnline;
    final String message;
    if (!result.isOk) {
      message = '${result.errorMessage} Try Locate via Cellular instead.';
    } else if (!result.targetOnline) {
      message = '${row.name} appears offline — try Locate via Cellular.';
    } else if (!result.targetSharing) {
      message =
          '${row.name} is online, but has location sharing paused right now.';
    } else {
      message = 'Refreshing live location for ${row.name}…';
    }
    _showTimedSnackBar(
      context,
      message: message,
      action: suggestOfflineSms
          ? SnackBarAction(
              label: 'Cellular Locate',
              onPressed: () => showOfflineLocationPingDialog(
                context,
                ref,
                circleId: circleId,
                memberUserId: row.userId,
                memberName: row.name,
              ),
            )
          : null,
    );
  }

  void _showMemberInfoSheet(
    BuildContext context,
    _MemberCardData row, {
    String? fallbackCircleId,
  }) {
    final effectiveCircleId = row.circleId ?? fallbackCircleId;
    final scheme = Theme.of(context).colorScheme;
    final statusColors = context.statusColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dotColor = switch (row.tone) {
      SpTone.safe => statusColors.safe,
      SpTone.attention => statusColors.attention,
      SpTone.emergency => statusColors.emergency,
      _ => statusColors.offline,
    };
    final updatedLabel = row.updatedAt == null
        ? 'No live GPS fix yet'
        : 'Updated ${_formatRelativeTime(row.updatedAt!)}';
    final accuracyLabel = row.accuracyMeters != null
        ? '±${row.accuracyMeters!.round()}m'
        : '—';
    final batteryLabel =
        row.batteryPercent != null ? '${row.batteryPercent}%' : '—';
    final coordsLabel = row.point != null
        ? '${row.point!.latitude.toStringAsFixed(4)}° N, ${row.point!.longitude.toStringAsFixed(4)}° E'
        : 'Location unavailable';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF0E1015) : scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.22)
                        : Colors.black.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: isDark
                            ? const Color(0xFF27272A)
                            : scheme.surfaceContainerHigh,
                        foregroundColor: scheme.onSurface,
                        child: Text(
                          row.initials,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Positioned(
                        right: -1,
                        bottom: -1,
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF0E1015)
                                : scheme.surface,
                            shape: BoxShape.circle,
                          ),
                          child: _PulsingStatusDot(
                            color: dotColor,
                            size: 10,
                            animate: row.isLive,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                row.isSelf ? '${row.name} (You)' : row.name,
                                style: Theme.of(sheetCtx)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                row.roleLabel,
                                style: Theme.of(sheetCtx)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(fontSize: 10),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${row.statusText} • $updatedLabel',
                          style:
                              Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                                    color: row.tone == SpTone.emergency
                                        ? statusColors.emergency
                                        : scheme.onSurfaceVariant,
                                  ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MemberDetailChip(
                    icon: Icons.gps_fixed_rounded,
                    label: 'Accuracy $accuracyLabel',
                  ),
                  _MemberDetailChip(
                    icon: Icons.battery_std_rounded,
                    label: 'Battery $batteryLabel',
                  ),
                  if (row.userId.startsWith('sms-ping-'))
                    const _MemberDetailChip(
                      icon: Icons.cell_tower_rounded,
                      label: 'Cellular Locate • Arrived Offline',
                    )
                  else
                    const _MemberDetailChip(
                      icon: Icons.lock_outline_rounded,
                      label: 'Private & Encrypted',
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                coordsLabel,
                style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              if (!row.isSelf && !row.isLive) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: statusColors.attentionContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cell_tower_rounded,
                        size: 16,
                        color: statusColors.attention,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${row.name} appears offline — Cellular Locate works without internet.',
                          style:
                              Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                                    color: statusColors.attention,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (!row.isSelf && !row.isLive) ...[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          showOfflineLocationPingDialog(
                            context,
                            ref,
                            circleId: effectiveCircleId,
                            memberUserId: row.userId,
                            memberName: row.name,
                          );
                        },
                        icon: const Icon(Icons.cell_tower_rounded, size: 17),
                        label: const Text('Locate via Cellular'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          _requestMemberLiveNow(
                            context,
                            row: row,
                            fallbackCircleId: effectiveCircleId,
                          );
                        },
                        icon: const Icon(Icons.my_location_rounded, size: 17),
                        label: const Text('Refresh'),
                      ),
                    ),
                  ] else if (!row.isSelf) ...[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          _requestMemberLiveNow(
                            context,
                            row: row,
                            fallbackCircleId: effectiveCircleId,
                          );
                        },
                        icon: const Icon(Icons.my_location_rounded, size: 17),
                        label: const Text('Refresh Location'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          showOfflineLocationPingDialog(
                            context,
                            ref,
                            circleId: effectiveCircleId,
                            memberUserId: row.userId,
                            memberName: row.name,
                          );
                        },
                        icon: const Icon(Icons.cell_tower_rounded, size: 17),
                        label: const Text('Locate via Cellular'),
                      ),
                    ),
                  ] else ...[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          _refreshMyOwnGps(context);
                        },
                        icon: const Icon(Icons.my_location_rounded, size: 17),
                        label: const Text('Refresh Location'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          SpHaptics.selection();
                          Navigator.of(sheetCtx).pop();
                          showSendMyLocationCellularDialog(context, ref);
                        },
                        icon: const Icon(Icons.cell_tower_rounded, size: 17),
                        label: const Text('Send via Cellular'),
                      ),
                    ),
                  ],
                ],
              ),
              if (row.isSelf && row.point != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    SpHaptics.selection();
                    Navigator.of(sheetCtx).pop();
                    _recenterMap(row.point);
                  },
                  icon: const Icon(Icons.center_focus_strong_rounded, size: 17),
                  label: const Text('Center Map on Me'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _describeMovement(DecryptedMemberLocation? loc) {
    if (loc == null) return 'Live GPS On';
    final freshness = loc.freshnessAt(DateTime.now().toUtc());
    if (freshness == LocationFreshness.offline) return 'Offline';
    if (freshness == LocationFreshness.stale) return 'Last seen recently';
    return switch (loc.travelMode) {
      TravelMode.driving => 'Driving • Safe',
      TravelMode.cycling => 'Cycling • Safe',
      TravelMode.walking => 'Walking • Safe',
      TravelMode.stationary => 'Stationary • Safe',
      TravelMode.unknown => 'Moving • Safe',
    };
  }
}

class _MemberCardData {
  const _MemberCardData({
    required this.userId,
    this.circleId,
    this.circleNames = const [],
    required this.isSelf,
    required this.name,
    required this.initials,
    required this.roleLabel,
    required this.statusText,
    required this.tone,
    this.batteryPercent,
    this.point,
    required this.isLive,
    this.updatedAt,
    this.accuracyMeters,
    this.keyVersion,
  });

  final String userId;
  final String? circleId;
  final List<String> circleNames;
  final bool isSelf;
  final String name;
  final String initials;
  final String roleLabel;
  final String statusText;
  final SpTone tone;
  final int? batteryPercent;
  final LatLng? point;
  final bool isLive;
  final DateTime? updatedAt;
  final double? accuracyMeters;
  final int? keyVersion;

  String? get circleBadgeLabel {
    if (circleNames.isEmpty) return null;
    if (circleNames.length == 1) return circleNames.first;
    return '${circleNames.first} +${circleNames.length - 1}';
  }
}

class _MemberDetailChip extends StatelessWidget {
  const _MemberDetailChip({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.09) : scheme.outline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

class _ConnectedMemberCard extends StatelessWidget {
  const _ConnectedMemberCard({
    required this.row,
    this.onTap,
  });

  final _MemberCardData row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusColors = context.statusColors;
    final dotColor = switch (row.tone) {
      SpTone.safe => statusColors.safe,
      SpTone.attention => statusColors.attention,
      SpTone.emergency => statusColors.emergency,
      _ => statusColors.offline,
    };
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pct = row.batteryPercent;
    final batteryColor = pct != null && pct <= 20
        ? statusColors.emergency
        : (pct != null && pct <= 60
            ? statusColors.attention
            : (isDark ? Colors.white : scheme.onSurface));

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: isDark
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF1B1B1F), Color(0xFF121215)],
              )
            : null,
        color: isDark ? null : scheme.surfaceContainerLow,
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.09) : scheme.outline,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: isDark
                              ? const Color(0xFF27272A)
                              : scheme.surfaceContainerHigh,
                          foregroundColor: scheme.onSurface,
                          child: Text(
                            row.initials,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Positioned(
                          right: -1,
                          bottom: -1,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF121215)
                                  : scheme.surfaceContainerLow,
                              shape: BoxShape.circle,
                            ),
                            child: _PulsingStatusDot(
                              color: dotColor,
                              size: 8,
                              animate: row.isLive,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  row.name,
                                  style: Theme.of(context).textTheme.titleSmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(6),
                                  border: isDark
                                      ? Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.12),
                                        )
                                      : null,
                                ),
                                child: Text(
                                  row.roleLabel,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(fontSize: 10),
                                ),
                              ),
                              if (row.circleBadgeLabel != null) ...[
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF38BDF8)
                                              .withValues(alpha: 0.12)
                                          : scheme.primaryContainer
                                              .withValues(alpha: 0.55),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: isDark
                                            ? const Color(0xFF38BDF8)
                                                .withValues(alpha: 0.30)
                                            : scheme.primary
                                                .withValues(alpha: 0.22),
                                      ),
                                    ),
                                    child: Text(
                                      row.circleBadgeLabel!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontSize: 10,
                                            color: isDark
                                                ? const Color(0xFFBAE6FD)
                                                : scheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            row.statusText,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: row.tone == SpTone.emergency
                                      ? statusColors.emergency
                                      : scheme.onSurfaceVariant,
                                ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Precision mini vertical battery gauge
                        Container(
                          width: 8,
                          height: 14,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            border: Border.all(
                              color: batteryColor.withValues(alpha: 0.65),
                              width: 1,
                            ),
                          ),
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: pct == null
                                ? 0.0
                                : (pct.clamp(0, 100) / 100.0),
                            widthFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: batteryColor),
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          pct != null ? '$pct%' : '—',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontFamily: 'monospace',
                              ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IndependentSosCard extends StatelessWidget {
  const _IndependentSosCard({
    super.key,
    required this.alert,
    required this.isMine,
    required this.isResolving,
    required this.relativeTime,
    required this.onResolve,
    required this.onAcknowledge,
    required this.onOpenDetails,
  });

  final SafetyEventRecord alert;
  final bool isMine;
  final bool isResolving;
  final String relativeTime;
  final VoidCallback onResolve;
  final VoidCallback onAcknowledge;
  final VoidCallback onOpenDetails;

  @override
  Widget build(BuildContext context) {
    final statusColors = context.statusColors;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shortId = alert.id.substring(0, alert.id.length.clamp(0, 8));
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: statusColors.emergency.withValues(alpha: isDark ? 0.38 : 0.30),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenDetails,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3.5,
              child: ColoredBox(color: statusColors.emergency),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                  final stackAction =
                      constraints.maxWidth < 310 || textScale > 1.3;
                  final infoRow = Row(
                    children: [
                      _PulsingStatusDot(
                        color: statusColors.emergency,
                        size: 9,
                        animate: true,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isMine
                                  ? 'Active SOS #$shortId'
                                  : '${alert.userFullName} • SOS #$shortId',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                              maxLines: stackAction ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${alert.deliveryState.shortLabel} • $relativeTime',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                  final actionWidget = isResolving
                      ? const ShieldPulseLoader(size: 18, showBackground: false)
                      : isMine
                          ? OutlinedButton(
                              onPressed: onResolve,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: statusColors.safe,
                                side: BorderSide(
                                  color: statusColors.safe
                                      .withValues(alpha: 0.45),
                                ),
                                minimumSize: const Size(0, 34),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: const Text('Resolve'),
                            )
                          : FilledButton(
                              onPressed: onAcknowledge,
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.onSurface,
                                foregroundColor: scheme.surface,
                                minimumSize: const Size(0, 34),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: const Text('Acknowledge'),
                            );
                  if (stackAction) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        infoRow,
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: actionWidget,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: infoRow),
                      const SizedBox(width: 8),
                      actionWidget,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AcknowledgedSosCard extends StatelessWidget {
  const _AcknowledgedSosCard({
    required this.alert,
    required this.relativeTime,
    required this.onOpenDetails,
  });

  final SafetyEventRecord alert;
  final String relativeTime;
  final VoidCallback onOpenDetails;

  @override
  Widget build(BuildContext context) {
    final statusColors = context.statusColors;
    final scheme = Theme.of(context).colorScheme;
    final shortId = alert.id.substring(0, alert.id.length.clamp(0, 8));
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpenDetails,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: statusColors.safe,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${alert.userFullName} • SOS #$shortId',
                      style: Theme.of(context).textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Swipe to hide • $relativeTime',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColors.safeContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Acknowledged',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: statusColors.safe,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FloatingMapIconButton extends StatelessWidget {
  const _FloatingMapIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.borderColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: isDark ? const Color(0xE60E0F13) : const Color(0xF2FFFFFF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: borderColor, width: 1),
        ),
        child: IconButton(
          onPressed: onTap,
          tooltip: tooltip,
          icon: Icon(icon, size: 20),
          constraints: const BoxConstraints.tightFor(width: 42, height: 42),
        ),
      ),
    );
  }
}

class _TactilePress extends StatefulWidget {
  const _TactilePress({required this.child});

  final Widget child;

  @override
  State<_TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<_TactilePress> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) {
        if (!disableAnim && mounted) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (_pressed && mounted) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed && mounted) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed ? 0.965 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class _MapAvatarPin extends StatefulWidget {
  const _MapAvatarPin({
    required this.initials,
    required this.label,
    required this.borderColor,
    required this.isSelf,
    this.fillColor,
    this.pulseHalo = false,
  });

  final String initials;
  final String label;
  final Color borderColor;
  final bool isSelf;
  final Color? fillColor;
  final bool pulseHalo;

  @override
  State<_MapAvatarPin> createState() => _MapAvatarPinState();
}

class _MapAvatarPinState extends State<_MapAvatarPin>
    with SingleTickerProviderStateMixin {
  late final AnimationController _haloController;

  @override
  void initState() {
    super.initState();
    _haloController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
  }

  void _syncHaloAnimation() {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (!widget.pulseHalo || disableAnim) {
      _haloController.stop();
      _haloController.value = 0.0;
    } else if (!_haloController.isAnimating) {
      _haloController.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncHaloAnimation();
  }

  @override
  void didUpdateWidget(covariant _MapAvatarPin oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncHaloAnimation();
  }

  @override
  void dispose() {
    _haloController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 44,
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (widget.pulseHalo)
                AnimatedBuilder(
                  animation: _haloController,
                  builder: (context, _) {
                    final t = Curves.easeOut.transform(_haloController.value);
                    final scale = 1.0 + (0.48 * t);
                    final alpha = (0.30 * (1.0 - t)).clamp(0.0, 0.30);
                    return Transform.scale(
                      scale: scale,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.borderColor.withValues(alpha: alpha),
                        ),
                      ),
                    );
                  },
                ),
              Container(
                width: 42,
                height: 42,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: widget.borderColor.withValues(alpha: 0.24),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.26),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: widget.fillColor ??
                        (widget.isSelf
                            ? const Color(0xFF111216)
                            : const Color(0xFF2563EB)),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    widget.initials,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          decoration: BoxDecoration(
            color: const Color(0xE6111216),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              height: 1.15,
            ),
          ),
        ),
      ],
    );
  }
}

class _PulsingStatusDot extends StatefulWidget {
  const _PulsingStatusDot({
    required this.color,
    this.size = 8,
    this.animate = true,
  });

  final Color color;
  final double size;
  final bool animate;

  @override
  State<_PulsingStatusDot> createState() => _PulsingStatusDotState();
}

class _PulsingStatusDotState extends State<_PulsingStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (!widget.animate || disableAnim) {
      _controller.stop();
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _PulsingStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (!widget.animate || disableAnim) {
      _controller.stop();
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final alpha =
            widget.animate ? (0.55 + 0.45 * _controller.value) : 1.0;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color.withValues(alpha: alpha),
            shape: BoxShape.circle,
          ),
        );
      },
    );
  }
}
