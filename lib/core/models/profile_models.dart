// lib/core/models/profile_models.dart

class BookingRecord {
  final String id;
  final String pickup;
  final String delivery;
  final String itemType;
  final String truckType;
  final String status;
  final DateTime date;
  final double? price;

  BookingRecord({
    required this.id,
    required this.pickup,
    required this.delivery,
    required this.itemType,
    required this.truckType,
    required this.status,
    required this.date,
    this.price,
  });
}

class DeliveryPreferences {
  String preferredTruckType;
  String preferredContact;
  String deliveryInstructions;
  bool needsLiftAssistance;
  bool fragileHandling;
  String furnitureNotes;

  DeliveryPreferences({
    this.preferredTruckType = 'Medium',
    this.preferredContact = 'Phone',
    this.deliveryInstructions = '',
    this.needsLiftAssistance = false,
    this.fragileHandling = true,
    this.furnitureNotes = '',
  });
}

extension StringExtension on String {
  String capitalize() {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}