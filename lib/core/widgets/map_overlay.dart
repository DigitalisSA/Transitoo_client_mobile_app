// lib/core/widgets/map_overlay.dart
// Free, production-ready map — flutter_map + OpenStreetMap tiles.
//  - OSM raster tiles (style swapping via TransitooMapStyle.tileUrlTemplate)
//  - MINIMALIST route: thin core line + subtle white casing (Uber-like)
//  - AVATAR driver marker: driver photo / free generated avatar (DiceBear)
//    with initials fallback, heading chevron badge, animated movement
//  - Fully custom Flutter-widget markers (pickup / delivery / user)
//  - GPS accuracy circle + live user dot (geolocator stream)
//  - Camera fit NOW INCLUDES the driver + refits when the driver first
//    appears (fix: driver marker rendered off-screen)
// No Google Maps, no API key. Same public API as the previous overlay.

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../utils/location_utils.dart';

/// Central place to restyle the map — swap tile servers, colors, widths.
class TransitooMapStyle {
  TransitooMapStyle._();

  /// Standard free OSM raster tiles (attribution required — see
  /// _MapAttribution below).
  static const String tileUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  /// Optional lighter basemap (CARTO Voyager — free with attribution):
  /// static const String tileUrlTemplate =
  ///     'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';

  static const double initialZoom = 13;
  static const double minZoom = 3;
  static const double maxZoom = 18;

  // ── Route appearance — MINIMALIST ──
  // Thin core line + subtle white casing. Total visual width =
  // routeBorderWidth (border is drawn under the core).
  // Even thinner? routeWidth: 3, routeBorderWidth: 5.
  static const double routeWidth = 4; // was 6
  static const double routeBorderWidth = 7; // was 12
  static Color get routeColor => AppColors.fleetGreen;
  static Color get routeBorderColor => Colors.white; // casing (was deepNavy)

  // Marker sizes
  static const double driverMarkerSize = 56;
  static const double pinBoxWidth = 180;
  static const double pinBoxHeight = 80; // tail tip lands exactly at center
}

class MapOverlay extends StatefulWidget {
  final LocationPlace? pickup;
  final LocationPlace? delivery;
  final List<LatLng>? routePoints;
  final LatLng? driverPosition;
  final bool showUserLocation;
  final VoidCallback? onRecenter;

  /// NEW: driver identity for the avatar marker.
  /// [driverAvatarUrl] — backend photo URL OR a free generated avatar
  /// (e.g. DiceBear: https://api.dicebear.com/9.x/adventurer/png?seed=<driverId>).
  /// [driverName] — used for the initials fallback when no avatar/failed.
  final String? driverName;
  final String? driverAvatarUrl;

  const MapOverlay({
    super.key,
    this.pickup,
    this.delivery,
    this.routePoints,
    this.driverPosition,
    this.showUserLocation = false,
    this.onRecenter,
    this.driverName,
    this.driverAvatarUrl,
  });

  @override
  State<MapOverlay> createState() => _MapOverlayState();
}

class _MapOverlayState extends State<MapOverlay>
    with TickerProviderStateMixin {
  final MapController _mapController = MapController();

  StreamSubscription<Position>? _positionStream;
  Position? _currentPosition;
  bool _isLocating = false;
  bool _mapReady = false;
  bool _hasFittedOnce = false;
  int _fitSignature = -1;

  // ── Driver marker animation ──
  AnimationController? _driverAnim;
  LatLng? _displayedDriverPos;
  double _driverBearing = 0; // degrees, 0 = north

  // Yaoundé fallback center (always valid).
  static final LatLng _fallbackCenter = LatLng(3.8480, 11.5021);

  @override
  void initState() {
    super.initState();
    if (widget.showUserLocation) {
      _initLocation();
    }
    _fitSignature = _computeFitSignature();
  }

  @override
  void didUpdateWidget(covariant MapOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);

    // ── FIX: the location layer can be enabled AFTER mount ──
    if (widget.showUserLocation && !oldWidget.showUserLocation) {
      _initLocation();
    }

    // ── Real-time driver marker: animate to every new GPS fix ──
    final newDriver = widget.driverPosition;
    if (newDriver != null && newDriver != oldWidget.driverPosition) {
      _animateDriverTo(newDriver);

      // ── FIX: driver APPEARED for the first time → refit the camera so
      //    the driver is guaranteed in view (bounds now include driver). ──
      if (oldWidget.driverPosition == null) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fitCamera(force: true),
        );
      }
    }

    // ── Refit the camera when the route geometry changes (NOT on every
    //    driver tick — that would yank the camera every 5 s) ──
    final sig = _computeFitSignature();
    if (sig != _fitSignature) {
      _fitSignature = sig;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _fitCamera(force: true),
      );
    }
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    _driverAnim?.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════
  // LOCATION (permission flow + live stream for the blue dot)
  // ═══════════════════════════════════════════════════════════
  Future<void> _initLocation() async {
    if (!mounted) return;
    // Idempotent — safe when called from BOTH initState and
    // didUpdateWidget (cancels any previously open stream first).
    _positionStream?.cancel();
    _positionStream = null;
    setState(() => _isLocating = true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) setState(() => _isLocating = false);
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) setState(() => _isLocating = false);
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) setState(() => _isLocating = false);
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: LocationAccuracy.high),
      );

      if (mounted) {
        setState(() {
          _currentPosition = position;
          _isLocating = false;
        });
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fitCamera(force: true),
        );
      }

      // Live blue dot (the Google myLocationEnabled replacement).
      _positionStream = Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 10,
        ),
      ).listen((pos) {
        if (!mounted) return;
        if (_isValidLatLng(LatLng(pos.latitude, pos.longitude))) {
          setState(() => _currentPosition = pos);
        }
      }, onError: (e) => print('[MapOverlay] position stream error: $e'));
    } catch (e) {
      print('[MapOverlay] _initLocation error: $e');
      if (mounted) setState(() => _isLocating = false);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // DRIVER MARKER ANIMATION
  // Lerp from the displayed position to the new GPS fix over 900 ms;
  // rotate the heading badge to the travel heading.
  // ═══════════════════════════════════════════════════════════
  void _animateDriverTo(LatLng target) {
    if (!_isValidLatLng(target)) return;

    final start = _displayedDriverPos;

    if (start == null || _distanceM(start, target) > 400) {
      // First fix or GPS teleport → snap (never animate a jump).
      _driverAnim?.stop();
      _displayedDriverPos = target;
      if (mounted) setState(() {});
      return;
    }

    final d = _distanceM(start, target);
    if (d < 3) {
      // Below GPS noise — snap, keep current heading.
      _displayedDriverPos = target;
      if (mounted) setState(() {});
      return;
    }
    _driverBearing = _bearingBetween(start, target);

    _driverAnim?.dispose();
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _driverAnim = controller;
    final curve = CurvedAnimation(
      parent: controller,
      curve: Curves.easeInOutCubic,
    );

    controller.addListener(() {
      if (!mounted) return;
      setState(() {
        _displayedDriverPos = LatLng(
          start.latitude + (target.latitude - start.latitude) * curve.value,
          start.longitude + (target.longitude - start.longitude) * curve.value,
        );
      });
    });

    controller.forward();
  }

  /// Initial bearing (degrees clockwise from north) from [from] to [to].
  double _bearingBetween(LatLng from, LatLng to) {
    final dLng = _toRad(to.longitude - from.longitude);
    final lat1 = _toRad(from.latitude);
    final lat2 = _toRad(to.latitude);
    final y = math.sin(dLng) * math.cos(lat2);
    final x =
        math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (_toDeg(math.atan2(y, x)) + 360) % 360;
  }

  double _distanceM(LatLng a, LatLng b) =>
      calculateDistanceKm(a, b) * 1000.0;

  double _toRad(double deg) => deg * math.pi / 180.0;
  double _toDeg(double rad) => rad * 180.0 / math.pi;

  // ═══════════════════════════════════════════════════════════
  // CAMERA FITTING — crash-safe + now INCLUDES THE DRIVER
  // ═══════════════════════════════════════════════════════════
  int _computeFitSignature() => Object.hashAll([
    widget.pickup?.id,
    widget.delivery?.id,
    widget.routePoints?.length,
  ]);

  void _fitCamera({bool force = false}) {
    if (!_mapReady) return;
    if (!force && _hasFittedOnce) return;

    final driverPoint = _displayedDriverPos ?? widget.driverPosition;

    final points = <LatLng>[
      ..._validRoutePoints(),
      if (widget.pickup != null && _isValidLatLng(widget.pickup!.latLng))
        widget.pickup!.latLng,
      if (widget.delivery != null && _isValidLatLng(widget.delivery!.latLng))
        widget.delivery!.latLng,
      // ── FIX: include the driver so the fit never leaves them off-screen ──
      if (_isValidLatLng(driverPoint)) driverPoint!,
      if (_currentPosition != null)
        LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
    ];

    try {
      if (points.isEmpty) {
        _mapController.move(_fallbackCenter, TransitooMapStyle.initialZoom);
        _hasFittedOnce = true;
        return;
      }

      if (points.length == 1) {
        _mapController.move(points.first, 15.5);
        _hasFittedOnce = true;
        return;
      }

      // Skip microscopic bounds — avoids tiny-panics.
      final span = _distanceM(points.first, points.last);
      if (span < 50) {
        _mapController.move(points.first, 15.5);
        _hasFittedOnce = true;
        return;
      }

      final bounds = LatLngBounds.fromPoints(points);
      final camera = _mapController.camera;

      // Map layout size; fall back to MediaQuery if layout hasn't sized yet.
      final screenH =
          camera.size.height == 0
              ? MediaQuery.sizeOf(context).height
              : camera.size.height;
      final screenW =
          camera.size.width == 0
              ? MediaQuery.sizeOf(context).width
              : camera.size.width;

      if (screenH == 0 || screenW == 0) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fitCamera(force: force),
        );
        return;
      }

      // Top: app bars / safe area. Bottom: booking sheet (~45% of screen).
      double padTop = 160.0;
      double padBottom = 340.0;
      double padLeft = 48.0;
      double padRight = 48.0;

      // Never let padding eat more than 80% of the viewport.
      if (padTop + padBottom > screenH * 0.8) {
        padTop = screenH * 0.15;
        padBottom = screenH * 0.15;
      }
      if (padLeft + padRight > screenW * 0.8) {
        padLeft = screenW * 0.1;
        padRight = screenW * 0.1;
      }

      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: EdgeInsets.fromLTRB(padLeft, padTop, padRight, padBottom),
          minZoom: 5,
          maxZoom: 16,
        ),
      );

      // Safety net: if fitCamera produced a non-finite state, recover.
      final c = _mapController.camera.center;
      if (!c.latitude.isFinite ||
          !c.longitude.isFinite ||
          !_mapController.camera.zoom.isFinite) {
        _mapController.move(points.first, 15.5);
      }
      _hasFittedOnce = true;
    } catch (e, st) {
      print('[MapOverlay] _fitCamera error: $e\n$st');
      try {
        _mapController.move(
          points.isNotEmpty ? points.first : _fallbackCenter,
          TransitooMapStyle.initialZoom,
        );
      } catch (_) {}
    }
  }

  void _recenter() {
    HapticFeedback.lightImpact();
    if (_currentPosition != null) {
      _mapController.move(
        LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
        15.5,
      );
    } else if (_displayedDriverPos != null) {
      // NEW: no GPS user position → jump to the driver instead.
      _mapController.move(_displayedDriverPos!, 15);
    } else if (widget.showUserLocation) {
      _initLocation();
    } else {
      _fitCamera(force: true);
    }
    widget.onRecenter?.call();
  }

  // ═══════════════════════════════════════════════════════════
  // VALIDATION HELPERS
  // ═══════════════════════════════════════════════════════════
  bool _isValidLatLng(LatLng? p) {
    if (p == null) return false;
    if (!p.latitude.isFinite || !p.longitude.isFinite) return false;
    if (p.latitude == 0 && p.longitude == 0) return false;
    return p.latitude >= -90 &&
        p.latitude <= 90 &&
        p.longitude >= -180 &&
        p.longitude <= 180;
  }

  List<LatLng> _validRoutePoints() =>
      (widget.routePoints ?? const [])
          .where(_isValidLatLng)
          .toList(growable: false);

  // ═══════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final route = _validRoutePoints();
    final markers = _buildMarkers();
    final accuracyCircle = _buildAccuracyCircle();

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _fallbackCenter,
            initialZoom: TransitooMapStyle.initialZoom,
            minZoom: TransitooMapStyle.minZoom,
            maxZoom: TransitooMapStyle.maxZoom,
            // No rotation: keeps consumer maps oriented north-up.
            interactionOptions: const InteractionOptions(
              flags:
                  InteractiveFlag.drag |
                  InteractiveFlag.pinchZoom |
                  InteractiveFlag.doubleTapZoom |
                  InteractiveFlag.flingAnimation,
            ),
            onMapReady: () {
              print('[MapOverlay] map ready');
              _mapReady = true;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _fitCamera(force: true),
              );
            },
          ),
          children: [
            // ── Free OSM tiles (User-Agent set from the package name —
            //    required by the OSM tile usage policy) ──
            TileLayer(
              urlTemplate: TransitooMapStyle.tileUrlTemplate,
              userAgentPackageName: 'com.example.client_app',
              maxNativeZoom: 19,
              errorTileCallback:
                  (tile, error, stackTrace) =>
                      print('[MapOverlay] tile error: $error'),
            ),

            // ── GPS accuracy circle (meters) ──
            if (accuracyCircle != null)
              CircleLayer(circles: [accuracyCircle]),

            // ── Route polyline: MINIMALIST thin core + white casing ──
            if (route.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: route,
                    strokeWidth: TransitooMapStyle.routeWidth,
                    color: TransitooMapStyle.routeColor,
                    borderStrokeWidth: TransitooMapStyle.routeBorderWidth,
                    borderColor: TransitooMapStyle.routeBorderColor,
                    strokeCap: StrokeCap.round,
                    strokeJoin: StrokeJoin.round,
                  ),
                ],
              ),

            // ── Fully custom Flutter-widget markers ──
            if (markers.isNotEmpty) MarkerLayer(markers: markers),
          ],
        ),

        // Recenter button (same slot as before — sits above the sheet).
        if (widget.showUserLocation || _currentPosition != null)
          Positioned(
            right: 16,
            bottom: 280,
            child: GestureDetector(
              onTap: _recenter,
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainerLowest,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.deepNavy.withOpacity(0.15),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  LucideIcons.crosshair,
                  size: 20,
                  color: AppColors.deepNavy,
                ),
              ),
            ),
          ),

        if (_isLocating)
          const Positioned(
            top: 80,
            left: 0,
            right: 0,
            child: Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.deepNavy,
                ),
              ),
            ),
          ),

        // ── OSM attribution (REQUIRED — free tiles condition) ──
        const Positioned(
          right: 0,
          bottom: 0,
          child: _MapAttribution(),
        ),
      ],
    );
  }

  CircleMarker? _buildAccuracyCircle() {
    if (!widget.showUserLocation || _currentPosition == null) return null;
    final p = LatLng(
      _currentPosition!.latitude,
      _currentPosition!.longitude,
    );
    return CircleMarker(
      point: p,
      radius: _currentPosition!.accuracy,
      useRadiusInMeter: true,
      color: AppColors.fleetGreen.withOpacity(0.15),
      borderColor: AppColors.fleetGreen.withOpacity(0.4),
      borderStrokeWidth: 1,
    );
  }

  List<Marker> _buildMarkers() {
    final l = AppLocalizations.of(context);
    final markers = <Marker>[];

    // ── User location dot (replaces Google's myLocationEnabled) ──
    if (widget.showUserLocation && _currentPosition != null) {
      markers.add(
        Marker(
          point: LatLng(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
          ),
          width: 30,
          height: 30,
          alignment: Alignment.center,
          child: const IgnorePointer(child: _UserLocationDot()),
        ),
      );
    }

    // ── Pickup pin ──
    final pickup = widget.pickup;
    if (pickup != null && _isValidLatLng(pickup.latLng)) {
      markers.add(
        Marker(
          point: pickup.latLng,
          width: TransitooMapStyle.pinBoxWidth,
          height: TransitooMapStyle.pinBoxHeight,
          alignment: Alignment.center,
          child: IgnorePointer(
            child: _PinMarker(
              icon: LucideIcons.package,
              color: AppColors.fleetGreen,
              label: l.t('map.pickup'),
            ),
          ),
        ),
      );
    }

    // ── Delivery pin ──
    final delivery = widget.delivery;
    if (delivery != null && _isValidLatLng(delivery.latLng)) {
      markers.add(
        Marker(
          point: delivery.latLng,
          width: TransitooMapStyle.pinBoxWidth,
          height: TransitooMapStyle.pinBoxHeight,
          alignment: Alignment.center,
          child: IgnorePointer(
            child: _PinMarker(
              icon: LucideIcons.map_pin,
              color: AppColors.navOrange,
              label: l.t('map.delivery'),
            ),
          ),
        ),
      );
    }

    // ── Animated AVATAR driver marker ──
    final driver = _displayedDriverPos;
    if (driver != null && _isValidLatLng(driver)) {
      markers.add(
        Marker(
          point: driver,
          width: TransitooMapStyle.driverMarkerSize,
          height: TransitooMapStyle.driverMarkerSize,
          alignment: Alignment.center,
          child: IgnorePointer(
            child: _DriverMarker(
              bearing: _driverBearing,
              avatarUrl: widget.driverAvatarUrl,
              driverName: widget.driverName,
            ),
          ),
        ),
      );
    }

    return markers;
  }
}

// ═══════════════════════════════════════════════════════════
// MARKER WIDGETS
// ═══════════════════════════════════════════════════════════

class _PinMarker extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;

  const _PinMarker({
    required this.icon,
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: TransitooMapStyle.pinBoxWidth,
      height: TransitooMapStyle.pinBoxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Bubble (height 30 + tail 10 = 40 = half of the 80 box)
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(15),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.15),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Tail — tip touches the coordinate exactly.
          Container(
            width: 3,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

/// AVATAR driver marker — photo / generated avatar with initials fallback
/// and a small heading chevron badge that rotates with the travel bearing.
class _DriverMarker extends StatelessWidget {
  final double bearing; // degrees, 0 = north
  final String? avatarUrl; // backend photo OR DiceBear URL (nullable)
  final String? driverName; // initials fallback

  const _DriverMarker({
    required this.bearing,
    this.avatarUrl,
    this.driverName,
  });

  String get _initials {
    final parts =
        (driverName ?? '')
            .trim()
            .split(RegExp(r'\s+'))
            .where((p) => p.isNotEmpty)
            .toList();
    if (parts.isEmpty) return '';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: TransitooMapStyle.driverMarkerSize,
      height: TransitooMapStyle.driverMarkerSize,
      child: Stack(
        children: [
          // Soft halo
          Container(
            width: TransitooMapStyle.driverMarkerSize,
            height: TransitooMapStyle.driverMarkerSize,
            decoration: BoxDecoration(
              color: AppColors.fleetGreen.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
          ),

          // Avatar with white ring
          Center(
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.deepNavy,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.25),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipOval(
                child:
                    (avatarUrl != null && avatarUrl!.isNotEmpty)
                        ? Image.network(
                          avatarUrl!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => _fallbackAvatar(),
                        )
                        : _fallbackAvatar(),
              ),
            ),
          ),

          // Heading chevron badge (bottom-right)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: AppColors.deepNavy,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: Center(
                child: Transform.rotate(
                  angle: bearing * math.pi / 180.0,
                  child: const Icon(
                    Icons.navigation, // points north at 0°
                    color: Colors.white,
                    size: 13,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Initials on navy — used when there is no avatar URL, the avatar
  /// fails to load (offline), or the name is missing.
  Widget _fallbackAvatar() {
    final initials = _initials;
    if (initials.isEmpty) {
      return const Icon(LucideIcons.user, color: Colors.white, size: 18);
    }
    return Center(
      child: Text(
        initials,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 16,
        ),
      ),
    );
  }
}

class _UserLocationDot extends StatelessWidget {
  const _UserLocationDot();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 30,
      height: 30,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.2),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          Container(
            width: 16,
            height: 16,
            decoration: const BoxDecoration(
              color: Color(0xFF2196F3), // classic "blue dot"
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
// OSM ATTRIBUTION — REQUIRED when using free OpenStreetMap tiles.
// ═══════════════════════════════════════════════════════════
class _MapAttribution extends StatelessWidget {
  const _MapAttribution();

  Future<void> _openCopyright() async {
    final uri = Uri.parse('https://www.openstreetmap.org/copyright');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      print('[MapOverlay] attribution link failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _openCopyright,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xB3FFFFFF),
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Text(
          '© OpenStreetMap contributors',
          style: TextStyle(fontSize: 10, color: Color(0xDD000000)),
        ),
      ),
    );
  }
}