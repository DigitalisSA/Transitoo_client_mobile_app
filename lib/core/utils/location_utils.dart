// lib/core/utils/location_utils.dart

import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../services/route_service.dart';

const String _nominatimBaseUrl = 'https://nominatim.openstreetmap.org';

/// ⚠️ Replace the contact e-mail with your real one (Nominatim policy).
const String _userAgent =
    'TransitooClient/1.0 (Android; contact: support@digitalissa.com)';

const Duration _geocodeTimeout = Duration(seconds: 10);

// ═══════════════════════════════════════════════════════════
// CAMEROON-ONLY SCOPE — bookings are available in Cameroon only.
// Every search is hard-filtered server-side (countrycodes + bounded
// viewbox) AND client-side (bounds check) so no foreign place can
// ever land in the pickup / drop-off fields.
// ═══════════════════════════════════════════════════════════
const String _kCountryCodes = 'cm';
const double _kCameroonMinLat = 1.65;
const double _kCameroonMaxLat = 13.10;
const double _kCameroonMinLng = 8.48;
const double _kCameroonMaxLng = 16.20;

/// Default centre for manual / approximate placement (Yaoundé, Cameroon).
const LatLng kCameroonCenter = LatLng(3.8480, 11.5021);

/// True when [lat]/[lng] fall inside Cameroon's bounding box.
bool isWithinCameroon(double lat, double lng) {
  if (!lat.isFinite || !lng.isFinite) return false;
  return lat >= _kCameroonMinLat &&
      lat <= _kCameroonMaxLat &&
      lng >= _kCameroonMinLng &&
      lng <= _kCameroonMaxLng;
}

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

/// Haversine distance in km (unchanged logic — works with latlong2.LatLng).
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

// ═══════════════════════════════════════════════════════════
// REVERSE GEOCODING (Nominatim) — replaces the Google Geocoding API.
// The old [apiKey] parameter is kept (optional, IGNORED) so existing
// call sites keep compiling.
// ═══════════════════════════════════════════════════════════
Future<String> reverseGeocode(double lat, double lng, [String? apiKey]) async {
  try {
    final uri = Uri.parse('$_nominatimBaseUrl/reverse').replace(
      queryParameters: {
        'format': 'jsonv2',
        'lat': '$lat',
        'lon': '$lng',
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'en',
      },
    );

    print('[geocode] reverse → $lat,$lng');

    final response = await http
        .get(
          uri,
          headers: {'User-Agent': _userAgent, 'Accept': 'application/json'},
        )
        .timeout(_geocodeTimeout);

    print('[geocode] ← ${response.statusCode}');

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        // Build a short "street, city" style address like the Google version.
        final a = data['address'] as Map<String, dynamic>?;
        if (a != null) {
          final road = a['road']?.toString();
          final house = a['house_number']?.toString();
          final city =
              (a['city'] ?? a['town'] ?? a['village'] ?? a['municipality'])
                  ?.toString();
          final suburb =
              (a['suburb'] ?? a['neighbourhood'] ?? a['city_district'])
                  ?.toString();

          final parts = <String>[];
          if (road != null) parts.add(house != null ? '$house $road' : road);
          if (city != null && !parts.contains(city)) {
            parts.add(city);
          } else if (suburb != null) {
            parts.add(suburb);
          }
          if (parts.isNotEmpty) return parts.join(', ');
        }

        final display = data['display_name']?.toString();
        if (display != null && display.isNotEmpty) return display;
      }
    } else {
      print('[geocode] error body: ${response.body}');
    }
  } catch (e) {
    print('[geocode] reverse geocode error: $e');
  }

  // Same failure contract as the previous implementation.
  return 'Current Location';
}

// ═══════════════════════════════════════════════════════════
// FORWARD SEARCH / AUTOCOMPLETE (Nominatim) — replaces Google Places.
// ═══════════════════════════════════════════════════════════
Future<List<LocationPlace>> searchPlaces(
  String query, {
  String language = 'en',
  int limit = 6,
}) async {
  final q = query.trim();
  if (q.length < 3) return const [];

  try {
    final uri = Uri.parse('$_nominatimBaseUrl/search').replace(
      queryParameters: {
        'q': q,
        'format': 'jsonv2',
        'limit': '$limit',
        'addressdetails': '1',
        'accept-language': language,
        // ── Cameroon-only (hard server-side filter) ──
        'countrycodes': _kCountryCodes,
        'viewbox':
            '$_kCameroonMinLng,$_kCameroonMaxLat,$_kCameroonMaxLng,$_kCameroonMinLat',
        'bounded': '1',
      },
    );

    final response = await http
        .get(
          uri,
          headers: {'User-Agent': _userAgent, 'Accept': 'application/json'},
        )
        .timeout(_geocodeTimeout);

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data is List) {
        final results = <LocationPlace>[];
        for (final item in data) {
          if (item is! Map<String, dynamic>) continue;
          final lat = double.tryParse(item['lat']?.toString() ?? '');
          final lng = double.tryParse(item['lon']?.toString() ?? '');
          if (lat == null || lng == null || !_isValidCoord(lat, lng)) continue;
          if (!isWithinCameroon(lat, lng)) continue;

          final displayName = item['display_name']?.toString() ?? '';
          final name = item['name']?.toString();

          results.add(
            LocationPlace(
              id:
                  item['osm_id']?.toString() ??
                  item['place_id']?.toString() ??
                  '${lat}_$lng',
              name:
                  (name != null && name.trim().isNotEmpty)
                      ? name
                      : _shortName(displayName),
              address: displayName,
              latLng: LatLng(lat, lng),
            ),
          );
        }
        print('[geocode] search "$q" → ${results.length} results');
        return results;
      }
    } else {
      print('[geocode] search HTTP ${response.statusCode}');
    }
  } catch (e) {
    print('[geocode] search error: $e');
  }
  return const [];
}

/// Best-effort geocoding of raw text (the "use text" manual fallback).
Future<LocationPlace?> geocodeText(String text, {String language = 'en'}) async {
  final results = await searchPlaces(text, language: language, limit: 1);
  return results.isEmpty ? null : results.first;
}

String _shortName(String displayName) {
  final first = displayName.split(',').first.trim();
  return first.isEmpty ? displayName : first;
}

// ═══════════════════════════════════════════════════════════
// ROUTING (OSRM — real road-following polylines + turn-by-turn).
// Backward-compatible wrapper: the old Google Directions call returned
// only points — this returns the OSRM polyline. The [apiKey] parameter
// is kept (optional, IGNORED) so existing call sites keep compiling.
// Need distance/duration/steps? Call RouteService.getRoute directly.
// ═══════════════════════════════════════════════════════════
Future<List<LatLng>> fetchRealRoute(
  LatLng origin,
  LatLng destination, [
  String? apiKey,
]) async {
  final result = await RouteService.getRoute(
    origin: origin,
    destination: destination,
  );
  return result?.points ?? const [];
}

bool _isValidCoord(double lat, double lng) {
  if (!lat.isFinite || !lng.isFinite) return false;
  if (lat == 0 && lng == 0) return false;
  return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
}