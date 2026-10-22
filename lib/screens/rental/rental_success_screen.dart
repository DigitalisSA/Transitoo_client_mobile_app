// lib/screens/rental/rental_success_screen.dart
// Shown after POST /locations succeeds — displays the contract (RESERVEE).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/navigation/app_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import 'models/rental_models.dart';

class RentalSuccessScreen extends StatelessWidget {
  final RentalContract contract;

  const RentalSuccessScreen({super.key, required this.contract});

  int get _days {
    if (contract.dureeJours != null && contract.dureeJours! > 0) {
      return contract.dureeJours!;
    }
    final start = contract.dateDebut;
    final end = contract.dateFinPrevue;
    if (start == null || end == null) return 0;
    return (end.difference(start).inHours / 24).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isPending = contract.isPendingConfirmation;

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                child: Column(
                  children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.fleetGreen.withOpacity(0.12),
                      ),
                      child: const Icon(LucideIcons.check,
                          size: 42, color: AppColors.fleetGreen),
                    ),
                    const SizedBox(height: 18),
                    Text(l.t('rental.successTitle'),
                        textAlign: TextAlign.center,
                        style: AppTypography.headlineMd.copyWith(
                            fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Text(l.t('rental.successSubtitle'),
                        textAlign: TextAlign.center,
                        style: AppTypography.bodyMd.copyWith(
                            color: AppColors.onSurfaceVariant, height: 1.45)),
                    const SizedBox(height: 24),

                    // Contract card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(16),
                        border:
                            Border.all(color: AppColors.outlineVariant.withOpacity(0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(l.t('rental.reference'),
                                  style: AppTypography.bodySm.copyWith(
                                      color: AppColors.onSurfaceVariant)),
                              const Spacer(),
                              GestureDetector(
                                onTap: () {
                                  Clipboard.setData(
                                      ClipboardData(text: contract.reference));
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text(l.t('rental.copied')),
                                    behavior: SnackBarBehavior.floating,
                                  ));
                                },
                                child: const Icon(LucideIcons.copy,
                                    size: 16, color: AppColors.outline),
                              ),
                            ],
                          ),
                          Text(contract.reference,
                              style: AppTypography.headlineMd.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.deepNavy,
                                  letterSpacing: 0.5)),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: isPending
                                  ? Colors.orange.withOpacity(0.12)
                                  : AppColors.fleetGreen.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              isPending ? l.t('common.pending') : contract.statut,
                              style: AppTypography.labelMd.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isPending ? Colors.orange : AppColors.fleetGreen,
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Divider(height: 1),
                          ),
                          if (contract.vehicleName.isNotEmpty)
                            _infoRow(LucideIcons.car, contract.vehicleName,
                                contract.immatriculation),
                          if (contract.dateDebut != null &&
                              contract.dateFinPrevue != null)
                            _infoRow(
                                LucideIcons.calendar,
                                '${l.formatDate(contract.dateDebut!)} → ${l.formatDate(contract.dateFinPrevue!)}'
                                '${_days > 0 ? ' · $_days ${l.t('rental.perDay')}' : ''}'
                                .replaceFirst(' / ${l.t('rental.perDay')}', ''),
                                null),
                          if (contract.avecChauffeur)
                            _infoRow(LucideIcons.user, l.t('rental.withDriver'), null),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Amounts
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(16),
                        border:
                            Border.all(color: AppColors.outlineVariant.withOpacity(0.4)),
                      ),
                      child: Column(
                        children: [
                          _amountRow(l.t('rental.amountTotal'),
                              CurrencyFormatter.formatCompact(contract.montantTotal),
                              bold: true),
                          _amountRow(l.t('rental.amountPaid'),
                              CurrencyFormatter.formatCompact(contract.montantPaye)),
                          _amountRow(l.t('rental.amountDue'),
                              CurrencyFormatter.formatCompact(contract.resteAPayer),
                              bold: true),
                          if (contract.cautionMontant > 0) ...[
                            const SizedBox(height: 10),
                            Text(
                              l.t('rental.depositAtPickup', {
                                'amount': CurrencyFormatter.formatCompact(contract.cautionMontant),
                              }),
                              style: AppTypography.bodySm.copyWith(
                                  color: AppColors.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.deepNavy.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(LucideIcons.info, size: 18, color: AppColors.deepNavy),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(l.t('rental.noPaymentNote'),
                                style: AppTypography.bodySm.copyWith(
                                    color: AppColors.onSurfaceVariant, height: 1.4)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Actions
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: () => AppRouter.goToTab(context, AppRoutes.home),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.fleetGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(l.t('rental.backToHome'),
                          style: AppTypography.labelLg.copyWith(
                              color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        AppRouter.goToTab(context, AppRoutes.rental, force: true),
                    child: Text(l.t('rental.browseMore'),
                        style: AppTypography.labelMd.copyWith(
                            color: AppColors.fleetGreen,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String main, String? sub) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              sub == null || sub.isEmpty ? main : '$main · $sub',
              style: AppTypography.bodyMd.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _amountRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
          Text(value,
              style: AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w800,
                  color: bold ? AppColors.deepNavy : AppColors.onSurface)),
        ],
      ),
    );
  }
}