// lib/screens/booking/models/mock_data.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/localization/app_localizations.dart';
import 'booking_models.dart';

class LocalizedMockData {
  static List<Vehicle> getVehicles(BuildContext context) {
    final l = AppLocalizations.of(context);
    return [
      Vehicle(
        id: 'v1',
        name: l.t('vehicles.pickupTruck'),
        type: l.t('vehicles.small'),
        capacity: l.t('vehicles.capacity1_5'),
        bestFor: l.t('vehicles.bestForPickup'),
        minPrice: 8000,
        maxPrice: 15000,
        icon: LucideIcons.truck,
        suitableItems: [
          l.t('items.furniture'),
          l.t('items.boxes'),
          l.t('items.electronics'),
          l.t('items.bags'),
        ],
      ),
      Vehicle(
        id: 'v2',
        name: l.t('vehicles.cargoVan'),
        type: l.t('vehicles.medium'),
        capacity: l.t('vehicles.capacity3_5'),
        bestFor: l.t('vehicles.bestForVan'),
        minPrice: 15000,
        maxPrice: 28000,
        icon: LucideIcons.container,
        suitableItems: [
          l.t('items.furniture'),
          l.t('items.appliances'),
          l.t('items.office'),
          l.t('items.boxes'),
        ],
      ),
      Vehicle(
        id: 'v3',
        name: l.t('vehicles.flatbedTruck'),
        type: l.t('vehicles.large'),
        capacity: l.t('vehicles.capacity8'),
        bestFor: l.t('vehicles.bestForFlatbed'),
        minPrice: 25000,
        maxPrice: 45000,
        icon: LucideIcons.construction,
        suitableItems: [
          l.t('items.machinery'),
          l.t('items.construction'),
          l.t('items.vehicles'),
          l.t('items.pallets'),
        ],
      ),
      Vehicle(
        id: 'v4',
        name: l.t('vehicles.heavyHauler'),
        type: l.t('vehicles.heavyDuty'),
        capacity: l.t('vehicles.capacity15'),
        bestFor: l.t('vehicles.bestForHeavy'),
        minPrice: 40000,
        maxPrice: 80000,
        icon: LucideIcons.locate_fixed,
        suitableItems: [
          l.t('items.bulk'),
          l.t('items.industrial'),
          l.t('items.containers'),
          l.t('items.heavy'),
        ],
      ),
    ];
  }

  static List<Driver> getDrivers(BuildContext context) {
    // Driver names remain as-is (proper names don't translate)
    return [
      const Driver(
        id: 'd1', name: 'Kouamé Jean', rating: 4.9, trips: 234,
        distanceKm: 1.2, eta: '5 min', isVerified: true, isAvailable: true, vehicleType: 'Small',
      ),
      const Driver(
        id: 'd2', name: 'Fotso Paul', rating: 4.7, trips: 156,
        distanceKm: 2.8, eta: '10 min', isVerified: true, isAvailable: true, vehicleType: 'Small',
      ),
      const Driver(
        id: 'd3', name: 'Ngole Marie', rating: 4.8, trips: 312,
        distanceKm: 0.8, eta: '3 min', isVerified: true, isAvailable: true, vehicleType: 'Medium',
      ),
      const Driver(
        id: 'd4', name: 'Biya Samuel', rating: 4.5, trips: 89,
        distanceKm: 4.1, eta: '15 min', isVerified: false, isAvailable: true, vehicleType: 'Medium',
      ),
      const Driver(
        id: 'd5', name: 'Ekotto André', rating: 4.9, trips: 445,
        distanceKm: 3.5, eta: '12 min', isVerified: true, isAvailable: false, vehicleType: 'Large',
      ),
    ];
  }
}

// Legacy constants for backward compatibility during migration
const List<Vehicle> mockVehicles = [];
final List<Driver> mockDrivers = [];