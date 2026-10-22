// lib/core/services/rental_api_service.dart
// TVS rental API client — endpoints live in ApiConstants.
// Client-side rental flow (PDF): catalogue (2a) · disponibilite (2b) ·
// devis (2c) · réserver (3a) · annuler (5b) · mes locations.

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../constants/api_constants.dart';
import '../../screens/rental/models/rental_models.dart';

/// Server error with a display-ready message
/// (PDF: "Le message est écrit pour être affiché tel quel").
class RentalApiException implements Exception {
  final int statusCode;
  final String userMessage;
  RentalApiException(this.statusCode, this.userMessage);

  @override
  String toString() => userMessage;
}

class RentalApiService {
  RentalApiService._();

  static const _storage = FlutterSecureStorage();

  static Future<String?> _getToken() => _storage.read(key: 'access_token');

  static Map<String, String> _headers(String? token, {bool json = false}) => {
        'accept': 'application/json',
        if (json) 'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  // Dates as ISO 8601 with local offset (PDF: 2026-10-20T09:00:00+01:00)
  static String _iso(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final o = d.timeZoneOffset;
    final sign = o.isNegative ? '-' : '+';
    return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}'
        'T${two(d.hour)}:${two(d.minute)}:00'
        '$sign${two(o.inHours.abs())}:${two(o.inMinutes.abs() % 60)}';
  }

  static RentalApiException _error(http.Response r) {
    var message = 'HTTP ${r.statusCode}';
    try {
      final decoded = jsonDecode(r.body);
      if (decoded is Map && decoded['message'] != null) {
        message = decoded['message'].toString();
      }
    } catch (_) {}
    return RentalApiException(r.statusCode, message);
  }

  // ── Photo URL helpers (unchanged) ──
  static String photoUrl(String? filenameOrPath) {
    if (filenameOrPath == null || filenameOrPath.isEmpty) return '';
    final filename = filenameOrPath.contains('/')
        ? filenameOrPath.split('/').last
        : filenameOrPath;
    return '${ApiConstants.rentalVehiclePhotosEndpoint}/$filename';
  }

  static String categoryIconUrl(String? iconPath) {
    if (iconPath == null || iconPath.isEmpty) return '';
    final filename =
        iconPath.contains('/') ? iconPath.split('/').last : iconPath;
    return '${ApiConstants.rentalCategoryIconsEndpoint}/$filename';
  }

  // ═══ 2a. Catalogue ═══
  static Future<List<RentalCar>> getAvailableVehicles({
    int page = 1,
    int limit = 50,
  }) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalAvailableVehiclesEndpoint)
        .replace(queryParameters: {'page': '$page', 'limit': '$limit'});

    print('[RentalApi] GET $uri');
    final response = await http
        .get(uri, headers: _headers(token))
        .timeout(ApiConstants.requestTimeout);

    print('[RentalApi] Available vehicles status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List<dynamic> list =
          decoded is Map<String, dynamic> ? decoded['data'] ?? [] : [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(RentalCar.fromJson)
          .toList();
    }
    throw _error(response);
  }

  // ═══ Categories ═══
  static Future<List<RentalCategory>> getCategories({
    int page = 1,
    int limit = 50,
  }) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalCategoriesEndpoint)
        .replace(queryParameters: {
      'include_vehicules': 'false',
      'page': '$page',
      'limit': '$limit',
    });

    print('[RentalApi] GET $uri');
    final response = await http
        .get(uri, headers: _headers(token))
        .timeout(ApiConstants.requestTimeout);

    print('[RentalApi] Categories status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List<dynamic> list =
          decoded is Map<String, dynamic> ? decoded['data'] ?? [] : [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(RentalCategory.fromJson)
          .where((c) => c.statut.toUpperCase() == 'ACTIVE')
          .toList();
    }
    throw _error(response);
  }

  // ═══ Vehicle detail — optional (403 for CLIENT on some backends) ═══
  static Future<RentalCar?> getVehicleDetails(int id) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalVehicleEndpoint(id));

    print('[RentalApi] GET $uri');
    try {
      final response = await http
          .get(uri, headers: _headers(token))
          .timeout(ApiConstants.requestTimeout);

      print('[RentalApi] Vehicle $id status: ${response.statusCode}');
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final data = decoded['data'];
        if (data is Map<String, dynamic>) return RentalCar.fromJson(data);
        return null;
      }
      print('[RentalApi] Vehicle detail not accessible '
          '(${response.statusCode}) — falling back to list data.');
      return null;
    } catch (e) {
      print('[RentalApi] getVehicleDetails error: $e');
      return null;
    }
  }

  // ═══ 2b. Disponibilite — with optional dates → disponible + conflits ═══
  static Future<RentalDisponibilite?> getDisponibilite(
    int id, {
    DateTime? dateDebut,
    DateTime? dateFin,
  }) async {
    final token = await _getToken();
    var uri = Uri.parse(ApiConstants.rentalVehicleDisponibiliteEndpoint(id));
    if (dateDebut != null && dateFin != null) {
      uri = uri.replace(queryParameters: {
        'date_debut': _iso(dateDebut),
        'date_fin': _iso(dateFin),
      });
    }

    print('[RentalApi] GET $uri');
    try {
      final response = await http
          .get(uri, headers: _headers(token))
          .timeout(ApiConstants.quickRequestTimeout);

      print('[RentalApi] Disponibilite $id status: ${response.statusCode}');
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final data = decoded['data'];
        if (data is Map<String, dynamic>) {
          return RentalDisponibilite.fromJson(data);
        }
      }
      return null;
    } catch (e) {
      print('[RentalApi] getDisponibilite error: $e');
      return null;
    }
  }

  // ═══ 2c. Devis — exact price the reservation will record ═══
  static Future<RentalDevis> getDevis({
    required int vehicleId,
    required DateTime dateDebut,
    required DateTime dateFinPrevue,
    bool avecChauffeur = false,
  }) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalDevisEndpoint);

    print('[RentalApi] POST $uri');
    late http.Response response;
    try {
      response = await http
          .post(uri,
              headers: _headers(token, json: true),
              body: jsonEncode({
                'vehicule_id': vehicleId,
                'date_debut': _iso(dateDebut),
                'date_fin_prevue': _iso(dateFinPrevue),
                'avec_chauffeur': avecChauffeur,
                'mode_tarification': 'AUTO', // server keeps cheapest mode
              }))
          .timeout(ApiConstants.requestTimeout);
    } catch (e) {
      throw RentalApiException(0, 'Network error, please retry');
    }

    print('[RentalApi] Devis status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final data = decoded['data'];
      if (data is Map<String, dynamic>) return RentalDevis.fromJson(data);
      throw RentalApiException(200, 'Invalid quote response');
    }
    throw _error(response);
  }

  // ═══ 3a. Réserver — POST /locations → 201 + contract ═══
  // Price is recalculated by the server, never taken from the front devis.
  static Future<RentalContract> createReservation(
      RentalReservationRequest r) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalContractsEndpoint);

    final body = {
      'vehicule_id': r.vehiculeId,
      'date_debut': _iso(r.dateDebut),
      'date_fin_prevue': _iso(r.dateFinPrevue),
      'avec_chauffeur': r.avecChauffeur,
      'locataire_type': r.locataireType,
      'locataire_nom': r.locataireNom,
      'locataire_telephone': r.locataireTelephone,
      if (r.locataireEmail?.isNotEmpty == true)
        'locataire_email': r.locataireEmail,
      if (r.locatairePieceIdentite?.isNotEmpty == true)
        'locataire_piece_identite': r.locatairePieceIdentite,
      if (r.locatairePermis?.isNotEmpty == true)
        'locataire_permis': r.locatairePermis,
      if (r.lieuPriseEnCharge?.isNotEmpty == true)
        'lieu_prise_en_charge': r.lieuPriseEnCharge,
      if (r.lieuRetour?.isNotEmpty == true) 'lieu_retour': r.lieuRetour,
      if (r.notes?.isNotEmpty == true) 'notes': r.notes,
    };

    print('[RentalApi] POST $uri');
    late http.Response response;
    try {
      response = await http
          .post(uri, headers: _headers(token, json: true),
              body: jsonEncode(body))
          .timeout(ApiConstants.requestTimeout);
    } catch (e) {
      throw RentalApiException(0, 'Network error, please retry');
    }

    print('[RentalApi] Reservation status: ${response.statusCode}');
    if (response.statusCode == 201 || response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final data = decoded['data'];
      if (data is Map<String, dynamic>) return RentalContract.fromJson(data);
      throw RentalApiException(response.statusCode, 'Invalid contract response');
    }
    // 409 (period taken, expired docs…) — message is display-ready
    throw _error(response);
  }

  // ═══ 5b. Annuler — CLIENT on own contract, before departure ═══
  static Future<void> cancelContract({
    required String locationId,
    required String motif,
  }) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalContractCancelEndpoint(locationId));

    print('[RentalApi] PATCH $uri');
    late http.Response response;
    try {
      response = await http
          .patch(uri,
              headers: _headers(token, json: true),
              body: jsonEncode({'motif': motif}))
          .timeout(ApiConstants.requestTimeout);
    } catch (e) {
      throw RentalApiException(0, 'Network error, please retry');
    }

    if (response.statusCode == 200 || response.statusCode == 201) return;
    throw _error(response);
  }

  // ═══ Suivi — CLIENT sees own contracts ═══
  static Future<List<RentalContract>> getMyContracts({
    int page = 1,
    int limit = 20,
  }) async {
    final token = await _getToken();
    final uri = Uri.parse(ApiConstants.rentalContractsEndpoint)
        .replace(queryParameters: {'page': '$page', 'limit': '$limit'});

    print('[RentalApi] GET $uri');
    final response = await http
        .get(uri, headers: _headers(token))
        .timeout(ApiConstants.requestTimeout);

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List<dynamic> list =
          decoded is Map<String, dynamic> ? decoded['data'] ?? [] : [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(RentalContract.fromJson)
          .toList();
    }
    throw _error(response);
  }
}