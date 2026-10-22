// lib/screens/rental/rental_booking_screen.dart
// Rental flow — PDF steps 2c (devis) + 3a (reservation):
//   1. Dates + quote  (POST /locations/devis)
//   2. Renter info    (locataire_*)
//   3. Review         (POST /locations → contract RESERVEE)

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/services/rental_api_service.dart';
import '../../core/services/user_session_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import 'models/rental_models.dart';
import 'rental_success_screen.dart';

class RentalBookingScreen extends StatefulWidget {
  final RentalCar car;

  const RentalBookingScreen({super.key, required this.car});

  @override
  State<RentalBookingScreen> createState() => _RentalBookingScreenState();
}

class _RentalBookingScreenState extends State<RentalBookingScreen> {
  static const int _stepCount = 3;
  int _step = 0;

  // ── Step 1: dates & quote ──
  late DateTime _pickup; // always at 09:00 → exact day count
  late DateTime _return;
  bool _avecChauffeur = false;
  RentalDevis? _devis;
  bool _isLoadingDevis = false;
  String? _devisError;
  Timer? _debounce;

  // ── Step 2: renter info ──
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  final _licenseCtrl = TextEditingController();
  final _pickupPlaceCtrl = TextEditingController();
  final _returnPlaceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String _locataireType = 'PARTICULIER';
  bool _showFieldErrors = false;

  // ── Step 3: review & submit ──
  bool _acceptedTerms = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _pickup = DateTime(today.year, today.month, today.day + 1, 9);
    _return = _pickup.add(const Duration(days: 3));
    _loadUserProfile();
    _fetchDevis();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _idCtrl.dispose();
    _licenseCtrl.dispose();
    _pickupPlaceCtrl.dispose();
    _returnPlaceCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  // Prefill renter info from the logged-in user
  Future<void> _loadUserProfile() async {
    await UserSessionService.instance.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _nameCtrl.text = UserSessionService.instance.firstName;
      _phoneCtrl.text = UserSessionService.instance.phone ?? '';
      _emailCtrl.text = UserSessionService.instance.email ?? '';
    });
  }

  // ── Devis (PDF 2c) — refetched when dates / driver option change ──
  void _scheduleDevis() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _fetchDevis);
  }

  Future<void> _fetchDevis() async {
    if (!_datesValid) return;
    setState(() {
      _isLoadingDevis = true;
      _devisError = null;
    });
    try {
      final devis = await RentalApiService.getDevis(
        vehicleId: widget.car.id,
        dateDebut: _pickup,
        dateFinPrevue: _return,
        avecChauffeur: _avecChauffeur,
      );
      if (!mounted) return;
      setState(() {
        _devis = devis;
        _isLoadingDevis = false;
      });
    } on RentalApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _devis = null;
        _isLoadingDevis = false;
        _devisError = e.userMessage;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _devis = null;
        _isLoadingDevis = false;
        _devisError = AppLocalizations.of(context).t('rental.quoteError');
      });
    }
  }

  bool get _datesValid => _return.isAfter(_pickup);

  // Quote computed & period free → can continue
  bool get _quoteReady =>
      _datesValid && !_isLoadingDevis && _devis != null && _devis!.disponible;

  bool get _infoValid =>
      _nameCtrl.text.trim().isNotEmpty && _phoneCtrl.text.trim().isNotEmpty;

  // ── Date pickers (time kept at 09:00) ──
  Future<void> _pickDate({required bool isPickup}) async {
    final l = AppLocalizations.of(context);
    final today = DateTime.now();
    final first = isPickup
        ? DateTime(today.year, today.month, today.day)
        : DateTime(_pickup.year, _pickup.month, _pickup.day + 1);
    final initial = isPickup ? _pickup : (_return.isBefore(first) ? first : _return);

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: today.add(const Duration(days: 365)),
      helpText: l.t(isPickup ? 'rental.pickupDate' : 'rental.returnDate'),
    );
    if (picked == null || !mounted) return;

    setState(() {
      if (isPickup) {
        _pickup = DateTime(picked.year, picked.month, picked.day, 9);
        if (!_return.isAfter(_pickup)) _return = _pickup.add(const Duration(days: 1));
      } else {
        _return = DateTime(picked.year, picked.month, picked.day, 9);
      }
    });
    _scheduleDevis();
  }

  // ── Step navigation ──
  void _goNext() {
    if (_step == 0) {
      if (!_quoteReady) return;
      setState(() => _step = 1);
    } else if (_step == 1) {
      setState(() => _showFieldErrors = true);
      if (_infoValid) setState(() => _step = 2);
    }
  }

  void _goBack() {
    if (_step > 0) setState(() => _step -= 1);
  }

  // ── Submit (PDF 3a — POST /locations) ──
  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (!_acceptedTerms) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context).t('rental.termsLabel')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    setState(() => _isSubmitting = true);
    try {
      final contract = await RentalApiService.createReservation(
        RentalReservationRequest(
          vehiculeId: widget.car.id,
          dateDebut: _pickup,
          dateFinPrevue: _return,
          avecChauffeur: _avecChauffeur,
          locataireType: _locataireType,
          locataireNom: _nameCtrl.text.trim(),
          locataireTelephone: _phoneCtrl.text.trim(),
          locataireEmail: _emailCtrl.text.trim(),
          locatairePieceIdentite: _idCtrl.text.trim(),
          locatairePermis: _licenseCtrl.text.trim(),
          lieuPriseEnCharge: _pickupPlaceCtrl.text.trim(),
          lieuRetour: _returnPlaceCtrl.text.trim(),
          notes: _notesCtrl.text.trim(),
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => RentalSuccessScreen(contract: contract)),
      );
    } on RentalApiException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.userMessage),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context).t('rental.bookingFailed')),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  // ═════════════════ Build ═════════════════

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final titles = [l.t('rental.stepDates'), l.t('rental.stepInfo'), l.t('rental.stepReview')];

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceContainerLowest,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          onPressed: _step > 0 ? _goBack : () => Navigator.of(context).pop(),
          icon: const Icon(LucideIcons.arrow_left),
          color: AppColors.onSurface,
        ),
        title: Text(
          titles[_step],
          style: AppTypography.labelLg.copyWith(
            fontWeight: FontWeight.w700,
            color: AppColors.onSurface,
          ),
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          _StepHeader(current: _step, count: _stepCount, labels: titles),
          Expanded(
            child: IndexedStack(
              index: _step,
              children: [
                _buildDatesStep(l),
                _buildInfoStep(l),
                _buildReviewStep(l),
              ],
            ),
          ),
          _buildBottomBar(l),
        ],
      ),
    );
  }

  // ── Step 1: dates + quote ──
  Widget _buildDatesStep(AppLocalizations l) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Car reminder
          Row(
            children: [
              Expanded(
                child: Text(widget.car.name,
                    style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)),
              ),
              Text(
                '${CurrencyFormatter.formatCompact(widget.car.pricePerDay)} / ${l.t('rental.perDay')}',
                style: AppTypography.labelMd.copyWith(
                    color: AppColors.deepNavy, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 14),

          _DateTile(
            label: l.t('rental.pickupDate'),
            value: l.formatDate(_pickup),
            icon: LucideIcons.calendar,
            onTap: () => _pickDate(isPickup: true),
          ),
          const SizedBox(height: 10),
          _DateTile(
            label: l.t('rental.returnDate'),
            value: l.formatDate(_return),
            icon: LucideIcons.calendar_check,
            onTap: () => _pickDate(isPickup: false),
          ),

          // Driver option (only if the car offers it)
          if (widget.car.locationAvecChauffeur) ...[
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
              ),
              child: SwitchListTile(
                value: _avecChauffeur,
                onChanged: (v) {
                  setState(() => _avecChauffeur = v);
                  _scheduleDevis();
                },
                activeColor: AppColors.fleetGreen,
                secondary: const Icon(LucideIcons.user, color: AppColors.deepNavy),
                title: Text(l.t('rental.withDriver'),
                    style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w600)),
                subtitle: widget.car.prixChauffeurJour != null
                    ? Text(
                        l.t('rental.withDriverNote',
                            {'price': CurrencyFormatter.formatCompact(widget.car.prixChauffeurJour!)}),
                        style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant),
                      )
                    : null,
              ),
            ),
          ],

          // Rental conditions (PDF: conditions_location — shown to the client)
          if ((widget.car.conditionsLocation ?? '').isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(LucideIcons.info, size: 16, color: AppColors.outline),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(widget.car.conditionsLocation!,
                      style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                ),
              ],
            ),
          ],

          const SizedBox(height: 22),
          Text(l.t('rental.quoteTitle'),
              style: AppTypography.headlineMd.copyWith(fontSize: 18)),
          const SizedBox(height: 10),
          _buildQuoteSection(l),
        ],
      ),
    );
  }

  Widget _buildQuoteSection(AppLocalizations l) {
    if (_isLoadingDevis) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: _cardDecoration(),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.fleetGreen),
            ),
            const SizedBox(width: 12),
            Text(l.t('rental.quoteLoading'),
                style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
          ],
        ),
      );
    }

    if (_devisError != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: _cardDecoration(),
        child: Column(
          children: [
            const Icon(LucideIcons.wifi, size: 30, color: AppColors.outline),
            const SizedBox(height: 8),
            Text(_devisError!,
                textAlign: TextAlign.center,
                style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
            TextButton.icon(
              onPressed: _fetchDevis,
              icon: const Icon(LucideIcons.refresh_cw, size: 16),
              label: Text(l.t('common.retry')),
            ),
          ],
        ),
      );
    }

    final devis = _devis;
    if (devis == null) return const SizedBox.shrink();

    // Period conflicts → block the flow (PDF: disponible=false)
    if (!devis.disponible) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.error.withOpacity(0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.error.withOpacity(0.3)),
        ),
        child: Column(
          children: [
            const Icon(LucideIcons.calendar_x, size: 30, color: AppColors.error),
            const SizedBox(height: 8),
            Text(l.t('rental.notAvailableTitle'),
                style: AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w700, color: AppColors.error)),
            const SizedBox(height: 6),
            Text(l.t('rental.notAvailableBody'),
                textAlign: TextAlign.center,
                style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                devis.duree.jours == 1
                    ? l.t('rental.dayLine')
                    : l.t('rental.daysLine', {'count': '${devis.duree.jours}'}),
                style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.fleetGreen.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(devis.modeTarification,
                    style: AppTypography.labelMd.copyWith(
                        fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.fleetGreen)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ..._priceRows(l, devis),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l.t('rental.amountTotal'),
                  style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700, fontSize: 16)),
              Text(CurrencyFormatter.formatCompact(devis.montantTotal),
                  style: AppTypography.headlineMd.copyWith(
                      fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.deepNavy)),
            ],
          ),
          // Caution — not included in the total (PDF)
          if (devis.cautionMontant > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.deepNavy.withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(LucideIcons.shield, size: 16, color: AppColors.deepNavy),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${l.t('rental.depositLine')} : '
                      '${CurrencyFormatter.formatCompact(devis.cautionMontant)} — '
                      '${l.t('rental.depositNote')}',
                      style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l.t('rental.kmIncludedLine'),
                  style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
              Text(
                devis.kilometrageInclus == null
                    ? l.t('rental.unlimited')
                    : '${devis.kilometrageInclus} ${l.t('common.km')}',
                style: AppTypography.labelMd.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _priceRows(AppLocalizations l, RentalDevis devis) {
    final rows = <Widget>[
      _PriceRow(
        label: l.t('rental.baseLine', {'mode': devis.modeTarification}),
        value: '${CurrencyFormatter.formatCompact(devis.prixUnitaire)} × ${devis.quantite}',
      ),
    ];
    if (devis.fraisChauffeur > 0) {
      rows.add(_PriceRow(
          label: l.t('rental.driverLine'),
          value: CurrencyFormatter.formatCompact(devis.fraisChauffeur)));
    }
    if (devis.fraisSupplementaires > 0) {
      rows.add(_PriceRow(
          label: l.t('rental.extraLine'),
          value: CurrencyFormatter.formatCompact(devis.fraisSupplementaires)));
    }
    if (devis.remise > 0) {
      rows.add(_PriceRow(
          label: l.t('rental.remiseLine'),
          value: '-${CurrencyFormatter.formatCompact(devis.remise)}'));
    }
    return rows;
  }

  // ── Step 2: renter info ──
  Widget _buildInfoStep(AppLocalizations l) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.t('rental.yourInfo'),
              style: AppTypography.headlineMd.copyWith(fontSize: 18)),
          const SizedBox(height: 14),

          // Renter type (PARTICULIER / ENTREPRISE)
          Row(
            children: [
              Expanded(
                child: _TypeChip(
                  label: l.t('rental.typeIndividual'),
                  selected: _locataireType == 'PARTICULIER',
                  onTap: () => setState(() => _locataireType = 'PARTICULIER'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TypeChip(
                  label: l.t('rental.typeCompany'),
                  selected: _locataireType == 'ENTREPRISE',
                  onTap: () => setState(() => _locataireType = 'ENTREPRISE'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          _buildField(
            controller: _nameCtrl,
            label: l.t('rental.fullName'),
            requiredField: true,
            icon: LucideIcons.user,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _phoneCtrl,
            label: l.t('rental.phoneLabel'),
            requiredField: true,
            icon: LucideIcons.phone,
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _emailCtrl,
            label: l.t('rental.emailLabel'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.mail,
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _idCtrl,
            label: l.t('rental.idNumber'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.credit_card,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _licenseCtrl,
            label: l.t('rental.licenseNumber'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.car,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _pickupPlaceCtrl,
            label: l.t('rental.pickupLocation'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.map_pin,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _returnPlaceCtrl,
            label: l.t('rental.returnLocation'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.map_pin,
          ),
          const SizedBox(height: 12),
          _buildField(
            controller: _notesCtrl,
            label: l.t('rental.notesLabel'),
            hint: l.t('rental.optional'),
            icon: LucideIcons.file_text,
            maxLines: 3,
          ),
        ],
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    bool requiredField = false,
    String? hint,
    IconData? icon,
    TextInputType? keyboardType,
    int maxLines = 1,
  }) {
    final showError =
        requiredField && _showFieldErrors && controller.text.trim().isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          requiredField ? '$label *' : label,
          style: AppTypography.labelMd.copyWith(
              fontWeight: FontWeight.w600, color: AppColors.onSurface),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          style: AppTypography.bodyMd,
          onChanged: requiredField ? (_) => setState(() {}) : null,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppTypography.bodySm.copyWith(color: AppColors.outline),
            prefixIcon: icon != null
                ? Icon(icon, size: 18, color: AppColors.outline)
                : null,
            isDense: true,
            filled: true,
            fillColor: AppColors.surfaceContainerLowest,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: AppColors.outlineVariant.withOpacity(0.6)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.fleetGreen),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.error),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.error),
            ),
            errorText: showError
                ? AppLocalizations.of(context).t('rental.fieldRequired')
                : null,
          ),
        ),
      ],
    );
  }

  // ── Step 3: review & confirm ──
  Widget _buildReviewStep(AppLocalizations l) {
    final devis = _devis;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.t('rental.reviewTitle'),
              style: AppTypography.headlineMd.copyWith(fontSize: 18)),
          const SizedBox(height: 16),

          // Vehicle + period
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: _cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.car.name,
                    style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)),
                if ((widget.car.immatriculation ?? '').isNotEmpty)
                  Text(widget.car.immatriculation!,
                      style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                const SizedBox(height: 10),
                _reviewRow(l.t('rental.periodSection'),
                    '${l.formatDate(_pickup)} → ${l.formatDate(_return)}'),
                if (widget.car.locationAvecChauffeur)
                  _reviewRow(l.t('rental.withDriver'),
                      _avecChauffeur ? l.t('common.yes') : l.t('common.no')),
                if (devis != null)
                  _reviewRow(
                      l.t('rental.kmIncludedLine'),
                      devis.kilometrageInclus == null
                          ? l.t('rental.unlimited')
                          : '${devis.kilometrageInclus} ${l.t('common.km')}'),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Price (display only — server recalculates on submit)
          if (devis != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: _cardDecoration(),
              child: Column(
                children: [
                  ..._priceRows(l, devis),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l.t('rental.amountTotal'),
                          style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)),
                      Text(CurrencyFormatter.formatCompact(devis.montantTotal),
                          style: AppTypography.headlineMd.copyWith(
                              fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.deepNavy)),
                    ],
                  ),
                  if (devis.cautionMontant > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${l.t('rental.depositLine')} : '
                      '${CurrencyFormatter.formatCompact(devis.cautionMontant)} — '
                      '${l.t('rental.depositNote')}',
                      style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 16),

          // Renter recap
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: _cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.t('rental.renterSection'),
                    style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                _reviewRow(l.t('rental.fullName'), _nameCtrl.text.trim()),
                _reviewRow(l.t('rental.phoneLabel'), _phoneCtrl.text.trim()),
                if (_emailCtrl.text.trim().isNotEmpty)
                  _reviewRow(l.t('rental.emailLabel'), _emailCtrl.text.trim()),
                if (_idCtrl.text.trim().isNotEmpty)
                  _reviewRow(l.t('rental.idNumber'), _idCtrl.text.trim()),
                if (_licenseCtrl.text.trim().isNotEmpty)
                  _reviewRow(l.t('rental.licenseNumber'), _licenseCtrl.text.trim()),
                if (_pickupPlaceCtrl.text.trim().isNotEmpty)
                  _reviewRow(l.t('rental.pickupLocation'), _pickupPlaceCtrl.text.trim()),
                if (_returnPlaceCtrl.text.trim().isNotEmpty)
                  _reviewRow(l.t('rental.returnLocation'), _returnPlaceCtrl.text.trim()),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Terms
          GestureDetector(
            onTap: () => setState(() => _acceptedTerms = !_acceptedTerms),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: _acceptedTerms,
                  onChanged: (v) => setState(() => _acceptedTerms = v ?? false),
                  activeColor: AppColors.fleetGreen,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(l.t('rental.termsLabel'),
                        style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // No payment in-app note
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
    );
  }

  Widget _reviewRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 120,
              child: Text(label,
                  style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
            ),
            Expanded(
              child: Text(value.isEmpty ? '—' : value,
                  style: AppTypography.bodySm.copyWith(
                      fontWeight: FontWeight.w600, color: AppColors.onSurface)),
            ),
          ],
        ),
      );

  // ── Bottom bar ──
  Widget _buildBottomBar(AppLocalizations l) {
    final canContinue = _step == 0 ? _quoteReady : true;
    final label = _step < 2
        ? l.t('common.continue')
        : l.t('rental.confirmWithPrice', {
            'price': _devis != null
                ? CurrencyFormatter.formatCompact(_devis!.montantTotal)
                : '',
          });

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (_step > 0) ...[
              GestureDetector(
                onTap: _goBack,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.outlineVariant),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(LucideIcons.arrow_left,
                      size: 20, color: AppColors.onSurface),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: ElevatedButton(
                onPressed: _isSubmitting
                    ? null
                    : (_step == 2 ? _submit : (canContinue ? _goNext : null)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.fleetGreen,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppColors.fleetGreen.withOpacity(0.4),
                  elevation: 0,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white),
                      )
                    : Text(label,
                        style: AppTypography.labelLg.copyWith(
                            color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _cardDecoration() => BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.4)),
      );
}

// ═════════════════ Small widgets ═════════════════

class _StepHeader extends StatelessWidget {
  final int current;
  final int count;
  final List<String> labels;

  const _StepHeader({
    required this.current,
    required this.count,
    required this.labels,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surfaceContainerLowest,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Row(
        children: List.generate(count * 2 - 1, (i) {
          if (i.isOdd) {
            return Expanded(child: Divider(height: 1, color: AppColors.outlineVariant.withOpacity(0.5)));
          }
          final step = i ~/ 2;
          final done = step < current;
          final active = step == current;
          return Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done || active
                      ? AppColors.fleetGreen
                      : AppColors.surfaceContainerHigh,
                ),
                child: Center(
                  child: done
                      ? const Icon(Icons.check, size: 14, color: Colors.white)
                      : Text(
                          '${step + 1}',
                          style: AppTypography.labelMd.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: active ? Colors.white : AppColors.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                labels[step],
                style: AppTypography.labelMd.copyWith(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active || done ? AppColors.deepNavy : AppColors.onSurfaceVariant,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _DateTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;

  const _DateTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.outlineVariant.withOpacity(0.5)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppColors.deepNavy),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: AppTypography.labelMd.copyWith(
                          fontSize: 11, color: AppColors.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Text(value,
                      style: AppTypography.labelLg.copyWith(fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const Icon(LucideIcons.chevron_down, size: 16, color: AppColors.outline),
          ],
        ),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TypeChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.fleetGreen : AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.fleetGreen : AppColors.outlineVariant.withOpacity(0.6),
          ),
        ),
        child: Text(
          label,
          style: AppTypography.labelMd.copyWith(
            color: selected ? Colors.white : AppColors.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _PriceRow extends StatelessWidget {
  final String label;
  final String value;

  const _PriceRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
          Text(value,
              style: AppTypography.labelMd.copyWith(
                  fontWeight: FontWeight.w700, color: AppColors.onSurface)),
        ],
      ),
    );
  }
}