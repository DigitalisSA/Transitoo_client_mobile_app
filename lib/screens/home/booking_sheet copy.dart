// lib/screens/home/booking_sheet.dart
// Draggable bottom sheet with step-by-step booking flow.
// Updated: 50% initial height, welcome step, horizontal vehicle cards with expand ABOVE.

import 'dart:math' show max;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/location_utils.dart';
import '../../core/widgets/location_autocomplete_field.dart';
import '../booking/models/booking_models.dart';
import '../booking/models/mock_data.dart';

enum BookingStep {
  welcome,
  locations,
  vehicle,
  fragility,
  pricing,
  driver,
}

class BookingSheet extends StatefulWidget {
  final LocationPlace? pickup;
  final LocationPlace? delivery;
  final List<LatLng>? routePoints;
  final Vehicle? selectedVehicle;
  final int? fragilityLevel;
  final double? calculatedPrice;
  final Driver? assignedDriver;
  final ValueChanged<LocationPlace?> onPickupChanged;
  final ValueChanged<LocationPlace?> onDeliveryChanged;
  final ValueChanged<Vehicle?> onVehicleSelected;
  final ValueChanged<int?> onFragilitySelected;
  final VoidCallback onConfirmBooking;
  final VoidCallback onReset;
  final VoidCallback? onUseCurrentLocation;
  final String googleApiKey;

  const BookingSheet({
    super.key,
    this.pickup,
    this.delivery,
    this.routePoints,
    this.selectedVehicle,
    this.fragilityLevel,
    this.calculatedPrice,
    this.assignedDriver,
    required this.onPickupChanged,
    required this.onDeliveryChanged,
    required this.onVehicleSelected,
    required this.onFragilitySelected,
    required this.onConfirmBooking,
    required this.onReset,
    this.onUseCurrentLocation,
    required this.googleApiKey,
  });

  @override
  State<BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends State<BookingSheet> {
  BookingStep _uiStep = BookingStep.welcome;
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  @override
  void initState() {
    super.initState();
    _syncStepFromProps();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animateSheetTo(0.50);
    });
  }

  @override
  void didUpdateWidget(covariant BookingSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.assignedDriver != null && oldWidget.assignedDriver == null) {
      setState(() => _uiStep = BookingStep.driver);
    }
    if (widget.pickup == null &&
        widget.delivery == null &&
        widget.selectedVehicle == null &&
        widget.fragilityLevel == null &&
        widget.assignedDriver == null &&
        _uiStep != BookingStep.welcome) {
      setState(() => _uiStep = BookingStep.welcome);
    }
  }

  void _syncStepFromProps() {
    if (widget.assignedDriver != null) {
      _uiStep = BookingStep.driver;
    }
  }

  void _goToStep(BookingStep step) {
    setState(() => _uiStep = step);
    switch (step) {
      case BookingStep.welcome:
        _animateSheetTo(0.50);
        break;
      case BookingStep.locations:
        _animateSheetTo(0.50);
        break;
      case BookingStep.vehicle:
        _animateSheetTo(0.55); // INCREASED: 55% for vehicle step with expanded panel
        break;
      case BookingStep.fragility:
        _animateSheetTo(0.50);
        break;
      case BookingStep.pricing:
        _animateSheetTo(0.55);
        break;
      case BookingStep.driver:
        _animateSheetTo(0.40);
        break;
    }
  }

  void _animateSheetTo(double size) {
    _sheetController.animateTo(
      size,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  double _getMinChildSize() {
    switch (_uiStep) {
      case BookingStep.welcome:
        return 0.50;
      case BookingStep.locations:
        return 0.50;
      case BookingStep.vehicle:
        return 0.55; // INCREASED: 55% to fit expanded panel above cards
      case BookingStep.fragility:
        return 0.50;
      case BookingStep.pricing:
        return 0.55;
      case BookingStep.driver:
        return 0.40;
    }
  }

  double _getMaxChildSize() => 0.95;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return DraggableScrollableSheet(
          controller: _sheetController,
          initialChildSize: _getMinChildSize(),
          minChildSize: _getMinChildSize(),
          maxChildSize: _getMaxChildSize(),
          snap: true,
          snapSizes: [_getMinChildSize(), _getMaxChildSize()],
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(28)),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.deepNavy.withOpacity(0.12),
                    blurRadius: 30,
                    offset: const Offset(0, -8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag Handle
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Step Indicator
                  if (_uiStep != BookingStep.driver)
                    _buildStepIndicator(),

                  // Content
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      children: [
                        const SizedBox(height: 4),
                        _buildStepContent(),
                        SizedBox(
                            height: MediaQuery.of(context).padding.bottom + 16),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStepIndicator() {
    final steps = ['Route', 'Vehicle', 'Fragility', 'Price'];
    int activeIndex;
    switch (_uiStep) {
      case BookingStep.welcome:
        activeIndex = 0;
        break;
      case BookingStep.locations:
        activeIndex = 0;
        break;
      case BookingStep.vehicle:
        activeIndex = 1;
        break;
      case BookingStep.fragility:
        activeIndex = 2;
        break;
      case BookingStep.pricing:
        activeIndex = 3;
        break;
      case BookingStep.driver:
        activeIndex = 3;
        break;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Row(
        children: List.generate(steps.length * 2 - 1, (index) {
          if (index.isOdd) {
            final stepIndex = index ~/ 2;
            return Expanded(
              child: Container(
                height: 2,
                color: stepIndex < activeIndex
                    ? AppColors.fleetGreen
                    : AppColors.outlineVariant.withOpacity(0.3),
              ),
            );
          }
          final stepIndex = index ~/ 2;
          final isCompleted = stepIndex < activeIndex;
          final isCurrent = stepIndex == activeIndex;
          return Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: isCompleted || isCurrent
                  ? AppColors.fleetGreen
                  : AppColors.surfaceContainer,
              shape: BoxShape.circle,
              border: Border.all(
                color: isCompleted || isCurrent
                    ? AppColors.fleetGreen
                    : AppColors.outlineVariant,
                width: 2,
              ),
            ),
            child: Center(
              child: isCompleted
                  ? const Icon(
                      LucideIcons.check,
                      size: 12,
                      color: Colors.white,
                    )
                  : Text(
                      '${stepIndex + 1}',
                      style: AppTypography.labelMd.copyWith(
                        color: isCurrent ? Colors.white : AppColors.outline,
                        fontWeight: FontWeight.w700,
                        fontSize: 10,
                      ),
                    ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildStepContent() {
    switch (_uiStep) {
      case BookingStep.welcome:
        return _buildWelcomeStep();
      case BookingStep.locations:
        return _buildLocationsStep();
      case BookingStep.vehicle:
        return _buildVehicleStep();
      case BookingStep.fragility:
        return _buildFragilityStep();
      case BookingStep.pricing:
        return _buildPricingStep();
      case BookingStep.driver:
        return _buildDriverStep();
    }
  }

  // ═══════════════════════════════════════════════════════════
  // WELCOME STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildWelcomeStep() {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 20),
        Text(
          l.t('booking.welcomeTitle'),
          style: AppTypography.headlineLg.copyWith(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            l.t('booking.welcomeSubtitle'),
            style: AppTypography.bodyMd.copyWith(
              color: AppColors.onSurfaceVariant,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 24),
        GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            _goToStep(BookingStep.locations);
          },
          child: Container(
            height: 56,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [AppColors.fleetGreen, AppColors.secondary],
              ),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: AppColors.fleetGreen.withOpacity(0.35),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    l.t('booking.begin'),
                    style: AppTypography.labelLg.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      LucideIcons.arrowRight,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          l.t('booking.tapToStart'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.outline,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // LOCATIONS STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildLocationsStep() {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.t('booking.whereGoing'),
          style: AppTypography.headlineMd.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l.t('booking.enterLocations'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 16),
        LocationAutocompleteField(
          labelKey: 'booking.pickup',
          hintKey: 'booking.pickupHint',
          icon: LucideIcons.mapPin,
          iconColor: AppColors.fleetGreen,
          selectedPlace: widget.pickup,
          onPlaceSelected: widget.onPickupChanged,
          onUseCurrentLocation: () async {
            HapticFeedback.lightImpact();
            widget.onUseCurrentLocation?.call();
            widget.onPickupChanged(
              const LocationPlace(
                id: 'current',
                name: 'Detecting location...',
                address: 'Detecting location...',
                latLng: LatLng(0, 0),
              ),
            );
            try {
              LocationPermission permission =
                  await Geolocator.checkPermission();
              if (permission == LocationPermission.denied) {
                permission = await Geolocator.requestPermission();
                if (permission == LocationPermission.denied) {
                  throw Exception('Location permission denied');
                }
              }
              if (permission == LocationPermission.deniedForever) {
                throw Exception('Location permission permanently denied');
              }
              final position = await Geolocator.getCurrentPosition(
                desiredAccuracy: LocationAccuracy.high,
              );
              final address = await reverseGeocode(
                position.latitude,
                position.longitude,
                widget.googleApiKey,
              );
              widget.onPickupChanged(
                LocationPlace(
                  id: 'current_${position.latitude}_${position.longitude}',
                  name: address,
                  address: address,
                  latLng: LatLng(position.latitude, position.longitude),
                ),
              );
            } catch (e) {
              widget.onPickupChanged(
                const LocationPlace(
                  id: 'current',
                  name: 'Current Location',
                  address: 'Current Location',
                  latLng: LatLng(3.8480, 11.5021),
                ),
              );
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Could not get location: $e'),
                    backgroundColor: AppColors.error,
                    behavior: SnackBarBehavior.floating,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                );
              }
            }
          },
          googleApiKey: widget.googleApiKey,
        ),
        const SizedBox(height: 10),
        LocationAutocompleteField(
          labelKey: 'booking.delivery',
          hintKey: 'booking.deliveryHint',
          icon: LucideIcons.navigation,
          iconColor: AppColors.navOrange,
          selectedPlace: widget.delivery,
          onPlaceSelected: widget.onDeliveryChanged,
          googleApiKey: widget.googleApiKey,
        ),
        const SizedBox(height: 16),
        if (widget.pickup != null && widget.delivery != null)
          _buildContinueButton(
            l.t('booking.continueVehicle'),
            () => _goToStep(BookingStep.vehicle),
          ),
      ],
    );
  }


  // ═══════════════════════════════════════════════════════════
  // VEHICLE STEP — DESCRIPTION ABOVE, CARDS BELOW
  // ═══════════════════════════════════════════════════════════
  Widget _buildVehicleStep() {
    final l = AppLocalizations.of(context);
    final vehicles = LocalizedMockData.getVehicles(context); // <-- FIX: Use localized data
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l.t('booking.chooseVehicle'),
              style: AppTypography.headlineMd.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            GestureDetector(
              onTap: () => _goToStep(BookingStep.locations),
              child: Text(
                l.t('booking.editRoute'),
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.fleetGreen,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          l.t('booking.selectVehicle'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 10),

        // Compact route summary
        _buildCompactRouteSummary(),
        const SizedBox(height: 10),

        // ── EXPANDED VEHICLE DETAILS — ABOVE CARDS ──
        AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          child: widget.selectedVehicle != null
              ? _buildCompactExpandedDetails(widget.selectedVehicle!)
              : const SizedBox.shrink(),
        ),

        const SizedBox(height: 10),

        // ── HORIZONTAL VEHICLE CARDS ──
        SizedBox(
          height: 120,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            itemCount: vehicles.length, // <-- FIX: Use localized list length
            itemBuilder: (context, index) {
              final vehicle = vehicles[index]; // <-- FIX: Use localized list
              final isSelected = widget.selectedVehicle?.id == vehicle.id;
              return _buildCompactHorizontalCard(
                vehicle: vehicle,
                isSelected: isSelected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  widget.onVehicleSelected(
                    isSelected ? null : vehicle,
                  );
                },
              );
            },
          ),
        ),

        const SizedBox(height: 10),

        // Continue button
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child: widget.selectedVehicle != null
              ? _buildContinueButton(
                  'Continue to Fragility',
                  () => _goToStep(BookingStep.fragility),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  // ── Compact Expanded Details (above cards) ──
  Widget _buildCompactExpandedDetails(Vehicle vehicle) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.fleetGreen.withOpacity(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.fleetGreen.withOpacity(0.2),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header row: icon + name + capacity + price
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.fleetGreen.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  vehicle.icon,
                  color: AppColors.fleetGreen,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vehicle.name,
                      style: AppTypography.labelLg.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${vehicle.type} • ${vehicle.capacity}',
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.deepNavy,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${vehicle.minPrice ~/ 1000}k-${vehicle.maxPrice ~/ 1000}k',
                  style: AppTypography.labelMd.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1, color: Color(0xFFE5EEFF)),
          const SizedBox(height: 8),
          // Best for
          Text(
            vehicle.bestFor,
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurface,
              height: 1.4,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 8),
          // Suitable items — single row, scrollable if overflow
          SizedBox(
            height: 28,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: vehicle.suitableItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.outlineVariant.withOpacity(0.3),
                    ),
                  ),
                  child: Text(
                    vehicle.suitableItems[index],
                    style: AppTypography.labelMd.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

    // ── Compact Horizontal Vehicle Card ──
  Widget _buildCompactHorizontalCard({
    required Vehicle vehicle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        width: 96,
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.fleetGreen.withOpacity(0.08)
              : AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? AppColors.fleetGreen
                : AppColors.outlineVariant.withOpacity(0.25),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppColors.fleetGreen.withOpacity(0.12),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.02),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isSelected
                    ? AppColors.fleetGreen.withOpacity(0.12)
                    : AppColors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                vehicle.icon,
                color: isSelected ? AppColors.fleetGreen : AppColors.deepNavy,
                size: 18,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              vehicle.name,
              style: AppTypography.labelLg.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 1),
            Text(
              vehicle.type,
              style: AppTypography.labelMd.copyWith(
                fontSize: 9,
                color: AppColors.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: isSelected ? 16 : 0,
              height: isSelected ? 16 : 0,
              decoration: const BoxDecoration(
                color: AppColors.fleetGreen,
                shape: BoxShape.circle,
              ),
              child: isSelected
                  ? const Icon(
                      LucideIcons.check,
                      color: Colors.white,
                      size: 10,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // ── Compact Route Summary ──
  Widget _buildCompactRouteSummary() {
    final distance = widget.pickup != null && widget.delivery != null
        ? calculateDistanceKm(widget.pickup!.latLng, widget.delivery!.latLng)
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.deepNavy.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.deepNavy.withOpacity(0.08),
        ),
      ),
      child: Row(
        children: [
          // Route dots
          Container(
            margin: const EdgeInsets.only(right: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    color: AppColors.fleetGreen,
                    shape: BoxShape.circle,
                  ),
                ),
                Container(
                  width: 1.5,
                  height: 18,
                  color: AppColors.outlineVariant.withOpacity(0.3),
                ),
                Container(
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    color: AppColors.navOrange,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.pickup?.name ?? 'Pickup',
                  style: AppTypography.labelLg.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Container(
                  height: 1,
                  color: AppColors.outlineVariant.withOpacity(0.2),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.delivery?.name ?? 'Delivery',
                  style: AppTypography.labelLg.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.deepNavy,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  distance.toStringAsFixed(1),
                  style: AppTypography.labelLg.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
                Text(
                  'km',
                  style: AppTypography.labelMd.copyWith(
                    color: Colors.white.withOpacity(0.7),
                    fontSize: 9,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // FRAGILITY STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildFragilityStep() {
    final currentLevel = widget.fragilityLevel ?? 0;
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l.t('booking.fragilityTitle'),
              style: AppTypography.headlineMd.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            GestureDetector(
              onTap: () => _goToStep(BookingStep.vehicle),
              child: Text(
                'Back',
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.fleetGreen,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          l.t('booking.fragilitySubtitle'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: _fragilityColor(currentLevel),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: _fragilityColor(currentLevel).withOpacity(0.3),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Center(
              child: Text(
                '$currentLevel',
                style: AppTypography.headlineXl.copyWith(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            _fragilityLabel(currentLevel),
            style: AppTypography.labelLg.copyWith(
              color: AppColors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(height: 16),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: _fragilityColor(currentLevel),
            inactiveTrackColor: AppColors.outlineVariant.withOpacity(0.3),
            thumbColor: _fragilityColor(currentLevel),
            overlayColor: _fragilityColor(currentLevel).withOpacity(0.2),
            trackHeight: 5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
          ),
          child: Slider(
            value: currentLevel.toDouble(),
            min: 0,
            max: 10,
            divisions: 10,
            onChanged: (value) {
              HapticFeedback.lightImpact();
              widget.onFragilitySelected(value.toInt());
            },
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Very sturdy',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.outline,
                fontSize: 11,
              ),
            ),
            Text(
              'Extremely fragile',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.outline,
                fontSize: 11,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (currentLevel > 0)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _fragilityColor(currentLevel).withOpacity(0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _fragilityColor(currentLevel).withOpacity(0.2),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  LucideIcons.alertTriangle,
                  size: 18,
                  color: _fragilityColor(currentLevel),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fragility surcharge',
                        style: AppTypography.labelMd.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        '+${(currentLevel * 5)}% added to base price',
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '+${(currentLevel * 5)}%',
                  style: AppTypography.labelLg.copyWith(
                    color: _fragilityColor(currentLevel),
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        _buildContinueButton(
          'Continue to Pricing',
          () => _goToStep(BookingStep.pricing),
        ),
      ],
    );
  }

  Color _fragilityColor(int level) {
    if (level <= 2) return AppColors.fleetGreen;
    if (level <= 5) return const Color(0xFFF59E0B);
    if (level <= 8) return AppColors.navOrange;
    return const Color(0xFFEF4444);
  }

  String _fragilityLabel(int level) {
    if (level == 0) return 'No special handling needed';
    if (level <= 2) return 'Low fragility — standard care';
    if (level <= 5) return 'Moderate — handle with care';
    if (level <= 8) return 'High — extra padding required';
    return 'Extreme — specialized transport';
  }

  // ═══════════════════════════════════════════════════════════
  // PRICING STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildPricingStep() {
    final price = widget.calculatedPrice ?? 0.0;
    final distance = widget.pickup != null && widget.delivery != null
        ? calculateDistanceKm(widget.pickup!.latLng, widget.delivery!.latLng)
        : 0.0;
    final basePrice = (widget.selectedVehicle?.minPrice ?? 0).toDouble();
    final distancePrice = (distance * 1500.0).round().toDouble();
    final fragilityLevel = widget.fragilityLevel ?? 0;
    final fragilitySurcharge = fragilityLevel > 0
        ? (basePrice + distancePrice) * (fragilityLevel * 0.05)
        : 0.0;
    final total = max(basePrice + distancePrice + fragilitySurcharge, price);
    final l = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                l.t('booking.confirmBooking'),
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            GestureDetector(
              onTap: () => _goToStep(BookingStep.fragility),
              child: Text(
                'Back',
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.fleetGreen,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          l.t('booking.reviewDetails'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 16),
        _buildPriceCard(total, distance),
        const SizedBox(height: 16),
        _buildPriceBreakdown(basePrice, distancePrice, fragilitySurcharge, total),
        const SizedBox(height: 16),
        if (widget.selectedVehicle != null)
          _buildCompactVehicleSummary(widget.selectedVehicle!),
        const SizedBox(height: 20),
        _buildConfirmButton(total),
      ],
    );
  }

  Widget _buildPriceCard(double total, double distance) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.deepNavy, AppColors.primaryContainer],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.deepNavy.withOpacity(0.25),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Text(
            l.t('booking.estimatedPrice'),
            style: AppTypography.bodyMd.copyWith(
              color: Colors.white.withOpacity(0.7),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 6),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0.0, end: total),
            duration: const Duration(milliseconds: 800),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) {
              return Text(
                CurrencyFormatter.formatFCFA(value),
                style: AppTypography.headlineXl.copyWith(
                  color: Colors.white,
                  fontSize: 28,
                ),
              );
            },
          ),
          const SizedBox(height: 2),
          Text(
            '${distance.toStringAsFixed(1)} km • ${widget.selectedVehicle?.name ?? ''}',
            style: AppTypography.bodySm.copyWith(
              color: Colors.white.withOpacity(0.6),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriceBreakdown(
      double basePrice, double distancePrice, double fragilitySurcharge, double total) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.outlineVariant.withOpacity(0.3),
        ),
      ),
      child: Column(
        children: [
          _buildBreakdownRow(l.t('booking.baseFare'), basePrice),
          const SizedBox(height: 8),
          _buildBreakdownRow(
            l.t('booking.distanceKm', {'km': '${(distancePrice / 1500).round()}'}),
            distancePrice,
          ),
          if (fragilitySurcharge > 0) ...[
            const SizedBox(height: 8),
            _buildBreakdownRow(
              '${l.t('booking.fragilitySurcharge')} (${widget.fragilityLevel ?? 0}/10)',
              fragilitySurcharge,
            ),
          ],
          const SizedBox(height: 8),
          _buildBreakdownRow(l.t('booking.serviceFee'), total * 0.05),
          const Divider(height: 16, color: Color(0xFFE5EEFF)),
          _buildBreakdownRow(l.t('common.total'), total, isTotal: true),
        ],
      ),
    );
  }

  Widget _buildBreakdownRow(String label, double amount,
      {bool isTotal = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: isTotal
                ? AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  )
                : AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                    fontSize: 12,
                  ),
            softWrap: true,
            overflow: TextOverflow.visible,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          CurrencyFormatter.formatFCFA(amount),
          style: isTotal
              ? AppTypography.headlineMd.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.deepNavy,
                )
              : AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
        ),
      ],
    );
  }

  Widget _buildCompactVehicleSummary(Vehicle vehicle) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.fleetGreen.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.fleetGreen.withOpacity(0.2),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.fleetGreen.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              vehicle.icon,
              color: AppColors.fleetGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vehicle.name,
                  style: AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '${vehicle.type} • ${vehicle.capacity}',
                  style: AppTypography.bodySm.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmButton(double total) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.mediumImpact();
        widget.onConfirmBooking();
      },
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: AppColors.fleetGreen,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: AppColors.fleetGreen.withOpacity(0.35),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                LucideIcons.checkCircle,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                'Confirm — ${CurrencyFormatter.formatFCFA(total)}',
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
    );
  }

  // ═══════════════════════════════════════════════════════════
  // DRIVER STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverStep() {
    final driver = widget.assignedDriver;
    final l = AppLocalizations.of(context);
    if (driver == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.fleetGreen.withOpacity(0.12),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppColors.fleetGreen,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  l.t('booking.driverAssigned'),
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.fleetGreen,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: AppColors.outlineVariant.withOpacity(0.3),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withOpacity(0.04),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Stack(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.surfaceContainerHigh,
                          border: Border.all(
                            color: AppColors.fleetGreen,
                            width: 2.5,
                          ),
                        ),
                        child: const Icon(
                          LucideIcons.user,
                          size: 28,
                          color: AppColors.outline,
                        ),
                      ),
                      if (driver.isVerified)
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.fleetGreen,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const Icon(
                              LucideIcons.check,
                              color: Colors.white,
                              size: 10,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          driver.name,
                          style: AppTypography.headlineMd.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            const Icon(
                              LucideIcons.star,
                              size: 12,
                              color: Color(0xFFFFB800),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '${driver.rating}',
                              style: AppTypography.labelLg.copyWith(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              ' • ${driver.trips} trips',
                              style: AppTypography.bodySm.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.fleetGreen.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            driver.vehicleType,
                            style: AppTypography.labelMd.copyWith(
                              color: AppColors.fleetGreen,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFFE5EEFF)),
              const SizedBox(height: 12),
              Row(
                children: [
                  _buildDriverMeta(
                    icon: LucideIcons.clock,
                    label: driver.eta,
                    color: AppColors.navOrange,
                  ),
                  const SizedBox(width: 10),
                  _buildDriverMeta(
                    icon: LucideIcons.mapPin,
                    label: '${driver.distanceKm} ${l.t('common.km')} ${l.t('booking.driverDistance')}',
                    color: AppColors.deepNavy,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        widget.onReset();
                      },
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: AppColors.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.outlineVariant.withOpacity(0.4),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            l.t('booking.cancelBooking'),
                            style: AppTypography.labelLg.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: GestureDetector(
                      onTap: () => _makePhoneCall('+237699123456'),
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: AppColors.fleetGreen,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.fleetGreen.withOpacity(0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                LucideIcons.phone,
                                color: Colors.white,
                                size: 16,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l.t('booking.callDriver'),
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
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDriverMeta({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: AppTypography.labelMd.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _makePhoneCall(String phoneNumber) async {
    HapticFeedback.mediumImpact();
    final Uri launchUri = Uri(scheme: 'tel', path: phoneNumber);
    if (await canLaunchUrl(launchUri)) {
      await launchUrl(launchUri);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Could not launch phone call'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // SHARED WIDGETS
  // ═══════════════════════════════════════════════════════════
  Widget _buildContinueButton(String text, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: AppColors.deepNavy,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: AppColors.deepNavy.withOpacity(0.25),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                text,
                style: AppTypography.labelLg.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                LucideIcons.arrowRight,
                color: Colors.white,
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}