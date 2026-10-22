// lib/screens/booking/steps/confirmation_step.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../models/booking_models.dart';
import '../widgets/summary_section.dart';

class ConfirmationStep extends StatelessWidget {
  final BookingState booking;
  final double price;
  final VoidCallback onConfirm;

  const ConfirmationStep({
    super.key,
    required this.booking,
    required this.price,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final itemCount = booking.items.fold<int>(0, (s, i) => s + i.quantity);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: AppColors.outlineVariant.withOpacity(0.3),
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withOpacity(0.03),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SummarySection(
                  icon: LucideIcons.truck,
                  iconColor: AppColors.deepNavy,
                  title: 'Vehicle',
                  value: booking.selectedVehicle?.name ?? '',
                  subtitle:
                      '${booking.selectedVehicle?.type} • ${booking.selectedVehicle?.capacity}',
                ),
                const Divider(height: 24),
                SummarySection(
                  icon: LucideIcons.user,
                  iconColor: AppColors.fleetGreen,
                  title: 'Driver',
                  value: booking.selectedDriver?.name ?? '',
                  subtitle:
                      '${booking.selectedDriver?.rating}★ • ${booking.selectedDriver?.distanceKm} km away',
                ),
                const Divider(height: 24),
                SummarySection(
                  icon: LucideIcons.package,
                  iconColor: AppColors.navOrange,
                  title: 'Items',
                  value: '$itemCount items',
                  subtitle: booking.items.map((i) => '${i.quantity}x ${i.name}').join(', '),
                ),
                const Divider(height: 24),
                SummarySection(
                  icon: LucideIcons.map_pin,
                  iconColor: AppColors.deepNavy,
                  title: 'Route',
                  value: booking.pickupLocation.isEmpty ? 'Not set' : booking.pickupLocation,
                  subtitle:
                      '→ ${booking.deliveryLocation.isEmpty ? 'Not set' : booking.deliveryLocation}',
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.fleetGreen, AppColors.secondaryContainer],
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: AppColors.fleetGreen.withOpacity(0.3),
                  blurRadius: 16,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                Text(
                  'Total to Pay',
                  style: AppTypography.bodyMd.copyWith(
                    color: Colors.white.withOpacity(0.8),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  CurrencyFormatter.formatFCFA(price),
                  style: AppTypography.headlineXl.copyWith(
                    color: Colors.white,
                    fontSize: 28,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: () {
              HapticFeedback.heavyImpact();
              onConfirm();
            },
            child: Container(
              width: double.infinity,
              height: 58,
              decoration: BoxDecoration(
                color: AppColors.deepNavy,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.deepNavy.withOpacity(0.3),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(LucideIcons.circle_check, color: Colors.white, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    'Confirm & Book Now',
                    style: AppTypography.labelLg.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}