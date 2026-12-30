// lib/core/services/location_service.dart
// GPS location service: permissions, current position, stream updates.
//
// UPDATED:
//  • handlePermission() is SERIALIZED — concurrent callers (booking sheet
//    + map overlay) await the SAME request, so Android never shows two
//    permission dialogs and never auto-cancels an in-flight request.
//  • getCurrentPosition() has a time limit + last-known-position fallback,
//    so a slow GPS fix can no longer leave the booking flow hanging.
import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

class LocationService {
  LocationService._();

  // ── Serialized permission gate (one system dialog at a time) ──
  static Future<bool>? _permissionRequest;

  static Future<bool> handlePermission() {
    final inFlight = _permissionRequest;
    if (inFlight != null) {
      print('[LocationService] Permission already in flight — awaiting it');
      return inFlight;
    }
    final request = _handlePermission();
    _permissionRequest = request;
    unawaited(request.whenComplete(() => _permissionRequest = null));
    return request;
  }

  // ── Check & request permissions ──
  static Future<bool> _handlePermission() async {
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

  // ── Get current position once (bounded wait + last-known fallback) ──
  static Future<Position?> getCurrentPosition() async {
    final hasPermission = await handlePermission();
    if (!hasPermission) return null;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      print(
        '[LocationService] Position: ${position.latitude}, ${position.longitude}',
      );
      return position;
    } catch (e) {
      print('[LocationService] Fix failed: $e — trying last known position');
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          print(
            '[LocationService] Last known: ${last.latitude}, ${last.longitude}',
          );
          return last;
        }
      } catch (_) {}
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