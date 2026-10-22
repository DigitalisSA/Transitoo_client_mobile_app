// lib/screens/booking/steps/items_step.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../models/booking_models.dart';
import '../widgets/item_card.dart';

class ItemsStep extends StatefulWidget {
  final BookingState booking;
  final VoidCallback onItemsChanged;

  const ItemsStep({
    super.key,
    required this.booking,
    required this.onItemsChanged,
  });

  @override
  State<ItemsStep> createState() => _ItemsStepState();
}

class _ItemsStepState extends State<ItemsStep> {
  void _addItem() {
    HapticFeedback.lightImpact();
    setState(() {
      widget.booking.items.add(TransportItem());
    });
    widget.onItemsChanged();
  }

  void _removeItem(int index) {
    HapticFeedback.lightImpact();
    setState(() {
      widget.booking.items.removeAt(index);
    });
    widget.onItemsChanged();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'List everything you need to transport',
            style: AppTypography.bodyMd.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          ...widget.booking.items.asMap().entries.map((entry) {
            return ItemCard(
              index: entry.key,
              item: entry.value,
              onChanged: widget.onItemsChanged,
              onRemove: () => _removeItem(entry.key),
            );
          }),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: _addItem,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.fleetGreen.withOpacity(0.3),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(LucideIcons.plus, color: AppColors.fleetGreen, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Add Item',
                    style: AppTypography.labelLg.copyWith(
                      color: AppColors.fleetGreen,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}