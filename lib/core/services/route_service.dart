// lib/core/services/route_service.dart
// Free road routing via OSRM (Open Source Routing Machine over OpenStreetMap).
//
// Returns:
//  - Real road-following polylines (GeoJSON coordinates → LatLng list)
//  - Total distance (km) + duration (min)
//  - Turn-by-turn steps (OSRM maneuvers → human instructions)
//
// PRODUCTION DEPLOYMENT NOTE:
//  The public demo server (https://router.project-osrm.org) has NO SLA and is
//  rate-limited. For production, self-host OSRM with a Cameroon extract:
//    1. Download https://download.geofabrik.de/africa/cameroon-latest.osm.pbf
//    2. docker run -t -v "$(pwd):/data" ghcr.io/project-osrm/osrm-backend:latest \
//         osrm-extract -p /opt/car.lua /data/cameroon-latest.osm.pbf
//       docker run -t -v "$(pwd):/data" ghcr.io/project-osrm/osrm-backend:latest \
//         osrm-partition /data/cameroon-latest.osrm
//       docker run -t -v "$(pwd):/data" ghcr.io/project-osrm/osrm-backend:latest \
//         osrm-customize /data/cameroon-latest.osrm
//    3. docker run -d -p 5000:5000 ghcr.io/project-osrm/osrm-backend:latest \
//         osrm-routed --algorithm mld /data/cameroon-latest.osrm
//    4. Point [routerBaseUrl] to http://<your-host>:5000
//  The API contract below is identical for the public and self-hosted servers.

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// One turn-by-turn instruction ("Turn left onto Rue X").
class RouteStep {
  final String instruction;
  final String roadName;
  final String maneuverType; // OSRM raw type (depart, turn, roundabout…)
  final String maneuverModifier; // OSRM raw modifier (left, right, uturn…)
  final double distanceKm;
  final double durationMinutes;

  const RouteStep({
    required this.instruction,
    required this.roadName,
    required this.maneuverType,
    required this.maneuverModifier,
    required this.distanceKm,
    required this.durationMinutes,
  });
}

/// Full road-following route between two points.
class RouteResult {
  final List<LatLng> points;
  final double distanceKm;
  final double durationMinutes;
  final List<RouteStep> steps;

  const RouteResult({
    required this.points,
    required this.distanceKm,
    required this.durationMinutes,
    required this.steps,
  });

  bool get hasSteps => steps.isNotEmpty;
}

class RouteService {
  RouteService._();

  /// Swap for your self-hosted instance in production (see file header).
  static const String routerBaseUrl = 'https://router.project-osrm.org';
  static const Duration timeout = Duration(seconds: 15);

  /// GET /route/v1/driving/{lng,lat};{lng,lat}
  ///   ?overview=full&geometries=geojson&steps=true
  static Future<RouteResult?> getRoute({
    required LatLng origin,
    required LatLng destination,
  }) async {
    if (!_isValid(origin) || !_isValid(destination)) {
      print('[RouteService] skipped — invalid coords');
      return null;
    }

    // ⚠️ OSRM expects [longitude, latitude] order!
    final path =
        '${origin.longitude},${origin.latitude};'
        '${destination.longitude},${destination.latitude}';

    final uri = Uri.parse('$routerBaseUrl/route/v1/driving/$path').replace(
      queryParameters: const {
        'overview': 'full',
        'geometries': 'geojson',
        'steps': 'true',
        'alternatives': 'false',
      },
    );

    print('[RouteService] GET $uri');

    try {
      final response = await http
          .get(uri, headers: {'accept': 'application/json'})
          .timeout(timeout);
      print('[RouteService] ← ${response.statusCode}');
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['code'] != 'Ok') {
        print('[RouteService] no route (code=${decoded['code']})');
        return null;
      }

      final routes = decoded['routes'] as List?;
      if (routes == null || routes.isEmpty) return null;
      final route = routes.first as Map<String, dynamic>;

      // ── Polyline: GeoJSON coordinates are [lng, lat] pairs ──
      final points = <LatLng>[];
      final coords = route['geometry']?['coordinates'];
      if (coords is List) {
        for (final c in coords) {
          if (c is List && c.length >= 2) {
            final lng = (c[0] as num?)?.toDouble();
            final lat = (c[1] as num?)?.toDouble();
            if (lat == null || lng == null) continue;
            if (!_isValid(LatLng(lat, lng))) continue;
            points.add(LatLng(lat, lng));
          }
        }
      }
      if (points.length < 2) return null;

      final distanceKm =
          ((route['distance'] as num?)?.toDouble() ?? 0) / 1000.0;
      final durationMinutes =
          ((route['duration'] as num?)?.toDouble() ?? 0) / 60.0;

      // ── Turn-by-turn steps (legs[].steps[].maneuver) ──
      final steps = <RouteStep>[];
      final legs = route['legs'];
      if (legs is List) {
        for (final leg in legs) {
          if (leg is! Map) continue;
          final legSteps = leg['steps'];
          if (legSteps is! List) continue;
          for (final s in legSteps) {
            if (s is! Map) continue;
            final maneuver = s['maneuver'];
            final m = maneuver is Map ? maneuver : const {};
            final name = s['name']?.toString() ?? '';
            steps.add(
              RouteStep(
                instruction: _instruction(
                  m['type']?.toString() ?? '',
                  m['modifier']?.toString() ?? '',
                  name,
                ),
                roadName: name,
                maneuverType: m['type']?.toString() ?? '',
                maneuverModifier: m['modifier']?.toString() ?? '',
                distanceKm: ((s['distance'] as num?)?.toDouble() ?? 0) / 1000.0,
                durationMinutes:
                    ((s['duration'] as num?)?.toDouble() ?? 0) / 60.0,
              ),
            );
          }
        }
      }

      print(
        '[RouteService] route ok → ${points.length} pts, '
        '${distanceKm.toStringAsFixed(1)} km, '
        '${durationMinutes.toStringAsFixed(0)} min, ${steps.length} steps',
      );

      return RouteResult(
        points: points,
        distanceKm: distanceKm,
        durationMinutes: durationMinutes,
        steps: steps,
      );
    } catch (e) {
      print('[RouteService] error: $e');
      return null;
    }
  }

  /// Human-readable instruction from an OSRM maneuver.
  static String _instruction(String type, String modifier, String road) {
    final roadName = road.trim();
    final onto = roadName.isEmpty ? '' : ' onto $roadName';
    final on = roadName.isEmpty ? '' : ' on $roadName';

    switch (type) {
      case 'depart':
        return roadName.isEmpty ? 'Start your journey' : 'Head out$on';
      case 'arrive':
        return 'Arrive at your destination';
      case 'turn':
        switch (modifier) {
          case 'left':
            return 'Turn left$onto';
          case 'right':
            return 'Turn right$onto';
          case 'sharp left':
            return 'Make a sharp left turn$onto';
          case 'sharp right':
            return 'Make a sharp right turn$onto';
          case 'uturn':
            return 'Make a U-turn$onto';
          default:
            return 'Turn$onto';
        }
      case 'new name':
      case 'continue':
      case 'notification':
        return modifier.isEmpty
            ? 'Continue$on'
            : 'Continue ${modifier}$on';
      case 'merge':
        return 'Merge$onto';
      case 'on ramp':
        return 'Take the ramp$onto';
      case 'off ramp':
        return 'Take the exit$onto';
      case 'fork':
        return 'Keep ${modifier.isEmpty ? 'straight' : modifier}$onto';
      case 'end of road':
        return 'Turn ${modifier.isEmpty ? '' : modifier}$onto';
      case 'roundabout':
      case 'rotary':
        return 'Enter the roundabout$onto';
      case 'roundabout turn':
        return 'At the roundabout, turn $modifier$onto';
      case 'exit roundabout':
      case 'exit rotary':
        return 'Exit the roundabout$onto';
      default:
        return 'Continue$on';
    }
  }

  static bool _isValid(LatLng p) {
    if (!p.latitude.isFinite || !p.longitude.isFinite) return false;
    if (p.latitude == 0 && p.longitude == 0) return false;
    return p.latitude >= -90 &&
        p.latitude <= 90 &&
        p.longitude >= -180 &&
        p.longitude <= 180;
  }
}