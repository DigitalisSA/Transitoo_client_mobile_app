// lib/screens/booking/steps/driver_step.dart

import 'package:client_app/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../models/booking_models.dart';
import '../models/mock_data.dart';
import '../widgets/driver_card.dart';

class DriverStep extends StatelessWidget {
  final BookingState booking;
  final ValueChanged<Driver> onDriverSelected;

  const DriverStep({
    super.key,
    required this.booking,
    required this.onDriverSelected,
  });

  List<Driver> get _filteredDrivers {
    if (booking.selectedVehicle == null) return [];
    return mockDrivers
        .where((d) => d.vehicleType == booking.selectedVehicle!.type)
        .toList()
      ..sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final drivers = _filteredDrivers;

    if (drivers.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.user, size: 48, color: AppColors.outline),
            const SizedBox(height: 16),
            Text(
              l.t('booking.noDrivers'),
              style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: drivers.length,
      itemBuilder: (context, index) {
        final driver = drivers[index];
        return DriverCard(
          driver: driver,
          isSelected: booking.selectedDriver?.id == driver.id,
          onTap: () => onDriverSelected(driver),
        );
      },
    );
  }
}