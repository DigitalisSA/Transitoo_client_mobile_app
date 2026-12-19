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

  // ── Get Order by ID (poll for driver assignment + delivery ping) ──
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

    // ← CHANGED: log the status code only — full body floods the log at 5s polling
    print('[BookingApi] Order $orderId → ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      return OrderResponse.fromJson(decoded['data']);
    }

    // Surface "order deleted / not found" as a typed exception
    // Required by BookingSheet._verifyOrderExists() and _pollOrderStatus()
    // (and now _pollDeliveryStatus) to detect backend-deleted orders.
    if (response.statusCode == 404) {
      throw BookingApiException(
        'Order not found', // ← positional: userMessage
        statusCode: 404,
        rawError: response.body,
      );
    }

    throw Exception('Failed to load order: ${response.statusCode}');
  }

  // ── Get Driver Location from TDS ──
  // HARDENED: accepts latitude/longitude OR lat/lng, numbers OR strings,
  // skips rows without valid coordinates, and logs WHY nothing was found.
  // (The previous version threw on string coords / numeric device_id,
  // and the caller swallowed the error → the marker never appeared.)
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
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final lat = _asDouble(item['latitude'] ?? item['lat']);
        final lng = _asDouble(item['longitude'] ?? item['lng']);
        if (lat == null || lng == null || (lat == 0 && lng == 0)) {
          print(
            '[BookingApi] Skipping device row without valid coords: '
            'lat=${item['latitude'] ?? item['lat']}, '
            'lng=${item['longitude'] ?? item['lng']}',
          );
          continue;
        }
        return DriverLocation(
          latitude: lat,
          longitude: lng,
          deviceId: item['device_id']?.toString(),
          onlineStatus: item['online_status']?.toString(),
          lastSeenAt: item['last_seen_at']?.toString(),
        );
      }
      print(
        '[BookingApi] Driver location: ${list.length} row(s), '
        'none with valid coordinates',
      );
      return null;
    }
    throw Exception('Failed to load driver location: ${response.statusCode}');
  }

  static double? _asDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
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

      // NEW: tracks the "no drivers" specific condition so the UI can
      // show a dedicated panel instead of the generic 500/503 snackbar.
      bool isNoDrivers = false;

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
          // ── NEW: detect the "no available drivers" condition sent by
          //    the price-service. The backend returns this when the
          //    order could not be created because no drivers are
          //    online near the pickup location. We surface it with a
          //    dedicated, friendlier message + the isNoDriversAvailable
          //    flag so the UI can render a clear "try again later"
          //    panel instead of the generic "something went wrong".
          final lower = rawError.toLowerCase();
          if (lower.contains('no available drivers') ||
              lower.contains('no drivers found') ||
              lower.contains('no eligible drivers') ||
              lower.contains('no drivers available') ||
              lower.contains('available drivers found')) {
            userMessage =
                'No drivers are currently available near your location. Please try again later.';
            isNoDrivers = true;
          } else {
            userMessage = 'Something went wrong on our end. Please try again in a few moments.';
          }
          break;
        default:
          userMessage = 'Could not create your booking (error ${response.statusCode}). Please try again.';
      }

      throw BookingApiException(
        userMessage,
        statusCode: response.statusCode,
        rawError: rawError,
        isNoDriversAvailable: isNoDrivers,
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

  // ── Cancellation reasons for CLIENT (radio list source) ──
  static Future<List<CancellationReason>> getCancellationReasons() async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders/cancellation-reasons').replace(
      // ═══════════════════════════════════════════════════════════
      // ← FIX (bug: "200 but 0 reasons"):
      // The server rows all have type "CANCELLATION" (see the curl response:
      // "type": "CANCELLATION"). Querying type=CANCEL matched NOTHING, so TOS
      // returned 200 + success:true + data: [] → "Loaded 0 cancellation reasons".
      // ═══════════════════════════════════════════════════════════
      queryParameters: {'type': 'CANCELLATION', 'actor': 'CLIENT'},
    );
    print('[BookingApi] GET $uri');

    final response = await http
        .get(
          uri,
          headers: {
            'accept': '*/*',
            if (token != null) 'Authorization': 'Bearer $token',
          },
        )
        .timeout(const Duration(seconds: 15));

    print('[BookingApi] Cancellation reasons status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['success'] == true) {
        // Tolerant parse: data is a list in the current API; guard anyway.
        final rawData = decoded['data'];
        final List<dynamic> list = rawData is List ? rawData : [];
        final reasons = list
            .map((e) => CancellationReason.fromJson(e as Map<String, dynamic>))
            .toList();
        print('[BookingApi] Loaded ${reasons.length} cancellation reasons');
        return reasons;
      }
    }
    throw Exception('Failed to load cancellation reasons: ${response.statusCode}');
  }

  // ── Cancel an order with a reason (comment = reason label) ──
  static Future<OrderResponse> cancelOrder({
    required String orderId,
    required String reasonId,
    required String comment,
  }) async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders/$orderId/cancel');
    final body = jsonEncode({'reasonId': reasonId, 'comment': comment});

    print('[BookingApi] PATCH $uri');
    print('[BookingApi] Body: $body');

    final response = await http
        .patch(
          uri,
          headers: {
            'accept': '*/*',
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 15));

    print('[BookingApi] Cancel order status: ${response.statusCode}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      print('[BookingApi] Cancel message: ${decoded['message']}');
      return OrderResponse.fromJson(decoded['data']);
    }

    // Build a friendly error for the UI
    String userMessage;
    try {
      final decoded = jsonDecode(response.body);
      userMessage = (decoded['message'] ?? decoded['error'] ?? '').toString();
      if (userMessage.isEmpty) {
        userMessage = 'Could not cancel the order (error ${response.statusCode}).';
      }
    } catch (_) {
      userMessage = 'Could not cancel the order (error ${response.statusCode}).';
    }
    throw BookingApiException(
      userMessage,
      statusCode: response.statusCode,
      rawError: response.body,
    );
  }

  // ═══════════════════════════════════════════════════════════
  // NEW — COMPLETE ORDER (CLIENT)
  // PATCH /api/orders/{orderId}/complete
  // Terminates a DELIVERED order (the client confirms receipt).
  // The response body is not guaranteed to contain an order payload,
  // so nothing is returned — callers reset the flow on success and
  // rely on BookingApiException for failures.
  // ═══════════════════════════════════════════════════════════
  static Future<void> completeOrder(String orderId) async {
    final token = await getToken();
    final uri = Uri.parse('$_orderBaseUrl/api/orders/$orderId/complete');
    print('[BookingApi] PATCH $uri');

    final response = await http
        .patch(
          uri,
          headers: {
            'accept': '*/*',
            if (token != null) 'Authorization': 'Bearer $token',
          },
        )
        .timeout(const Duration(seconds: 15));

    print('[BookingApi] Complete order status: ${response.statusCode}');

    if (response.statusCode == 200) {
      try {
        final decoded = jsonDecode(response.body);
        print('[BookingApi] Complete message: ${decoded['message']}');
      } catch (_) {}
      return; // success
    }

    // Friendly error for the UI
    String userMessage;
    try {
      final decoded = jsonDecode(response.body);
      userMessage = (decoded['message'] ?? decoded['error'] ?? '').toString();
      if (userMessage.isEmpty) {
        userMessage = 'Could not complete the order (error ${response.statusCode}).';
      }
    } catch (_) {
      userMessage = 'Could not complete the order (error ${response.statusCode}).';
    }
    throw BookingApiException(
      userMessage,
      statusCode: response.statusCode,
      rawError: response.body,
    );
  }

    // ═══════════════════════════════════════════════════════════
  // NEW — RATE DRIVER (CLIENT)
  // POST {TDS}/api/drivers/{driverId}/ratings
  // ⚠️ ID CONTRACT: the PATH id is the DRIVER id; the body's trip_id
  // is the ORDER id (never the driver id). Response: 201.
  // ═══════════════════════════════════════════════════════════
  static Future<void> rateDriver({
    required String driverId, // ← PATH id = DRIVER id
    required String tripId, // ← body trip_id = ORDER id
    required int rating,
    String? customerId,
    String? customerName,
    String? comment,
  }) async {
    final token = await getToken();
    final uri = Uri.parse(
      '${ApiConstants.tdsBaseUrl}/api/drivers/$driverId/ratings',
    );

    final body = <String, dynamic>{
      'trip_id': tripId,
      'rating': rating,
      if (customerId != null && customerId.isNotEmpty)
        'customer_id': customerId,
      if (customerName != null && customerName.isNotEmpty)
        'customer_name': customerName,
      if (comment != null && comment.trim().isNotEmpty)
        'comment': comment.trim(),
    };

    print('[BookingApi] POST $uri');
    print('[BookingApi] Body: ${jsonEncode(body)}');

    final response = await http
        .post(
          uri,
          headers: {
            'accept': 'application/json',
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));

    print('[BookingApi] Rate driver status: ${response.statusCode}');

    if (response.statusCode == 200 || response.statusCode == 201) {
      try {
        final decoded = jsonDecode(response.body);
        print('[BookingApi] Rate message: ${decoded['message']}');
      } catch (_) {}
      return; // success
    }

    // Friendly error for the UI
    String userMessage;
    try {
      final decoded = jsonDecode(response.body);
      userMessage = (decoded['message'] ?? decoded['error'] ?? '').toString();
      if (userMessage.isEmpty) {
        userMessage =
            'Could not submit the rating (error ${response.statusCode}).';
      }
    } catch (_) {
      userMessage =
          'Could not submit the rating (error ${response.statusCode}).';
    }
    throw BookingApiException(
      userMessage,
      statusCode: response.statusCode,
      rawError: response.body,
    );
  }

  /// NEW: decodes the CLIENT's user id from the stored JWT (user_id claim).
  /// Used as `customer_id` for the driver-rating endpoint (self-contained —
  /// no dependency on the OrderResponse model).
  static String? getClientIdFromToken(String? token) {
    if (token == null || token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final map = jsonDecode(payload);
      if (map is! Map<String, dynamic>) return null;
      final id = map['user_id'] ?? map['userId'] ?? map['sub'];
      if (id == null || id.toString().isEmpty) return null;
      return id.toString();
    } catch (e) {
      print('[BookingApi] JWT decode failed: $e');
      return null;
    }
  }
}

// ── Custom exception ──
class BookingApiException implements Exception {
  final String userMessage;
  final int? statusCode;
  final String? rawError;

  final bool isNoDriversAvailable;

  BookingApiException(
    this.userMessage, {
    this.statusCode,
    this.rawError,
    this.isNoDriversAvailable = false,
  });

  @override
  String toString() => userMessage;
}