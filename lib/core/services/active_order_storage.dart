// lib/core/services/active_order_storage.dart
//
// FULL persistence of the active booking context.
//
// WHY THIS EXISTS
// ───────────────
// The old code persisted only 7 fields of the order (id, coords, status,
// driverId). After an app restart the "Searching for driver" / pricing
// steps rebuilt with price 0, distance 0, duration 0, no vehicle, no
// fragility — and the flow stage itself was lost.
//
// This storage saves EVERYTHING needed to resume the exact step with
// real data:
//   • the complete OrderResponse (price, distance, duration, createdAt…)
//   • pickup / delivery places (real names + addresses + coordinates)
//   • the selected category (display fields) + selected API vehicle
//   • the fragility level
//   • priceAccepted — the flow stage: false = pricing, true = driver search
//
// Versioned + crash-safe: a corrupt or legacy payload can never crash
// the app; legacy (v1) payloads are migrated and then re-hydrated from
// the server by HomeScreen.
import 'dart:convert';

import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../screens/booking/models/booking_models.dart';
import '../utils/location_utils.dart';

class ActiveOrderSnapshot {
  final OrderResponse order;
  final LocationPlace pickup;
  final LocationPlace delivery;
  final VehicleCategory? category;
  final ApiVehicle? apiVehicle;
  final int? fragilityLevel;

  /// true once the client confirmed the price (acceptPrice succeeded)
  /// → the app must resume at the "Searching for driver" step.
  final bool priceAccepted;

  const ActiveOrderSnapshot({
    required this.order,
    required this.pickup,
    required this.delivery,
    this.category,
    this.apiVehicle,
    this.fragilityLevel,
    required this.priceAccepted,
  });
}

class ActiveOrderStorage {
  ActiveOrderStorage._();

  /// Same key as the legacy format → old installs migrate seamlessly.
  static const String _key = 'active_order';
  static const int _version = 2;

  // ═══════════════════════════════════════════════════════════
  // SAVE
  // ═══════════════════════════════════════════════════════════
  static Future<void> save(ActiveOrderSnapshot s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{
        'v': _version,
        'order': _orderToJson(s.order),
        'pickup': _placeToJson(s.pickup),
        'delivery': _placeToJson(s.delivery),
        'category': s.category == null ? null : _categoryToJson(s.category!),
        'apiVehicle':
            s.apiVehicle == null ? null : _vehicleToJson(s.apiVehicle!),
        'fragilityLevel': s.fragilityLevel,
        'priceAccepted': s.priceAccepted,
      };
      await prefs.setString(_key, jsonEncode(map));
    } catch (e) {
      print('[ActiveOrderStorage] save failed: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // LOAD (v2 + legacy v1 migration, never throws)
  // ═══════════════════════════════════════════════════════════
  static Future<ActiveOrderSnapshot?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await clear();
        return null;
      }

      final snapshot = decoded['v'] == _version
          ? _fromV2(decoded)
          : _fromLegacy(decoded);

      if (snapshot == null) {
        await clear();
        return null;
      }
      return snapshot;
    } catch (e) {
      print('[ActiveOrderStorage] load failed (clearing corrupt data): $e');
      await clear();
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  // ═══════════════════════════════════════════════════════════
  // PARSERS
  // ═══════════════════════════════════════════════════════════
  static ActiveOrderSnapshot? _fromV2(Map<String, dynamic> j) {
    final orderJson = j['order'];
    if (orderJson is! Map<String, dynamic>) return null;
    final order = _orderFromJson(orderJson);
    if (order.id.isEmpty) return null;

    // Places fall back to the order coordinates (names repaired by
    // HomeScreen via reverse geocoding) — never crash on missing data.
    final pickup = j['pickup'] is Map<String, dynamic>
        ? _placeFromJson(j['pickup'] as Map<String, dynamic>)
        : LocationPlace(
            id: 'pickup_${order.pickupLat}_${order.pickupLng}',
            name: '',
            address: '',
            latLng: LatLng(order.pickupLat, order.pickupLng),
          );
    final delivery = j['delivery'] is Map<String, dynamic>
        ? _placeFromJson(j['delivery'] as Map<String, dynamic>)
        : LocationPlace(
            id: 'delivery_${order.dropoffLat}_${order.dropoffLng}',
            name: '',
            address: '',
            latLng: LatLng(order.dropoffLat, order.dropoffLng),
          );

    final catJson = j['category'];
    final vehJson = j['apiVehicle'];

    return ActiveOrderSnapshot(
      order: order,
      pickup: pickup,
      delivery: delivery,
      category:
          catJson is Map<String, dynamic> ? _categoryFromJson(catJson) : null,
      apiVehicle:
          vehJson is Map<String, dynamic> ? _vehicleFromJson(vehJson) : null,
      fragilityLevel:
          j['fragilityLevel'] == null ? null : _i(j['fragilityLevel']),
      priceAccepted: j['priceAccepted'] == true,
    );
  }

  /// Legacy format: {id, pickupLat, pickupLng, dropoffLat, dropoffLng,
  /// status, driverId}. Numeric fields were never saved — HomeScreen
  /// re-hydrates them from the server right after restore.
  static ActiveOrderSnapshot? _fromLegacy(Map<String, dynamic> j) {
    final id = _s(j['id']);
    if (id.isEmpty) return null;

    final pLat = _d(j['pickupLat']);
    final pLng = _d(j['pickupLng']);
    final dLat = _d(j['dropoffLat']);
    final dLng = _d(j['dropoffLng']);
    final driverId = _s(j['driverId']);
    final status = _s(j['status']);

    final order = OrderResponse(
      id: id,
      clientId: '',
      pickupLat: pLat,
      pickupLng: pLng,
      dropoffLat: dLat,
      dropoffLng: dLng,
      vehicleTypeId: 0,
      fragility: 0,
      status: status,
      price: 0,
      distanceKm: 0,
      durationMinutes: 0,
      driverId: driverId.isEmpty ? null : driverId,
      createdAt: '',
      updatedAt: '',
    );

    // Unambiguous post-accept statuses → resume at driver search.
    const postAccept = {
      'SEARCHING_DRIVER',
      'DRIVER_ASSIGNED',
      'IN_PROGRESS',
      'IN_TRANSIT',
      'DELIVERED',
    };

    return ActiveOrderSnapshot(
      order: order,
      pickup: LocationPlace(
        id: 'pickup_${pLat}_$pLng',
        name: '', // empty → HomeScreen reverse-geocodes the real address
        address: '',
        latLng: LatLng(pLat, pLng),
      ),
      delivery: LocationPlace(
        id: 'delivery_${dLat}_$dLng',
        name: '',
        address: '',
        latLng: LatLng(dLat, dLng),
      ),
      category: null,
      apiVehicle: null,
      fragilityLevel: null,
      priceAccepted:
          driverId.isNotEmpty || postAccept.contains(status.toUpperCase()),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // SERIALIZERS
  // ═══════════════════════════════════════════════════════════
  static Map<String, dynamic> _orderToJson(OrderResponse o) => {
        'id': o.id,
        'clientId': o.clientId,
        'pickupLat': o.pickupLat,
        'pickupLng': o.pickupLng,
        'dropoffLat': o.dropoffLat,
        'dropoffLng': o.dropoffLng,
        'vehicleTypeId': o.vehicleTypeId,
        'fragility': o.fragility,
        'status': o.status,
        'price': o.price,
        'distanceKm': o.distanceKm,
        'durationMinutes': o.durationMinutes,
        'driverId': o.driverId,
        'createdAt': o.createdAt,
        'updatedAt': o.updatedAt,
      };

  static OrderResponse _orderFromJson(Map<String, dynamic> j) => OrderResponse(
        id: _s(j['id']),
        clientId: _s(j['clientId']),
        pickupLat: _d(j['pickupLat']),
        pickupLng: _d(j['pickupLng']),
        dropoffLat: _d(j['dropoffLat']),
        dropoffLng: _d(j['dropoffLng']),
        vehicleTypeId: _i(j['vehicleTypeId']),
        fragility: _i(j['fragility']),
        status: _s(j['status']),
        price: _d(j['price']),
        distanceKm: _d(j['distanceKm']),
        durationMinutes: _d(j['durationMinutes']),
        driverId: _s(j['driverId']).isEmpty ? null : _s(j['driverId']),
        createdAt: _s(j['createdAt']),
        updatedAt: _s(j['updatedAt']),
      );

  static Map<String, dynamic> _placeToJson(LocationPlace p) => {
        'id': p.id,
        'name': p.name,
        'address': p.address,
        'lat': p.latLng.latitude,
        'lng': p.latLng.longitude,
      };

  static LocationPlace _placeFromJson(Map<String, dynamic> j) => LocationPlace(
        id: _s(j['id']),
        name: _s(j['name']),
        address: _s(j['address']),
        latLng: LatLng(_d(j['lat']), _d(j['lng'])),
      );

  /// Lightweight on purpose: the vehicules list is re-fetched and
  /// reconciled by HomeScreen after restore (keeps the payload small).
  static Map<String, dynamic> _categoryToJson(VehicleCategory c) => {
        'id': c.id,
        'nom': c.nom,
        'code': c.code,
        'descriptionFr': c.descriptionFr,
        'descriptionEn': c.descriptionEn,
        'iconUrl': c.iconUrl,
        'tarifBase': c.tarifBase,
        'capaciteChargeKg': c.capaciteChargeKg,
        'prixBaseKm': c.prixBaseKm,
        'nombreRoues': c.nombreRoues,
        'capacitePassagers': c.capacitePassagers,
      };

  static VehicleCategory _categoryFromJson(Map<String, dynamic> j) =>
      VehicleCategory(
        id: _i(j['id']),
        nom: _s(j['nom']),
        code: _s(j['code']),
        descriptionFr: j['descriptionFr'] as String?,
        descriptionEn: j['descriptionEn'] as String?,
        iconUrl: j['iconUrl'] as String?,
        tarifBase: _d(j['tarifBase']),
        capaciteChargeKg: _d(j['capaciteChargeKg']),
        prixBaseKm: _d(j['prixBaseKm']),
        nombreRoues: _i(j['nombreRoues']),
        capacitePassagers: _i(j['capacitePassagers']),
        vehicules: const [],
      );

  static Map<String, dynamic> _vehicleToJson(ApiVehicle v) => {
        'id': v.id,
        'vin': v.vin,
        'immatriculation': v.immatriculation,
        'marque': v.marque,
        'modele': v.modele,
        'statut': v.statut,
      };

  static ApiVehicle _vehicleFromJson(Map<String, dynamic> j) => ApiVehicle(
        id: _i(j['id']),
        vin: _s(j['vin']),
        immatriculation: _s(j['immatriculation']),
        marque: _s(j['marque']),
        modele: _s(j['modele']),
        statut: _s(j['statut']),
      );

  // ── Safe scalar parsers (never throw) ──
  static double _d(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0;
    return 0;
  }

  static int _i(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static String _s(dynamic v) => v == null ? '' : v.toString();
}