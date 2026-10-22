// lib/screens/booking/widgets/price_breakdown.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';

class PriceBreakdown extends StatelessWidget {
  final double price;
  final String vehicleName;
  final double vehicleMinPrice;
  final double vehicleMaxPrice;
  final double driverDistanceKm;
  final int itemCount;
  final bool hasFragileItems;

  const PriceBreakdown({
    super.key,
    required this.price,
    required this.vehicleName,
    required this.vehicleMinPrice,
    required this.vehicleMaxPrice,
    required this.driverDistanceKm,
    required this.itemCount,
    required this.hasFragileItems,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _Row(
          label: 'Base fare ($vehicleName)',
          value: CurrencyFormatter.formatCompact((vehicleMinPrice + vehicleMaxPrice) / 2),
        ),
        _Row(
          label: 'Driver distance (${driverDistanceKm.toStringAsFixed(1)} km)',
          value: '+${CurrencyFormatter.formatCompact(price * 0.1)}',
        ),
        _Row(
          label: 'Items ($itemCount)',
          value: '+${CurrencyFormatter.formatCompact(price * 0.15)}',
        ),
        if (hasFragileItems)
          _Row(
            label: 'Fragile handling',
            value: '+${CurrencyFormatter.formatCompact(price * 0.15)}',
            isHighlight: true,
          ),
        const Divider(height: 24),
        _Row(
          label: 'Total Estimate',
          value: CurrencyFormatter.formatFCFA(price),
          isTotal: true,
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  final bool isTotal;
  final bool isHighlight;

  const _Row({
    required this.label,
    required this.value,
    this.isTotal = false,
    this.isHighlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: isTotal
                ? AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)
                : AppTypography.bodySm.copyWith(
                    color: isHighlight ? AppColors.navOrange : AppColors.onSurfaceVariant,
                  ),
          ),
          Text(
            value,
            style: isTotal
                ? AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppColors.deepNavy,
                  )
                : AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isHighlight ? AppColors.navOrange : AppColors.onSurface,
                  ),
          ),
        ],
      ),
    );
  }
}