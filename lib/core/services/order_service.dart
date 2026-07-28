// lib/core/services/order_service.dart
//
// Fetches orders from the TOS (Transport Order Service) API,
// filters by the current authenticated user's clientId,
// and computes booking statistics.

import 'dart:convert';
import '../constants/api_constants.dart';
import 'api_client.dart';

// ─── Order Model ────────────────────────────────────────────────────────

class Order {
  final String id;
  final String clientId;
  final double pickupLat;
  final double pickupLng;
  final double dropoffLat;
  final double dropoffLng;
  final int vehicleTypeId;
  final int fragility;
  final String status;
  final double price;
  final double distanceKm;
  final double durationMinutes;
  final String? driverId;
  final DateTime createdAt;
  final DateTime updatedAt;

  Order({
    required this.id,
    required this.clientId,
    required this.pickupLat,
    required this.pickupLng,
    required this.dropoffLat,
    required this.dropoffLng,
    required this.vehicleTypeId,
    required this.fragility,
    required this.status,
    required this.price,
    required this.distanceKm,
    required this.durationMinutes,
    this.driverId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Order.fromJson(Map<String, dynamic> json) {
    return Order(
      id: json['id'] as String? ?? '',
      clientId: json['clientId'] as String? ?? '',
      pickupLat: (json['pickupLat'] as num?)?.toDouble() ?? 0,
      pickupLng: (json['pickupLng'] as num?)?.toDouble() ?? 0,
      dropoffLat: (json['dropoffLat'] as num?)?.toDouble() ?? 0,
      dropoffLng: (json['dropoffLng'] as num?)?.toDouble() ?? 0,
      vehicleTypeId: json['vehicleTypeId'] as int? ?? 0,
      fragility: json['fragility'] as int? ?? 0,
      status: json['status'] as String? ?? 'UNKNOWN',
      price: double.tryParse(json['price']?.toString() ?? '0') ?? 0,
      distanceKm: (json['distanceKm'] as num?)?.toDouble() ?? 0,
      durationMinutes: (json['durationMinutes'] as num?)?.toDouble() ?? 0,
      driverId: json['driverId'] as String?,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? DateTime.now(),
    );
  }

  /// Whether the order is in a terminal (finished) state.
  bool get isCompleted =>
      status == 'COMPLETED' || status == 'DELIVERED';

  bool get isCancelled => status == 'CANCELLED';

  /// Active means it's still being processed (not completed, not cancelled).
  bool get isActive => !isCompleted && !isCancelled;
}

// ─── Booking Stats Model ────────────────────────────────────────────────

class BookingStats {
  final int total;
  final int completed;
  final int active;
  final int cancelled;
  final double totalSpent;
  final double totalDistanceKm;
  final List<Order> recentOrders;

  const BookingStats({
    required this.total,
    required this.completed,
    required this.active,
    required this.cancelled,
    required this.totalSpent,
    required this.totalDistanceKm,
    required this.recentOrders,
  });

  /// Empty stats when no data is available.
  static const empty = BookingStats(
    total: 0,
    completed: 0,
    active: 0,
    cancelled: 0,
    totalSpent: 0,
    totalDistanceKm: 0,
    recentOrders: [],
  );
}

// ─── Order Service ──────────────────────────────────────────────────────

class OrderService {
  OrderService._();

  /// Fetch all orders from the TOS API and return those belonging
  /// to the given [userId] (matched against the order's `clientId`).
  ///
  /// Returns [BookingStats.empty] on failure so the UI can still render.
  static Future<BookingStats> getBookingStatsForUser(String userId) async {
    try {
      final response = await ApiClient.get(ApiConstants.ordersEndpoint);

      if (response.statusCode != 200) {
        print('[OrderService] Failed to fetch orders: ${response.statusCode}');
        return BookingStats.empty;
      }

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['success'] != true) {
        print('[OrderService] API returned success=false');
        return BookingStats.empty;
      }

      final rawList = body['data'] as List<dynamic>? ?? [];

      // Parse ALL orders, then filter to those belonging to this user
      final allOrders =
          rawList.map((e) => Order.fromJson(e as Map<String, dynamic>)).toList();

      final userOrders =
          allOrders.where((o) => o.clientId == userId).toList();

      if (userOrders.isEmpty) {
        print('[OrderService] No orders found for user $userId');
        return BookingStats.empty;
      }

      // Compute stats
      final completed = userOrders.where((o) => o.isCompleted).length;
      final cancelled = userOrders.where((o) => o.isCancelled).length;
      final active = userOrders.where((o) => o.isActive).length;
      final totalSpent =
          userOrders.fold<double>(0, (sum, o) => sum + o.price);
      final totalDistance =
          userOrders.fold<double>(0, (sum, o) => sum + o.distanceKm);

      // Sort by newest first and take the 5 most recent
      userOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final recent = userOrders.take(5).toList();

      print('[OrderService] Stats for $userId: '
          '${userOrders.length} total, $completed completed, '
          '$active active, $cancelled cancelled');

      return BookingStats(
        total: userOrders.length,
        completed: completed,
        active: active,
        cancelled: cancelled,
        totalSpent: totalSpent,
        totalDistanceKm: totalDistance,
        recentOrders: recent,
      );
    } catch (e, stack) {
      print('[OrderService] Exception: $e');
      print(stack);
      return BookingStats.empty;
    }
  }
}