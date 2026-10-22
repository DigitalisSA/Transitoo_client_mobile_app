// lib/screens/booking/widgets/item_card.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../models/booking_models.dart';

class ItemCard extends StatefulWidget {
  final int index;
  final TransportItem item;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  const ItemCard({
    super.key,
    required this.index,
    required this.item,
    required this.onChanged,
    required this.onRemove,
  });

  @override
  State<ItemCard> createState() => _ItemCardState();
}

class _ItemCardState extends State<ItemCard> {
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.outlineVariant.withOpacity(0.3),
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withOpacity(0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.deepNavy.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Item ${widget.index + 1}',
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.deepNavy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  widget.onRemove();
                },
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.error.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    LucideIcons.trash,
                    color: AppColors.error,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TextField(
            hint: 'Item name (e.g., Sofa, Fridge)',
            icon: LucideIcons.package,
            onChanged: (v) {
              widget.item.name = v;
              widget.onChanged();
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  hint: 'Qty',
                  icon: LucideIcons.hash,
                  value: widget.item.quantity.toString(),
                  onChanged: (v) {
                    widget.item.quantity = int.tryParse(v) ?? 1;
                    widget.onChanged();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Dropdown(
                  value: widget.item.size,
                  items: const ['Small', 'Medium', 'Large'],
                  icon: LucideIcons.scale,
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => widget.item.size = v);
                      widget.onChanged();
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _NumberField(
            hint: 'Weight (kg)',
            icon: LucideIcons.scale,
            value: widget.item.weightKg > 0 ? widget.item.weightKg.toString() : '',
            onChanged: (v) {
              widget.item.weightKg = double.tryParse(v) ?? 0;
              widget.onChanged();
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.navOrange.withOpacity(0.1),
                ),
                child: const Icon(
                  LucideIcons.triangle_alert,
                  color: AppColors.navOrange,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Fragile item',
                      style: AppTypography.labelLg.copyWith(fontSize: 14),
                    ),
                    Text(
                      'Needs special handling',
                      style: AppTypography.bodySm.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Switch(
                value: widget.item.isFragile,
                onChanged: (v) {
                  setState(() => widget.item.isFragile = v);
                  widget.onChanged();
                },
                activeColor: AppColors.navOrange,
                activeTrackColor: AppColors.navOrange.withOpacity(0.3),
              ),
            ],
          ),
          if (widget.item.isFragile) ...[
            const SizedBox(height: 10),
            _TextField(
              hint: 'Special handling notes',
              icon: LucideIcons.file_text,
              maxLines: 2,
              onChanged: (v) {
                widget.item.notes = v;
                widget.onChanged();
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _TextField extends StatelessWidget {
  final String hint;
  final IconData icon;
  final int maxLines;
  final ValueChanged<String> onChanged;

  const _TextField({
    required this.hint,
    required this.icon,
    this.maxLines = 1,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
      ),
      child: TextField(
        maxLines: maxLines,
        onChanged: onChanged,
        style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppTypography.bodyMd.copyWith(color: AppColors.outline),
          prefixIcon: Icon(icon, color: AppColors.outline, size: 18),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  final String hint;
  final IconData icon;
  final String value;
  final ValueChanged<String> onChanged;

  const _NumberField({
    required this.hint,
    required this.icon,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
      ),
      child: TextField(
        keyboardType: TextInputType.number,
        controller: TextEditingController(text: value)
          ..selection = TextSelection.collapsed(offset: value.length),
        onChanged: onChanged,
        style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppTypography.bodyMd.copyWith(color: AppColors.outline),
          prefixIcon: Icon(icon, color: AppColors.outline, size: 18),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
      ),
    );
  }
}

class _Dropdown extends StatelessWidget {
  final String value;
  final List<String> items;
  final IconData icon;
  final ValueChanged<String?> onChanged;

  const _Dropdown({
    required this.value,
    required this.items,
    required this.icon,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          icon: const Icon(LucideIcons.chevron_down, size: 16),
          dropdownColor: AppColors.surfaceContainerLowest,
          style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
          items: items
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}