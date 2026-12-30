// lib/core/services/booking_draft_storage.dart

import 'dart:convert';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../screens/booking/models/booking_models.dart';
import '../../screens/home/booking_sheet.dart' show BookingStep;
import '../utils/location_utils.dart';

class BookingDraft {
  final LocationPlace? pickup;
  final LocationPlace? delivery;
  final VehicleCategory? category;
  final int? fragilityLevel;
  final BookingStep step;

  const BookingDraft({
    this.pickup,
    this.delivery,
    this.category,
    this.fragilityLevel,
    required this.step,
  });
}

class BookingDraftStorage {
  BookingDraftStorage._();

  static const String _key = 'booking_draft';
  static const int _version = 1;

  // ═══ SAVE ═══
  static Future<void> save(BookingDraft d) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Nothing worth resuming → keep storage clean.
      if (d.pickup == null &&
          d.delivery == null &&
          d.category == null &&
          d.step == BookingStep.welcome) {
        await prefs.remove(_key);
        return;
      }
      await prefs.setString(
        _key,
        jsonEncode({
          'v': _version,
          'pickup': d.pickup == null ? null : _placeToJson(d.pickup!),
          'delivery': d.delivery == null ? null : _placeToJson(d.delivery!),
          'category': d.category == null ? null : _categoryToJson(d.category!),
          'fragilityLevel': d.fragilityLevel,
          'step': d.step.name,
        }),
      );
    } catch (e) {
      print('[BookingDraftStorage] save failed: $e');
    }
  }

  // ═══ LOAD (crash-safe, never throws) ═══
  static Future<BookingDraft?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return null;
      final j = jsonDecode(raw);
      if (j is! Map<String, dynamic> || j['v'] != _version) {
        await clear();
        return null;
      }

      final pickup = j['pickup'] is Map<String, dynamic>
          ? _placeFromJson(j['pickup'] as Map<String, dynamic>)
          : null;
      final delivery = j['delivery'] is Map<String, dynamic>
          ? _placeFromJson(j['delivery'] as Map<String, dynamic>)
          : null;
      final category = j['category'] is Map<String, dynamic>
          ? _categoryFromJson(j['category'] as Map<String, dynamic>)
          : null;

      var step = _stepFromName(_s(j['step']));
      // Post-order steps can never resume without an order.
      if (step == BookingStep.pricing || step == BookingStep.driver) {
        step = category != null ? BookingStep.fragility : BookingStep.locations;
      }
      if ((step == BookingStep.vehicle || step == BookingStep.fragility) &&
          (pickup == null || delivery == null)) {
        step = BookingStep.locations;
      }
      if (step == BookingStep.fragility && category == null) {
        step = BookingStep.vehicle;
      }

      return BookingDraft(
        pickup: pickup,
        delivery: delivery,
        category: category,
        fragilityLevel:
            j['fragilityLevel'] == null ? null : _i(j['fragilityLevel']),
        step: step,
      );
    } catch (e) {
      print('[BookingDraftStorage] load failed (clearing): $e');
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

  // ═══ SERIALIZERS ═══
  static Map<String, dynamic> _placeToJson(LocationPlace p) => {
        'id': p.id,
        'name': p.name,
        'address': p.address,
        'lat': p.latLng.latitude,
        'lng': p.latLng.longitude,
      };

  static LocationPlace? _placeFromJson(Map<String, dynamic> j) {
    final id = _s(j['id']);
    // The "Getting your location…" placeholder must never be restored.
    if (id == 'current') return null;
    final lat = _d(j['lat']);
    final lng = _d(j['lng']);
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) return null;
    return LocationPlace(
      id: id,
      name: _s(j['name']),
      address: _s(j['address']),
      latLng: LatLng(lat, lng),
    );
  }

  /// Lightweight on purpose — HomeScreen re-hydrates the vehicules list
  /// via _reconcileCategoryFromApi() after restore.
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

  static BookingStep _stepFromName(String name) {
    for (final s in BookingStep.values) {
      if (s.name == name) return s;
    }
    return BookingStep.welcome;
  }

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