// lib/core/services/booking_api_service.dart
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../constants/api_constants.dart';
import '../../screens/booking/models/booking_models.dart';

class BookingApiService {
  static const String _vehicleBaseUrl = 'https://tvs.digitalissa.com';
  static const String _orderBaseUrl = 'https://tos.digitalissa.com';
  static const _storage = FlutterSecureStorage();

  static Future<String?> getToken() async {
    return await _storage.read(key: 'access_token');
  }

  // ── Vehicle Categories (includes nested vehicules) ──
  static Future<List<VehicleCategory>> getVehicleCategories() async {
    final token = await getToken();
    final uri = Uri.parse(
      '$_vehicleBaseUrl/api/vehicules/vehicule-categories-intelligent',
    ).replace(
      queryParameters: {
        'include_vehicules': 'true',
        'page': '1',
        'limit': '20',
      },
    );

    print('[BookingApi] GET $uri');
    final response = await http.get(
      uri,
      headers: {
        'accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    print('[BookingApi] Categories status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List<dynamic> list = decoded['data'] ?? [];
      return list.map((e) => VehicleCategory.fromJson(e)).toList();
    }
    throw Exception('Failed to load categories: ${response.statusCode}');
  }

  // ── Single Vehicle Details ──
  static Future<ApiVehicle> getVehicleDetails(int id) async {
    final token = await getToken();
    final uri = Uri.parse('$_vehicleBaseUrl/api/vehicules/$id');

    final response = await http.get(
      uri,
      headers: {
        'accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return ApiVehicle.fromJson(decoded['data']);
    }
    throw Exception('Failed to load vehicle $id: ${response.statusCode}');
  }

  // ── Photo URL builder ──
  static String getVehiclePhotoUrl(String filename) {
    return '$_vehicleBaseUrl/api/vehicules/photos/$filename';
  }

  // ── Get Order by ID (poll for driver assignment) ──
  static Future<OrderResponse> getOrderById(String orderId) async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders/$orderId');
    print('[BookingApi] GET $uri');

    final response = await http.get(
      uri,
      headers: {
        'accept': '*/*',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    print('[BookingApi] Order $orderId status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return OrderResponse.fromJson(decoded['data']);
    }
    throw Exception('Failed to load order: ${response.statusCode}');
  }

  // ── Get Driver Location from TDS ──
  static Future<DriverLocation?> getDriverLocation(String driverId) async {
    final token = await getToken();
    final uri = Uri.parse(
      '${ApiConstants.tdsBaseUrl}/api/drivers/data_devices',
    ).replace(
      queryParameters: {
        'profile_id': driverId,
        'page': '1',
        'limit': '10',
      },
    );
    print('[BookingApi] GET $uri');

    final response = await http.get(
      uri,
      headers: {
        'accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    print('[BookingApi] Driver location status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final List<dynamic> list = decoded['data'] ?? [];
      if (list.isNotEmpty) {
        final device = list.first as Map<String, dynamic>;
        final lat = device['latitude'];
        final lng = device['longitude'];
        if (lat != null && lng != null) {
          return DriverLocation(
            latitude: (lat as num).toDouble(),
            longitude: (lng as num).toDouble(),
            deviceId: device['device_id'] as String?,
            onlineStatus: device['online_status'] as String?,
            lastSeenAt: device['last_seen_at'] as String?,
          );
        }
      }
      return null;
    }
    throw Exception('Failed to load driver location: ${response.statusCode}');
  }

  // ── Get Driver Profile from TIAM ──
  static Future<DriverProfile?> getDriverProfile(String driverId) async {
    final token = await getToken();
    final uri = Uri.parse('${ApiConstants.tiamBaseUrl}/api/users/$driverId');
    print('[BookingApi] GET $uri');

    final response = await http.get(
      uri,
      headers: {
        'accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    print('[BookingApi] Driver profile status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return DriverProfile.fromJson(decoded);
    }
    return null;
  }

  // ── Create Order ──
  static Future<OrderResponse> createOrder({
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    required int vehicleTypeId,
    required int fragility,
  }) async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders');
    final body = jsonEncode({
      'pickup': {'lat': pickupLat, 'lng': pickupLng},
      'dropoff': {'lat': dropoffLat, 'lng': dropoffLng},
      'vehicleTypeId': vehicleTypeId,
      'fragility': fragility,
    });

    print('[BookingApi] POST $uri');
    print('[BookingApi] Body: $body');

    http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: {
              'accept': '*/*',
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: body,
          )
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw BookingApiException(
              'Request timed out. Please check your connection and try again.',
            ),
          );
    } on BookingApiException {
      rethrow;
    } catch (e) {
      throw BookingApiException(
        'Unable to reach the server. Please check your internet connection.',
      );
    }

    print('[BookingApi] Order status: ${response.statusCode}');

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        final decoded = jsonDecode(response.body);
        return OrderResponse.fromJson(decoded['data']);
      } catch (e) {
        throw BookingApiException(
          'We received an unexpected response. Please try again.',
          statusCode: response.statusCode,
        );
      }
    }

    String userMessage;
    try {
      final decoded = jsonDecode(response.body);
      final rawError = (decoded['error'] ?? decoded['message'] ?? '').toString();

      switch (response.statusCode) {
        case 400:
          if (rawError.toLowerCase().contains('vehicle')) {
            userMessage = 'The selected vehicle type is not available. Please choose a different one.';
          } else if (rawError.toLowerCase().contains('pickup') ||
              rawError.toLowerCase().contains('dropoff') ||
              rawError.toLowerCase().contains('location')) {
            userMessage = 'The pickup or delivery location is invalid. Please re-enter your locations.';
          } else if (rawError.toLowerCase().contains('fragility')) {
            userMessage = 'Invalid fragility level. Please adjust and try again.';
          } else {
            userMessage = 'Some booking details are invalid. Please review and try again.';
          }
          break;
        case 401:
          userMessage = 'Your session has expired. Please log in again.';
          break;
        case 403:
          userMessage = 'You do not have permission to create this booking.';
          break;
        case 404:
          userMessage = 'The booking service is temporarily unavailable. Please try again later.';
          break;
        case 409:
          userMessage = 'You already have a pending booking. Please complete or cancel it first.';
          break;
        case 422:
          userMessage = 'The booking details could not be processed. Please review your inputs.';
          break;
        case 429:
          userMessage = 'Too many requests. Please wait a moment and try again.';
          break;
        case 500:
        case 502:
        case 503:
          userMessage = 'Something went wrong on our end. Please try again in a few moments.';
          break;
        default:
          userMessage = 'Could not create your booking (error ${response.statusCode}). Please try again.';
      }

      throw BookingApiException(
        userMessage,
        statusCode: response.statusCode,
        rawError: rawError,
      );
    } catch (e) {
      if (e is BookingApiException) rethrow;
      throw BookingApiException(
        'Could not create your booking. Please try again.',
        statusCode: response.statusCode,
      );
    }
  }

  // ── Client confirms price ──
  static Future<OrderResponse> acceptPrice(String orderId) async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders/$orderId/accept-price');
    print('[BookingApi] PATCH $uri');

    final response = await http.patch(
      uri,
      headers: {
        'accept': '*/*',
        if (token != null) 'Authorization': 'Bearer $token',
      },
    );

    print('[BookingApi] AcceptPrice status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return OrderResponse.fromJson(decoded['data']);
    }

    String userMessage;
    try {
      final decoded = jsonDecode(response.body);
      final rawError = (decoded['message'] ?? decoded['error'] ?? '').toString().toLowerCase();

      if (rawError.contains('no eligible drivers found') || rawError.contains('driver')) {
        userMessage = 'No drivers are currently available near your location. Please try again in a few moments.';
      } else if (response.statusCode == 401) {
        userMessage = 'Your session has expired. Please log in again.';
      } else if (response.statusCode == 404) {
        userMessage = 'Order not found. It may have expired.';
      } else {
        userMessage = 'Could not confirm booking at this time. Please try again later.';
      }
    } catch (_) {
      userMessage = 'Could not confirm booking at this time. Please try again later.';
    }

    throw BookingApiException(
      userMessage,
      statusCode: response.statusCode,
      rawError: response.body,
    );
  }
}

// ── Custom exception ──
class BookingApiException implements Exception {
  final String userMessage;
  final int? statusCode;
  final String? rawError;

  BookingApiException(this.userMessage, {this.statusCode, this.rawError});

  @override
  String toString() => userMessage;
}