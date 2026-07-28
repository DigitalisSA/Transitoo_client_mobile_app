// lib/core/utils/location_utils.dart
// Location helpers for Google Maps coordinates and route calculations.

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

class LocationPlace {
  final String id;
  final String name;
  final String address;
  final LatLng latLng;

  const LocationPlace({
    required this.id,
    required this.name,
    required this.address,
    required this.latLng,
  });

  @override
  String toString() => 'LocationPlace($name, $latLng)';
}

// Calculate distance between two points in km (Haversine)
double calculateDistanceKm(LatLng a, LatLng b) {
  const double earthRadius = 6371.0; // km

  final double dLat = _toRadians(b.latitude - a.latitude);
  final double dLng = _toRadians(b.longitude - a.longitude);

  final double sinDLat2 = sin(dLat / 2);
  final double sinDLng2 = sin(dLng / 2);

  final double aa = sinDLat2 * sinDLat2 +
      cos(_toRadians(a.latitude)) *
          cos(_toRadians(b.latitude)) *
          sinDLng2 *
          sinDLng2;

  final double cc = 2 * atan2(sqrt(aa), sqrt(1 - aa));

  return earthRadius * cc;
}

double _toRadians(double degrees) => degrees * (3.141592653589793 / 180.0);

/// Reverse geocode coordinates into a human-readable address.
/// Uses the Geocoding API (maps.googleapis.com).
Future<String> reverseGeocode(double lat, double lng, String apiKey) async {
  try {
    final uri = Uri.parse('https://maps.googleapis.com/maps/api/geocode/json')
        .replace(queryParameters: {
      'latlng': '$lat,$lng',
      'key': apiKey,
      'language': 'en',
    });

    debugPrint('[geocode] Request: $lat,$lng');

    final response = await http.get(
      uri,
      headers: {
        'X-Android-Package': 'com.example.client_app',
        'X-Android-Cert': 'AE473E021430A5720084AA782EC525933A333316',
      },
    );

    debugPrint('[geocode] HTTP ${response.statusCode}');

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final results = data['results'] as List<dynamic>?;

      if (results != null && results.isNotEmpty) {
        final first = results.first as Map<String, dynamic>;
        final address = first['formatted_address'] as String?;
        debugPrint('[geocode] Address found: ${address ?? "Current Location"}');
        return address ?? 'Current Location';
      }

      debugPrint('[geocode] No results returned');
    } else {
      debugPrint('[geocode] Error body: ${response.body}');
    }
  } catch (e) {
    debugPrint('[geocode] Reverse geocode error: $e');
  }

  return 'Current Location';
}

Future<List<LatLng>> fetchRealRoute(
  LatLng origin,
  LatLng destination,
  String apiKey, {
  String travelMode = 'driving',
}) async {
  try {
    final uri = Uri.parse(
      'https://maps.googleapis.com/maps/api/directions/json',
    ).replace(
      queryParameters: {
        'origin': '${origin.latitude},${origin.longitude}',
        'destination': '${destination.latitude},${destination.longitude}',
        'mode': travelMode,
        'alternatives': 'false',
        'key': apiKey,
      },
    );

    debugPrint('================ ROUTE REQUEST ================');
    debugPrint('FROM: ${origin.latitude},${origin.longitude}');
    debugPrint('TO  : ${destination.latitude},${destination.longitude}');
    print('ROUTE REQUEST');

    final response = await http.get(uri);

    debugPrint('HTTP: ${response.statusCode}');
    debugPrint(response.body);

    if (response.statusCode != 200) {
      return [];
    }

    final data = jsonDecode(response.body);

    if (data['status'] != 'OK') {
      print('');
      print('========== ROUTE ERROR ==========');
      print('STATUS: ${data['status']}');

      if (data['error_message'] != null) {
        print(data['error_message']);
      }

      print('===============================');

      return [];
    }

    final routes = data['routes'];

    if (routes == null || routes.isEmpty) {
      return [];
    }

    final encoded =
        routes[0]['overview_polyline']?['points'];

    if (encoded == null) {
      return [];
    }

    final decoded = _decodePolyline(encoded);

    final cleaned = <LatLng>[];

    LatLng? previous;

    for (final p in decoded) {
      if (previous == null ||
          calculateDistanceKm(previous, p) > 0.01) {
        cleaned.add(p);
        previous = p;
      }
    }

    debugPrint(
      'ROUTE POINTS → raw=${decoded.length} cleaned=${cleaned.length}',
    );

    return cleaned;
  } catch (e) {
    debugPrint('ROUTE ERROR: $e');
    return [];
  }
}

/// Decode Google Maps encoded polyline string into LatLng list.
List<LatLng> _decodePolyline(String encoded) {
  final List<LatLng> points = [];
  int index = 0;
  int len = encoded.length;
  int lat = 0;
  int lng = 0;

  while (index < len) {
    int b;
    int shift = 0;
    int result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    int dlat = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lat += dlat;

    shift = 0;
    result = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    int dlng = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lng += dlng;

    points.add(LatLng(lat / 1E5, lng / 1E5));
  }

  return points;
}