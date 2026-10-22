// lib/screens/booking/steps/pricing_step.dart

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../models/booking_models.dart';
import '../widgets/price_breakdown.dart';

class PricingStep extends StatefulWidget {
  final BookingState booking;
  final double Function() calculatePrice;
  final List<Map<String, dynamic>> savingsTips;
  final ValueChanged<String> onPickupChanged;
  final ValueChanged<String> onDeliveryChanged;

  const PricingStep({
    super.key,
    required this.booking,
    required this.calculatePrice,
    required this.savingsTips,
    required this.onPickupChanged,
    required this.onDeliveryChanged,
  });

  @override
  State<PricingStep> createState() => _PricingStepState();
}

class _PricingStepState extends State<PricingStep> {
  bool _showBreakdown = false;
  bool _showTips = false;

  @override
  Widget build(BuildContext context) {
    final price = widget.calculatePrice();
    final itemCount = widget.booking.items.fold<int>(0, (s, i) => s + i.quantity);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PriceCard(price: price),
          const SizedBox(height: 20),
          _LocationField(
            label: 'Pickup Location',
            icon: LucideIcons.map_pin,
            iconColor: AppColors.fleetGreen,
            onChanged: widget.onPickupChanged,
          ),
          const SizedBox(height: 12),
          _LocationField(
            label: 'Delivery Location',
            icon: LucideIcons.navigation,
            iconColor: AppColors.navOrange,
            onChanged: widget.onDeliveryChanged,
          ),
          const SizedBox(height: 20),
          _ExpandableCard(
            title: 'Price Breakdown',
            icon: LucideIcons.receipt,
            iconColor: AppColors.deepNavy,
            isExpanded: _showBreakdown,
            onToggle: () => setState(() => _showBreakdown = !_showBreakdown),
            child: widget.booking.selectedVehicle != null
                ? PriceBreakdown(
                    price: price,
                    vehicleName: widget.booking.selectedVehicle!.name,
                    vehicleMinPrice: widget.booking.selectedVehicle!.minPrice,
                    vehicleMaxPrice: widget.booking.selectedVehicle!.maxPrice,
                    driverDistanceKm: widget.booking.selectedDriver?.distanceKm ?? 0,
                    itemCount: itemCount,
                    hasFragileItems: widget.booking.items.any((i) => i.isFragile),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 16),
          if (widget.savingsTips.isNotEmpty)
            _ExpandableCard(
              title: 'Ways to Reduce Price',
              icon: LucideIcons.lightbulb,
              iconColor: AppColors.fleetGreen,
              isExpanded: _showTips,
              onToggle: () => setState(() => _showTips = !_showTips),
              child: Column(
                children: widget.savingsTips.map((tip) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.fleetGreen.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            tip['icon'] as IconData,
                            color: AppColors.fleetGreen,
                            size: 16,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tip['title'] as String,
                                style: AppTypography.labelLg.copyWith(fontSize: 13),
                              ),
                              Text(
                                'Save ${tip['saving']}',
                                style: AppTypography.bodySm.copyWith(
                                  color: AppColors.fleetGreen,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _PriceCard extends StatelessWidget {
  final double price;

  const _PriceCard({required this.price});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.deepNavy, AppColors.primaryContainer],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.deepNavy.withOpacity(0.25),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        children: [
          Text(
            'Estimated Price',
            style: AppTypography.bodyMd.copyWith(
              color: Colors.white.withOpacity(0.7),
            ),
          ),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: price),
            duration: const Duration(milliseconds: 800),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) {
              return Text(
                CurrencyFormatter.formatFCFA(value),
                style: AppTypography.headlineXl.copyWith(
                  color: Colors.white,
                  fontSize: 32,
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Text(
            'Final price may vary based on actual conditions',
            style: AppTypography.bodySm.copyWith(
              color: Colors.white.withOpacity(0.5),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _LocationField extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color iconColor;
  final ValueChanged<String> onChanged;

  const _LocationField({
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
      ),
      child: TextField(
        onChanged: onChanged,
        style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
        decoration: InputDecoration(
          hintText: label,
          hintStyle: AppTypography.bodyMd.copyWith(color: AppColors.outline),
          prefixIcon: Icon(icon, color: iconColor, size: 18),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        ),
      ),
    );
  }
}

class _ExpandableCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color iconColor;
  final bool isExpanded;
  final VoidCallback onToggle;
  final Widget child;

  const _ExpandableCard({
    required this.title,
    required this.icon,
    required this.iconColor,
    required this.isExpanded,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onToggle,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: title == 'Ways to Reduce Price'
              ? AppColors.fleetGreen.withOpacity(0.06)
              : AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: title == 'Ways to Reduce Price'
                ? AppColors.fleetGreen.withOpacity(0.2)
                : AppColors.outlineVariant.withOpacity(0.3),
          ),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: iconColor),
                    const SizedBox(width: 10),
                    Text(
                      title,
                      style: AppTypography.labelLg.copyWith(
                        color: title == 'Ways to Reduce Price' ? AppColors.fleetGreen : null,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                AnimatedRotation(
                  turns: isExpanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    LucideIcons.chevron_down,
                    size: 18,
                    color: iconColor,
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              child: isExpanded
                  ? Column(
                      children: [
                        const SizedBox(height: 16),
                        child,
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}