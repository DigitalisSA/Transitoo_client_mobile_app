// lib/core/widgets/map_overlay.dart
// Google Maps overlay with pickup/delivery markers and route polyline.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../utils/location_utils.dart';

class MapOverlay extends StatefulWidget {
  final LocationPlace? pickup;
  final LocationPlace? delivery;
  final List<LatLng>? routePoints;
  final LatLng? driverPosition;
  final bool showUserLocation;
  final VoidCallback? onRecenter;

  const MapOverlay({
    super.key,
    this.pickup,
    this.delivery,
    this.routePoints,
    this.driverPosition,
    this.showUserLocation = false,
    this.onRecenter,
  });

  @override
  State<MapOverlay> createState() => _MapOverlayState();
}

class _MapOverlayState extends State<MapOverlay> {
  GoogleMapController? _mapController;
  Position? _currentPosition;
  bool _isLocating = false;
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  Set<Circle> _circles = {};

  static const CameraPosition _defaultPosition = CameraPosition(
    target: LatLng(3.8480, 11.5021),
    zoom: 13,
  );

  @override
  void initState() {
    super.initState();
    if (widget.showUserLocation) {
      _initLocation();
    }
  }

  @override
  void didUpdateWidget(covariant MapOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateMarkersAndCamera();
  }

  Future<void> _initLocation() async {
    if (!mounted) return;
    setState(() => _isLocating = true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() => _isLocating = false);
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() => _isLocating = false);
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        setState(() => _isLocating = false);
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      if (mounted) {
        setState(() {
          _currentPosition = position;
          _isLocating = false;
        });
        _updateMarkersAndCamera();
      }
    } catch (e) {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _updateMarkersAndCamera() {
    final l = AppLocalizations.of(context);
    final newMarkers = <Marker>{};
    final newCircles = <Circle>{};

    if (widget.showUserLocation && _currentPosition != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('current_location'),
          position: LatLng(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
          ),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueAzure,
          ),
          infoWindow: InfoWindow(title: l.t('map.yourLocation')),
        ),
      );

      newCircles.add(
        Circle(
          circleId: const CircleId('accuracy'),
          center: LatLng(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
          ),
          radius: _currentPosition!.accuracy,
          fillColor: AppColors.fleetGreen.withOpacity(0.15),
          strokeColor: AppColors.fleetGreen.withOpacity(0.4),
          strokeWidth: 1,
        ),
      );
    }

    if (widget.pickup != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('pickup'),
          position: widget.pickup!.latLng,
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueGreen,
          ),
          infoWindow: InfoWindow(title: l.t('map.pickup'), snippet: widget.pickup!.name),
        ),
      );
    }

    if (widget.delivery != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('delivery'),
          position: widget.delivery!.latLng,
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueOrange,
          ),
          infoWindow: InfoWindow(
            title: l.t('map.delivery'),
            snippet: widget.delivery!.name,
          ),
        ),
      );
    }

    if (widget.driverPosition != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('driver'),
          position: widget.driverPosition!,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueBlue),
          infoWindow: InfoWindow(title: l.t('map.driver')),
        ),
      );
    }

    setState(() {
      _markers = newMarkers;
      _circles = newCircles;
    });

    final newPolylines = <Polyline>{};
    if (widget.routePoints != null && widget.routePoints!.length >= 2) {
      newPolylines.add(
        Polyline(
          polylineId: const PolylineId('route'),
          points: widget.routePoints!,
          visible: true,
          color: Colors.deepPurple,
          width: 14,
          geodesic: true,
          zIndex: 999,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          jointType: JointType.round,
        ),
      );
    }
    setState(() => _polylines = newPolylines);

    _fitCamera();
  }

  void _fitCamera() {
    if (_mapController == null) return;

    final positions = <LatLng>[];

    if (widget.routePoints != null && widget.routePoints!.isNotEmpty) {
      positions.addAll(widget.routePoints!);
    }

    if (positions.isEmpty) {
      if (widget.pickup != null) {
        positions.add(widget.pickup!.latLng);
      }

      if (widget.delivery != null) {
        positions.add(widget.delivery!.latLng);
      }
    }

    if (positions.isEmpty) return;

    double minLat = positions.first.latitude;
    double maxLat = positions.first.latitude;
    double minLng = positions.first.longitude;
    double maxLng = positions.first.longitude;

    for (final p in positions) {
      minLat = minLat < p.latitude ? minLat : p.latitude;
      maxLat = maxLat > p.latitude ? maxLat : p.latitude;
      minLng = minLng < p.longitude ? minLng : p.longitude;
      maxLng = maxLng > p.longitude ? maxLng : p.longitude;
    }

    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        120,
      ),
    );
  }

  LatLngBounds _boundsFromLatLngList(List<LatLng> list) {
    double? x0, x1, y0, y1;
    for (LatLng latLng in list) {
      if (x0 == null || x1 == null || y0 == null || y1 == null) {
        x0 = x1 = latLng.latitude;
        y0 = y1 = latLng.longitude;
      } else {
        if (latLng.latitude > x1!) x1 = latLng.latitude;
        if (latLng.latitude < x0!) x0 = latLng.latitude;
        if (latLng.longitude > y1!) y1 = latLng.longitude;
        if (latLng.longitude < y0!) y0 = latLng.longitude;
      }
    }
    return LatLngBounds(
      northeast: LatLng(x1!, y1!),
      southwest: LatLng(x0!, y0!),
    );
  }

  void _recenter() {
    HapticFeedback.lightImpact();
    if (_currentPosition != null && _mapController != null) {
      _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
          15,
        ),
      );
    } else if (widget.showUserLocation) {
      _initLocation();
    }
    widget.onRecenter?.call();
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GoogleMap(
          mapType: MapType.normal,
          initialCameraPosition: _defaultPosition,
          markers: _markers,
          polylines: _polylines,
          circles: _circles,
          myLocationEnabled: widget.showUserLocation,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          trafficEnabled: true,
          mapToolbarEnabled: false,
          compassEnabled: false,
          onMapCreated: (controller) {
            _mapController = controller;
            _updateMarkersAndCamera();
          },
        ),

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
      ],
    );
  }
}