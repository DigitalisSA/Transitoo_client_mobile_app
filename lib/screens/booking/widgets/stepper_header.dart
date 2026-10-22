// lib/screens/booking/widgets/stepper_header.dart

import 'package:client_app/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';

class StepperHeader extends StatelessWidget {
  final int currentStep;
  final List<String> stepTitles;
  final VoidCallback onBack;

  const StepperHeader({
    super.key,
    required this.currentStep,
    required this.stepTitles,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: AppColors.outlineVariant.withOpacity(0.3)),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (currentStep > 0)
                  GestureDetector(
                    onTap: onBack,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        LucideIcons.chevron_left,
                        size: 18,
                        color: AppColors.onSurface,
                      ),
                    ),
                  ),
                if (currentStep > 0) const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    stepTitles[currentStep],
                    style: AppTypography.headlineMd.copyWith(fontSize: 18),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    l.t('common.step', {'current': '${currentStep + 1}', 'total': '${stepTitles.length}'}),
                    style: AppTypography.labelMd.copyWith(
                      color: AppColors.fleetGreen,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: List.generate(stepTitles.length, (index) {
                final isActive = index <= currentStep;
                final isCurrent = index == currentStep;
                return Expanded(
                  child: Container(
                    height: 3,
                    margin: EdgeInsets.only(right: index < stepTitles.length - 1 ? 4 : 0),
                    decoration: BoxDecoration(
                      color: isActive
                          ? isCurrent
                              ? AppColors.fleetGreen
                              : AppColors.fleetGreen.withOpacity(0.5)
                          : AppColors.outlineVariant.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }
}