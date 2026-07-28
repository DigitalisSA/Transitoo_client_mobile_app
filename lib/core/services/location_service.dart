// lib/core/services/location_service.dart
// GPS location service: permissions, current position, stream updates.

import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class LocationService {
  LocationService._();

  // ── Check & request permissions ──
  static Future<bool> handlePermission() async {
    print('[LocationService] Checking location permissions');

    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      print('[LocationService] Location services disabled');
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        print('[LocationService] Location permission denied');
        return false;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      print('[LocationService] Location permission denied forever');
      return false;
    }

    print('[LocationService] Location permission granted');
    return true;
  }

  // ── Get current position once ──
  static Future<Position?> getCurrentPosition() async {
    final hasPermission = await handlePermission();
    if (!hasPermission) return null;

    try {
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      print(
        '[LocationService] Position: ${position.latitude}, ${position.longitude}',
      );
      return position;
    } catch (e) {
      print('[LocationService] Error getting position: $e');
      return null;
    }
  }

  // ── Convert to LatLng for flutter_map ──
  static LatLng? toLatLng(Position? position) {
    if (position == null) return null;
    return LatLng(position.latitude, position.longitude);
  }

  // ── Position stream for real-time updates ──
  static Stream<Position> getPositionStream() {
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10, // Update every 10 meters
      ),
    );
  }
}