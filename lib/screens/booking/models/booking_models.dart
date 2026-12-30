// lib/screens/booking/models/booking_models.dart

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

class Vehicle {
  final String id;
  final String name;
  final String type;
  final String capacity;
  final String bestFor;
  final double minPrice;
  final double maxPrice;
  final IconData icon;
  final List<String> suitableItems;

  const Vehicle({
    required this.id,
    required this.name,
    required this.type,
    required this.capacity,
    required this.bestFor,
    required this.minPrice,
    required this.maxPrice,
    required this.icon,
    required this.suitableItems,
  });
}

class Driver {
  final String id;
  final String name;
  final double rating;
  final int trips;
  final double distanceKm;
  final String eta;
  final bool isVerified;
  final bool isAvailable;
  final String vehicleType;
  final String? avatarUrl;

  const Driver({
    required this.id,
    required this.name,
    required this.rating,
    required this.trips,
    required this.distanceKm,
    required this.eta,
    required this.isVerified,
    required this.isAvailable,
    required this.vehicleType,
    this.avatarUrl,
  });
}

class TransportItem {
  String name;
  int quantity;
  String size;
  double weightKg;
  bool isFragile;
  String? notes;

  TransportItem({
    this.name = '',
    this.quantity = 1,
    this.size = 'Medium',
    this.weightKg = 0,
    this.isFragile = false,
    this.notes,
  });
}

class BookingState {
  Vehicle? selectedVehicle;
  Driver? selectedDriver;
  final List<TransportItem> items = [];
  String pickupLocation = '';
  String deliveryLocation = '';
  double? pickupToDeliveryDistanceKm;
  DateTime? preferredDateTime;
}

// ═══════════════════════════════════════════════════════════
// VEHICLE CATEGORY
// ★ ID CONTRACT (the broadcast bug):
//   • `id`        = TVS CATEGORY id → the ONLY value TOS accepts
//                   as `vehicleTypeId` (Pickup=6, Citadine=5, Camion=4).
//   • `familleId` = family grouping ONLY. It COLLIDES across
//                   categories (Citadine.famille_id=6 == Pickup.id)
//                   and must NEVER be sent as vehicleTypeId.
//   • ApiVehicle.id (17/20/…) is a VEHICLE id — never a category id.
// ═══════════════════════════════════════════════════════════
class VehicleCategory {
  final int id;
  final int? familleId; // family only — NOT the order vehicleTypeId
  final String nom;
  final String code;
  final String? descriptionFr;
  final String? descriptionEn;
  final String? iconUrl;
  final double tarifBase;
  final double capaciteChargeKg;
  final double prixBaseKm;
  final int nombreRoues;
  final int capacitePassagers;
  final List<ApiVehicle> vehicules;
  final int vehiculesCount;

  const VehicleCategory({
    required this.id,
    this.familleId,
    required this.nom,
    required this.code,
    this.descriptionFr,
    this.descriptionEn,
    this.iconUrl,
    required this.tarifBase,
    required this.capaciteChargeKg,
    required this.prixBaseKm,
    required this.nombreRoues,
    required this.capacitePassagers,
    this.vehicules = const [],
    int? vehiculesCount,
  }) : vehiculesCount = vehiculesCount ?? vehicules.length;

  factory VehicleCategory.fromJson(Map<String, dynamic> json) {
    final list =
        (json['vehicules'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ApiVehicle.fromJson)
            .toList();
    return VehicleCategory(
      // ★ CATEGORY id — never famille_id, never a vehicle id.
      id: _toInt(json['id']),
      familleId: json['famille_id'] == null ? null : _toInt(json['famille_id']),
      nom: _toStr(json['nom']),
      code: _toStr(json['code']),
      descriptionFr: json['description_fr'] as String?,
      descriptionEn: json['description_en'] as String?,
      iconUrl: json['icon_url'] as String?,
      tarifBase: _toDouble(json['tarif_base']),
      capaciteChargeKg: _toDouble(json['capacite_charge_kg']),
      prixBaseKm: _toDouble(json['prix_base_km']),
      nombreRoues: _toInt(json['nombre_roues']),
      capacitePassagers: _toInt(json['capacite_passagers']),
      vehicules: list,
      vehiculesCount: _toInt(json['vehicules_count'], fallback: list.length),
    );
  }

  String get displayName => nom;
  String get displayDescription => descriptionEn ?? descriptionFr ?? '';
  String get capacityDisplay => '${capaciteChargeKg.toStringAsFixed(0)} kg';
}

// ── Individual vehicle (nested under a category). Its `id` is a
//    VEHICLE id — it must never be used as the order vehicleTypeId.
class ApiVehicle {
  final int id;
  final String? vin;
  final String immatriculation;
  final String marque;
  final String modele;
  final String statut;

  const ApiVehicle({
    required this.id,
    this.vin,
    required this.immatriculation,
    required this.marque,
    required this.modele,
    required this.statut,
  });

  factory ApiVehicle.fromJson(Map<String, dynamic> json) => ApiVehicle(
    id: _toInt(json['id']),
    vin: json['vin'] as String?,
    immatriculation: _toStr(json['immatriculation']),
    marque: _toStr(json['marque']),
    modele: _toStr(json['modele']),
    statut: _toStr(json['statut'], fallback: 'ACTIVE'),
  );

  String get displayName => '$marque $modele';
}

// ── Safe scalar parsers (TVS sends decimals as strings, ids as ints) ──
double _toDouble(dynamic v, {double fallback = 0}) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

int _toInt(dynamic v, {int fallback = 0}) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

String _toStr(dynamic v, {String fallback = ''}) =>
    v == null ? fallback : v.toString();

class OrderResponse {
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
  final String createdAt;
  final String updatedAt;

  OrderResponse({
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

  /// ── copyWith: allows local update when socket beats the REST API ──
  OrderResponse copyWith({
    String? id,
    String? clientId,
    double? pickupLat,
    double? pickupLng,
    double? dropoffLat,
    double? dropoffLng,
    int? vehicleTypeId,
    int? fragility,
    String? status,
    double? price,
    double? distanceKm,
    double? durationMinutes,
    String? driverId,
    String? createdAt,
    String? updatedAt,
  }) {
    return OrderResponse(
      id: id ?? this.id,
      clientId: clientId ?? this.clientId,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      dropoffLat: dropoffLat ?? this.dropoffLat,
      dropoffLng: dropoffLng ?? this.dropoffLng,
      vehicleTypeId: vehicleTypeId ?? this.vehicleTypeId,
      fragility: fragility ?? this.fragility,
      status: status ?? this.status,
      price: price ?? this.price,
      distanceKm: distanceKm ?? this.distanceKm,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      driverId: driverId ?? this.driverId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // ── Safe numeric parser — handles both num and String ──
  static double _parseDouble(dynamic v) {
    if (v == null) return 0;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0;
    return 0;
  }

  static int _parseInt(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  factory OrderResponse.fromJson(Map<String, dynamic> json) {
    return OrderResponse(
      id: json['id'] as String? ?? '',
      clientId: json['clientId'] as String? ?? '',
      pickupLat: _parseDouble(json['pickupLat']),
      pickupLng: _parseDouble(json['pickupLng']),
      dropoffLat: _parseDouble(json['dropoffLat']),
      dropoffLng: _parseDouble(json['dropoffLng']),
      vehicleTypeId: _parseInt(json['vehicleTypeId']),
      fragility: _parseInt(json['fragility']),
      status: json['status'] as String? ?? '',
      price: _parseDouble(json['price']),
      distanceKm: _parseDouble(json['distanceKm']),
      durationMinutes: _parseDouble(json['durationMinutes']),
      driverId: json['driverId'] as String?,
      createdAt: json['createdAt'] as String? ?? '',
      updatedAt: json['updatedAt'] as String? ?? '',
    );
  }
}

// ── Driver Location Model ──
class DriverLocation {
  final double latitude;
  final double longitude;
  final String? deviceId;
  final String? onlineStatus;
  final String? lastSeenAt;

  DriverLocation({
    required this.latitude,
    required this.longitude,
    this.deviceId,
    this.onlineStatus,
    this.lastSeenAt,
  });

  LatLng get latLng => LatLng(latitude, longitude);
}

// ── Driver Profile Model ──
class DriverProfile {
  final String id;
  final String firstName;
  final String lastName;
  final String? phone;
  final String? email;
  final String? avatarUrl;
  final String status;

  DriverProfile({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.phone,
    this.email,
    this.avatarUrl,
    required this.status,
  });

  String get displayName => '$firstName $lastName'.trim();

  factory DriverProfile.fromJson(Map<String, dynamic> json) {
    return DriverProfile(
      id: json['id'] as String? ?? '',
      firstName: json['first_name'] as String? ?? '',
      lastName: json['last_name'] as String? ?? '',
      phone: json['phone'] as String?,
      email: json['email'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      status: json['status'] as String? ?? 'unknown',
    );
  }
}

// ── Cancellation Reason Model (TOS /cancellation-reasons) ──
class CancellationReason {
  final String id;
  final String code;
  final String label;
  final String actor;
  final String type;
  final bool isActive;

  CancellationReason({
    required this.id,
    required this.code,
    required this.label,
    required this.actor,
    required this.type,
    this.isActive = true,
  });

  factory CancellationReason.fromJson(Map<String, dynamic> json) {
    return CancellationReason(
      id: json['id']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      actor: json['actor']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      isActive: json['isActive'] == true,
    );
  }
}
