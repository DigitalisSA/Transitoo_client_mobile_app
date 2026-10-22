// lib/screens/rental/rental_detail_screen.dart
// Vehicle detail – real photos, availability check, real daily price.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/services/rental_api_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import 'models/rental_models.dart';
import 'rental_booking_screen.dart';

class RentalDetailScreen extends StatefulWidget {
  final RentalCar car;

  const RentalDetailScreen({super.key, required this.car});

  @override
  State<RentalDetailScreen> createState() => _RentalDetailScreenState();
}

class _RentalDetailScreenState extends State<RentalDetailScreen> {
  late final PageController _pageController;
  late List<String> _images;
  int _currentPage = 0;
  Timer? _autoPlayTimer;
  bool _userInteracting = false;

  RentalCar? _detail; // enriched from GET /vehicules/{id}
  RentalDisponibilite? _disponibilite;
  bool _isLoadingDetail = true;
  String? _detailError;

  static const Duration _autoPlayInterval = Duration(seconds: 4);

  RentalCar get _car => _detail ?? widget.car;

  @override
  void initState() {
    super.initState();
    _images = _buildImageUrls(widget.car);
    _pageController = PageController();
    if (_images.length > 1) _startAutoPlay();
    _loadDetailAndAvailability();
  }

  List<String> _buildImageUrls(RentalCar car) {
    return car.photoFilenames
        .map(RentalApiService.photoUrl)
        .where((u) => u.isNotEmpty)
        .toList();
  }

  Future<void> _loadDetailAndAvailability() async {
    setState(() {
      _isLoadingDetail = true;
      _detailError = null;
    });

    // Both calls resolve to null on failure (never throw), so
    // Future.wait is safe and the screen always keeps the list data.
    final results = await Future.wait<Object?>([
      RentalApiService.getVehicleDetails(
        widget.car.id,
      ), // null if 403 (CLIENT role)
      RentalApiService.getDisponibilite(widget.car.id),
    ]);

    if (!mounted) return;

    final detail = results[0] as RentalCar?;
    final dispo = results[1] as RentalDisponibilite?;

    setState(() {
      if (detail != null) {
        _detail = detail;
        _images = _buildImageUrls(detail);
      }
      _disponibilite = dispo;
      _isLoadingDetail = false;
      // Only surface an error if we couldn't refresh anything at all.
      _detailError =
          (detail == null && dispo == null)
              ? 'Could not refresh vehicle info – showing basic details.'
              : null;
    });

    if (_images.length > 1) _startAutoPlay();
    print(
      '[RentalDetail] Vehicle ${widget.car.id} '
      '(detail=${detail != null}, dispo=${dispo != null}, '
      'available=$_canRent)',
    );
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    _autoPlayTimer = Timer.periodic(_autoPlayInterval, (_) {
      if (!mounted || _userInteracting || _images.isEmpty) return;
      final next = (_currentPage + 1) % _images.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  void _onPageChanged(int index) => setState(() => _currentPage = index);

  void _onUserSwipeStart() {
    _userInteracting = true;
    _autoPlayTimer?.cancel();
  }

  void _onUserSwipeEnd() {
    _userInteracting = false;
    if (_images.length > 1) _startAutoPlay();
  }

  void _goToPage(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  bool get _canRent {
    if (_disponibilite != null) return _disponibilite!.isAvailable;
    return _car.isAvailable;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final car = _car;

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(LucideIcons.arrow_left),
                    color: AppColors.onSurface,
                  ),
                  const Spacer(),
                  if (_isLoadingDetail)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.fleetGreen,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      car.name,
                      style: AppTypography.headlineMd.copyWith(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (car.annee != null || car.categoryName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (car.annee != null) '${car.annee}',
                          if (car.categoryName.isNotEmpty) car.categoryName,
                          if (car.couleur != null && car.couleur!.isNotEmpty)
                            car.couleur!,
                        ].join(' · '),
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),

                    // Availability badge
                    if (_disponibilite != null) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color:
                              _canRent
                                  ? AppColors.fleetGreen.withOpacity(0.12)
                                  : AppColors.error.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _canRent ? l.t('common.active') : l.t('common.busy'),
                          style: AppTypography.labelMd.copyWith(
                            color:
                                _canRent
                                    ? AppColors.fleetGreen
                                    : AppColors.error,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    // Slideshow
                    _ImageSlideshow(
                      images: _images,
                      pageController: _pageController,
                      currentPage: _currentPage,
                      onPageChanged: _onPageChanged,
                      onSwipeStart: _onUserSwipeStart,
                      onSwipeEnd: _onUserSwipeEnd,
                      onDotTap: _goToPage,
                    ),

                    const SizedBox(height: 24),
                    Text(
                      l.t('rental.overview'),
                      style: AppTypography.headlineMd.copyWith(fontSize: 18),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      car.description?.isNotEmpty == true
                          ? car.description!
                          : (car.generation != null
                              ? '${car.marque} ${car.modele} ${car.generation}'
                              : '${car.marque} ${car.modele}'),
                      style: AppTypography.bodyMd.copyWith(
                        color: AppColors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.outlineVariant.withOpacity(0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          if (car.seats != null && car.seats! > 0)
                            _SpecItem(
                              icon: LucideIcons.users,
                              label: '${car.seats} ${l.t('rental.seats')}',
                            ),
                          if (car.fuelType.isNotEmpty)
                            _SpecItem(
                              icon: LucideIcons.zap,
                              label: car.fuelType,
                            ),
                          if (car.transmissionLabel.isNotEmpty)
                            _SpecItem(
                              icon: LucideIcons.settings_2,
                              label: car.transmissionLabel,
                            ),
                          if (car.capaciteCharge != null)
                            _SpecItem(
                              icon: LucideIcons.package,
                              label:
                                  '${car.capaciteCharge!.toStringAsFixed(0)} kg',
                            ),
                          if (car.immatriculation != null &&
                              car.immatriculation!.isNotEmpty)
                            _SpecItem(
                              icon: LucideIcons.hash,
                              label: car.immatriculation!,
                            ),
                        ],
                      ),
                    ),

                    if (_detailError != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _detailError!,
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.error,
                        ),
                      ),
                    ],

                    const SizedBox(height: 80),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 12,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          CurrencyFormatter.formatCompact(car.pricePerDay),
                          style: AppTypography.headlineMd.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppColors.deepNavy,
                          ),
                        ),
                        Text(
                          '/ ${l.t('rental.perDay')}',
                          style: AppTypography.bodySm.copyWith(
                            color: AppColors.outline,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          onPressed:
                              _canRent
                                  ? () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder:
                                            (_) =>
                                                RentalBookingScreen(car: car),
                                      ),
                                    );
                                  }
                                  : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.fleetGreen,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: AppColors.fleetGreen
                                .withOpacity(0.4),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: Text(
                            _canRent
                                ? l.t('rental.rentNow')
                                : l.t('common.busy'),
                            style: AppTypography.labelLg.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpecItem extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SpecItem({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Flexible(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: AppColors.deepNavy),
          const SizedBox(height: 6),
          Text(
            label,
            style: AppTypography.labelMd.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w600,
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
}

class _ImageSlideshow extends StatelessWidget {
  final List<String> images;
  final PageController pageController;
  final int currentPage;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onSwipeStart;
  final VoidCallback onSwipeEnd;
  final ValueChanged<int> onDotTap;

  const _ImageSlideshow({
    required this.images,
    required this.pageController,
    required this.currentPage,
    required this.onPageChanged,
    required this.onSwipeStart,
    required this.onSwipeEnd,
    required this.onDotTap,
  });

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) {
      return Container(
        height: 220,
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Center(
          child: Icon(LucideIcons.car, size: 64, color: AppColors.outline),
        ),
      );
    }

    return Column(
      children: [
        Container(
          height: 220,
          decoration: BoxDecoration(
            color: AppColors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withOpacity(0.06),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  onSwipeStart();
                } else if (notification is ScrollEndNotification) {
                  onSwipeEnd();
                }
                return false;
              },
              child: PageView.builder(
                controller: pageController,
                itemCount: images.length,
                onPageChanged: onPageChanged,
                itemBuilder: (context, index) {
                  return Image.network(
                    images[index],
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: 220,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppColors.fleetGreen,
                        ),
                      );
                    },
                    errorBuilder:
                        (_, __, ___) => const Center(
                          child: Icon(
                            LucideIcons.car,
                            size: 64,
                            color: AppColors.outline,
                          ),
                        ),
                  );
                },
              ),
            ),
          ),
        ),
        if (images.length > 1) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ...List.generate(images.length, (i) {
                final active = i == currentPage;
                return GestureDetector(
                  onTap: () => onDotTap(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: active ? 18 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color:
                          active
                              ? AppColors.fleetGreen
                              : AppColors.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                );
              }),
              const SizedBox(width: 12),
              Text(
                '${currentPage + 1}/${images.length}',
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
