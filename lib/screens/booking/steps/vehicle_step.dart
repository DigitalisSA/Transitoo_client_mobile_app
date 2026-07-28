// lib/screens/booking/steps/vehicle_step.dart

import 'package:client_app/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/app_typography.dart';
import '../models/booking_models.dart';
import '../models/mock_data.dart';
import '../widgets/vehicle_card.dart';

class VehicleStep extends StatelessWidget {
  final BookingState booking;
  final ValueChanged<Vehicle> onVehicleSelected;

  const VehicleStep({
    super.key,
    required this.booking,
    required this.onVehicleSelected,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l.t('booking.whereGoing'),
            style: AppTypography.bodyMd.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          ...mockVehicles.map((vehicle) => VehicleCard(
                vehicle: vehicle,
                isSelected: booking.selectedVehicle?.id == vehicle.id,
                onTap: () => onVehicleSelected(vehicle),
              )),
        ],
      ),
    );
  }
}