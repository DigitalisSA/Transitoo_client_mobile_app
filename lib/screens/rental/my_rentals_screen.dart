// lib/screens/rental/my_rentals_screen.dart
// ─────────────────────────────────────────────────────────────────
//  NEW SCREEN — "Mes locations" (My Rentals)
//  Lets the client view the vehicles they have rented.
//
//  ✓ Self-contained file — does NOT modify any existing file.
//  ✓ Reuses ApiConstants (endpoint base) + SecureStorageService (token)
//    + AppColors / AppTypography / CurrencyFormatter (design system).
//  ✓ Calls the dedicated endpoint:
//       GET /api/vehicules/locations/mes-locations?page=1&limit=20
//    (the one from your curl — returns ONLY the current user's rentals).
//  ✓ UI matches the existing Fleet Precision design system.
//  ✓ Shows only the data the client needs (professional, clean UI).
//
//  HOW TO USE:
//  1) Save this file as:  lib/screens/rental/my_rentals_screen.dart
//  2) Add the trigger button on the rent page (see instructions at
//     the bottom of this file — a single AppBar action, no design change).
// ─────────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../../core/constants/api_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';

// ═══════════════════════════════════════════════════════════════
//  Lightweight data model — parses ONLY the fields the UI needs.
//  Defined locally so we don't touch rental_models.dart.
// ═══════════════════════════════════════════════════════════════

class _MyRental {
  final int id;
  final String reference;
  final String statut;
  final String statutPaiement;
  final DateTime? dateDebut;
  final DateTime? dateFinPrevue;
  final double montantTotal;
  final double montantPaye;
  final double resteAPayer;
  final bool avecChauffeur;
  final String vehiculeMarque;
  final String vehiculeModele;
  final String vehiculeCouleur;
  final String vehiculeImmatriculation;
  final int? vehiculeAnnee;
  final String? vehiculeCategorie;
  final bool estEnRetard;

  _MyRental({
    required this.id,
    required this.reference,
    required this.statut,
    required this.statutPaiement,
    this.dateDebut,
    this.dateFinPrevue,
    required this.montantTotal,
    required this.montantPaye,
    required this.resteAPayer,
    required this.avecChauffeur,
    required this.vehiculeMarque,
    required this.vehiculeModele,
    required this.vehiculeCouleur,
    required this.vehiculeImmatriculation,
    this.vehiculeAnnee,
    this.vehiculeCategorie,
    required this.estEnRetard,
  });

  factory _MyRental.fromJson(Map<String, dynamic> json) {
    final vehicule = (json['vehicule'] as Map<String, dynamic>?) ?? {};
    final categorie = (vehicule['categorie'] as Map<String, dynamic>?) ?? {};

    double parseDouble(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0;
      return 0;
    }

    return _MyRental(
      id: (json['id'] as num?)?.toInt() ?? 0,
      reference: json['reference']?.toString() ?? '',
      statut: json['statut']?.toString() ?? 'INCONNU',
      statutPaiement: json['statut_paiement']?.toString() ?? 'INCONNU',
      dateDebut: DateTime.tryParse(json['date_debut']?.toString() ?? ''),
      dateFinPrevue:
          DateTime.tryParse(json['date_fin_prevue']?.toString() ?? ''),
      montantTotal: parseDouble(json['montant_total']),
      montantPaye: parseDouble(json['montant_paye']),
      resteAPayer: parseDouble(json['reste_a_payer']),
      avecChauffeur: json['avec_chauffeur'] == true,
      vehiculeMarque: vehicule['marque']?.toString() ?? '',
      vehiculeModele: vehicule['modele']?.toString() ?? '',
      vehiculeCouleur: vehicule['couleur']?.toString() ?? '',
      vehiculeImmatriculation:
          vehicule['immatriculation']?.toString() ?? '',
      vehiculeAnnee: (vehicule['annee'] as num?)?.toInt(),
      vehiculeCategorie: categorie['nom']?.toString(),
      estEnRetard: json['est_en_retard'] == true,
    );
  }

  String get vehicleName {
    final parts =
        [vehiculeMarque, vehiculeModele].where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? 'Véhicule' : parts.join(' ');
  }
}

// ═══════════════════════════════════════════════════════════════
//  Screen
// ═══════════════════════════════════════════════════════════════

class MyRentalsScreen extends StatefulWidget {
  const MyRentalsScreen({super.key});

  @override
  State<MyRentalsScreen> createState() => _MyRentalsScreenState();
}

class _MyRentalsScreenState extends State<MyRentalsScreen> {
  static const _storage = FlutterSecureStorage();

  List<_MyRental> _rentals = [];
  bool _isLoading = true;
  String? _error;

  // Resume stats (from the API "resume" block)
  int _total = 0;
  int _aVenir = 0;
  int _enCours = 0;
  int _terminees = 0;
  int _annulees = 0;

  @override
  void initState() {
    super.initState();
    _loadRentals();
  }

  // ── Network: GET /api/vehicules/locations/mes-locations ──
  Future<void> _loadRentals() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final token = await _storage.read(key: 'access_token');
      final uri = Uri.parse(
        '${ApiConstants.tvsVehiculesBase}/locations/mes-locations',
      ).replace(queryParameters: {'page': '1', 'limit': '20'});

      final response = await http
          .get(
            uri,
            headers: {
              'accept': 'application/json',
              if (token != null && token.isNotEmpty)
                'Authorization': 'Bearer $token',
            },
          )
          .timeout(ApiConstants.requestTimeout);

      if (!mounted) return;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final resume =
            (decoded['resume'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        final List<dynamic> dataList =
            (decoded['data'] as List<dynamic>?) ?? const [];

        final rentals = dataList
            .whereType<Map<String, dynamic>>()
            .map(_MyRental.fromJson)
            .toList();

        setState(() {
          _rentals = rentals;
          _total = (resume['total'] as num?)?.toInt() ?? rentals.length;
          _aVenir = (resume['a_venir'] as num?)?.toInt() ?? 0;
          _enCours = (resume['en_cours'] as num?)?.toInt() ?? 0;
          _terminees = (resume['terminees'] as num?)?.toInt() ?? 0;
          _annulees = (resume['annulees'] as num?)?.toInt() ?? 0;
          _isLoading = false;
        });
      } else if (response.statusCode == 401) {
        setState(() {
          _error = 'Session expirée. Veuillez vous reconnecter.';
          _isLoading = false;
        });
      } else {
        setState(() {
          _error =
              'Impossible de charger vos locations (HTTP ${response.statusCode}).';
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Erreur réseau. Vérifiez votre connexion internet.';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceContainerLowest.withOpacity(0.96),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon:
              const Icon(LucideIcons.arrow_left, color: AppColors.onSurface),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: 'Retour',
        ),
        title: Text(
          'Mes locations',
          style: AppTypography.labelLg.copyWith(
            fontWeight: FontWeight.w700,
            color: AppColors.onSurface,
            fontSize: 18,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            height: 1,
            thickness: 1,
            color: AppColors.outlineVariant.withOpacity(0.22),
          ),
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.fleetGreen,
          onRefresh: _loadRentals,
          child: _buildBody(),
        ),
      ),
    );
  }

  // ── Body dispatcher ──
  Widget _buildBody() {
    if (_isLoading) {
      return ListView(
        // ListView so RefreshIndicator still works while loading
        children: const [
          SizedBox(height: 120),
          Center(
            child: CircularProgressIndicator(color: AppColors.fleetGreen),
          ),
        ],
      );
    }

    if (_error != null) {
      return _buildErrorState();
    }

    if (_rentals.isEmpty) {
      return _buildEmptyState();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _buildSummaryRow(),
        const SizedBox(height: 20),
        Row(
          children: [
            Text(
              '${_rentals.length} '
              'location${_rentals.length > 1 ? 's' : ''}',
              style: AppTypography.labelLg.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: _loadRentals,
              child: Icon(
                LucideIcons.rotate_cw,
                size: 16,
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ..._rentals.map(_buildRentalCard),
      ],
    );
  }

  // ── Summary chips: Total · À venir · En cours · Terminées ──
  Widget _buildSummaryRow() {
    return Row(
      children: [
        Expanded(
          child: _buildStatCard(
            'Total',
            '$_total',
            LucideIcons.car,
            AppColors.deepNavy,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildStatCard(
            'À venir',
            '$_aVenir',
            LucideIcons.clock,
            const Color(0xFF2563EB),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildStatCard(
            'En cours',
            '$_enCours',
            LucideIcons.play,
            AppColors.fleetGreen,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _buildStatCard(
            'Terminées',
            '$_terminees',
            LucideIcons.check,
            const Color(0xFF6B7280),
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard(
      String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: AppTypography.headlineMd.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: AppTypography.labelMd.copyWith(
              fontSize: 10,
              color: AppColors.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  // ── One rental card ──
  Widget _buildRentalCard(_MyRental rental) {
    final statusColor = _statusColor(rental.statut);
    final statusLabel = _statusLabel(rental.statut);
    final paymentColor = _paymentColor(rental.statutPaiement);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.3)),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withOpacity(0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header: vehicle + status badge ──
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    LucideIcons.car,
                    color: AppColors.fleetGreen,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rental.vehicleName,
                        style: AppTypography.labelLg.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (rental.vehiculeCategorie != null &&
                              rental.vehiculeCategorie!.isNotEmpty)
                            _buildChip(
                                rental.vehiculeCategorie!, AppColors.deepNavy),
                          if (rental.vehiculeImmatriculation.isNotEmpty)
                            _buildChip(rental.vehiculeImmatriculation,
                                AppColors.onSurfaceVariant),
                          if (rental.vehiculeCouleur.isNotEmpty)
                            _buildChip(rental.vehiculeCouleur,
                                AppColors.onSurfaceVariant),
                          if (rental.vehiculeAnnee != null)
                            _buildChip('${rental.vehiculeAnnee}',
                                AppColors.onSurfaceVariant),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                    border:
                        Border.all(color: statusColor.withOpacity(0.3)),
                  ),
                  child: Text(
                    statusLabel,
                    style: AppTypography.labelMd.copyWith(
                      color: statusColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const Divider(height: 1, color: Color(0xFFE5EEFF)),

          // ── Dates row ──
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: _buildDateItem(
                    LucideIcons.calendar_plus,
                    'Début',
                    rental.dateDebut,
                    AppColors.fleetGreen,
                  ),
                ),
                Container(
                  width: 32,
                  alignment: Alignment.center,
                  child: Icon(
                    LucideIcons.arrow_right,
                    size: 16,
                    color: AppColors.outline,
                  ),
                ),
                Expanded(
                  child: _buildDateItem(
                    LucideIcons.calendar_check,
                    'Retour',
                    rental.dateFinPrevue,
                    AppColors.navOrange,
                  ),
                ),
              ],
            ),
          ),

          // ── Optional badges (driver / late) ──
          if (rental.avecChauffeur || rental.estEnRetard) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  if (rental.avecChauffeur)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.user_check,
                            size: 13, color: AppColors.deepNavy),
                        const SizedBox(width: 6),
                        Text(
                          'Avec chauffeur',
                          style: AppTypography.labelMd.copyWith(
                            color: AppColors.deepNavy,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  if (rental.estEnRetard)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.triangle_alert,
                            size: 13, color: AppColors.error),
                        const SizedBox(width: 6),
                        Text(
                          'En retard',
                          style: AppTypography.labelMd.copyWith(
                            color: AppColors.error,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],

          // ── Payment summary ──
          Container(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                _buildPaymentRow(
                  'Total',
                  CurrencyFormatter.formatFCFA(rental.montantTotal),
                  AppColors.onSurface,
                  isBold: true,
                ),
                const SizedBox(height: 6),
                _buildPaymentRow(
                  'Payé',
                  CurrencyFormatter.formatFCFA(rental.montantPaye),
                  AppColors.fleetGreen,
                ),
                if (rental.resteAPayer > 0) ...[
                  const SizedBox(height: 6),
                  _buildPaymentRow(
                    'Reste à payer',
                    CurrencyFormatter.formatFCFA(rental.resteAPayer),
                    AppColors.navOrange,
                  ),
                ],
                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFFE5EEFF)),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.credit_card,
                            size: 13, color: paymentColor),
                        const SizedBox(width: 6),
                        Text(
                          _paymentLabel(rental.statutPaiement),
                          style: AppTypography.labelMd.copyWith(
                            color: paymentColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Flexible(
                      child: Text(
                        rental.reference,
                        style: AppTypography.labelMd.copyWith(
                          color: AppColors.outline,
                          fontSize: 10,
                          fontFamily: 'monospace',
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Small UI helpers ──

  Widget _buildChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: AppTypography.labelMd.copyWith(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildDateItem(
      IconData icon, String label, DateTime? date, Color color) {
    final dateText = date != null
        ? '${date.day.toString().padLeft(2, '0')}/'
            '${date.month.toString().padLeft(2, '0')}/'
            '${date.year}'
        : '—';
    final timeText = date != null
        ? '${date.hour.toString().padLeft(2, '0')}:'
            '${date.minute.toString().padLeft(2, '0')}'
        : '';

    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
              Text(
                dateText,
                style: AppTypography.labelLg.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onSurface,
                ),
              ),
              if (timeText.isNotEmpty)
                Text(
                  timeText,
                  style: AppTypography.labelMd.copyWith(
                    fontSize: 10,
                    color: AppColors.outline,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPaymentRow(String label, String value, Color color,
      {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: AppTypography.bodySm.copyWith(
            fontSize: 12,
            color: AppColors.onSurfaceVariant,
            fontWeight: isBold ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        Text(
          value,
          style: AppTypography.labelLg.copyWith(
            fontSize: 13,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }

  // ── Status mappers (statut → color / label) ──

  Color _statusColor(String statut) {
    switch (statut.toUpperCase()) {
      case 'RESERVEE':
      case 'CONFIRMEE':
        return const Color(0xFF2563EB); // blue
      case 'EN_COURS':
      case 'EN_COURS_LOCATION':
        return AppColors.fleetGreen;
      case 'TERMINEE':
        return const Color(0xFF6B7280); // gray
      case 'ANNULEE':
        return AppColors.error;
      default:
        return AppColors.outline;
    }
  }

  String _statusLabel(String statut) {
    switch (statut.toUpperCase()) {
      case 'RESERVEE':
        return 'Réservée';
      case 'CONFIRMEE':
        return 'Confirmée';
      case 'EN_COURS':
      case 'EN_COURS_LOCATION':
        return 'En cours';
      case 'TERMINEE':
        return 'Terminée';
      case 'ANNULEE':
        return 'Annulée';
      default:
        return statut;
    }
  }

  Color _paymentColor(String statut) {
    switch (statut.toUpperCase()) {
      case 'PAYE':
      case 'PAYEE':
        return AppColors.fleetGreen;
      case 'PARTIEL':
      case 'PARTIELLE':
        return AppColors.navOrange;
      case 'EN_ATTENTE':
        return const Color(0xFF6B7280);
      default:
        return AppColors.outline;
    }
  }

  String _paymentLabel(String statut) {
    switch (statut.toUpperCase()) {
      case 'PAYE':
      case 'PAYEE':
        return 'Payé';
      case 'PARTIEL':
      case 'PARTIELLE':
        return 'Partiel';
      case 'EN_ATTENTE':
        return 'En attente';
      default:
        return statut;
    }
  }

  // ── Empty / Error states ──

  Widget _buildEmptyState() {
    return ListView(
      children: [
        const SizedBox(height: 80),
        Center(
          child: Column(
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceContainerHigh,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.car,
                  size: 44,
                  color: AppColors.outline,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Aucune location',
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  "Vous n'avez pas encore loué de véhicule.\n"
                  'Vos réservations apparaîtront ici.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildErrorState() {
    return ListView(
      children: [
        const SizedBox(height: 80),
        Center(
          child: Column(
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppColors.error.withOpacity(0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.wifi_off,
                  size: 44,
                  color: AppColors.error,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Oups !',
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  _error ?? '',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              GestureDetector(
                onTap: _loadRentals,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.rotate_cw,
                          color: Colors.white, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        'Réessayer',
                        style: AppTypography.labelLg.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════
//  WHERE TO ADD THE TRIGGER BUTTON (on the rent page)
//  ─────────────────────────────────────────────────────────────
//
//  File:  lib/screens/rental/rental_catalogue_screen.dart
//
//  The rent page (RentalCatalogueScreen) is the screen registered
//  in lib/core/navigation/app_router.dart as AppRoutes.rental.
//  It almost certainly wraps its body in MainLayout(...).
//
//  Add ONE AppBar action via the `actions:` parameter of MainLayout.
//  This is the smallest possible change — it does NOT touch the
//  page design, only adds a small icon next to the avatar.
//
//  ── STEP 1 — add the import at the top of the file ──
//
//     import 'my_rentals_screen.dart';
//
//  ── STEP 2 — pass an `actions:` list to MainLayout ──
//
//  Before (example — keep your existing MainLayout call as-is,
//  just add the `actions:` line):
//
//     MainLayout(
//       currentRoute: AppRoutes.rental,
//       title: l.t('rental.title'),
//       body: ..., // ← your existing body, unchanged
//       actions: [
//         IconButton(
//           icon: const Icon(LucideIcons.clipboard_list),
//           color: AppColors.onSurface,
//           tooltip: 'Mes locations',
//           onPressed: () {
//             Navigator.of(context).push(
//               MaterialPageRoute(
//                 builder: (_) => const MyRentalsScreen(),
//               ),
//             );
//           },
//         ),
//       ],
//     )
//
//  That's it. A single list-icon appears in the top bar; tapping it
//  opens the new "Mes locations" screen as a pushed route (with a
//  back button). Nothing else on the rent page changes.
//
//  NOTE: if your RentalCatalogueScreen does NOT use MainLayout but
//  builds its own Scaffold+AppBar directly, add the same IconButton
//  to the AppBar's `actions:` list instead — same result.
// ═══════════════════════════════════════════════════════════════
