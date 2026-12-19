// lib/screens/rental/rental_catalogue_screen.dart
// Car rental catalogue – real data from TVS (vehicules-disponibles + categories).

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/navigation/app_router.dart';
import '../../core/services/rental_api_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/main_layout.dart';
import '../../core/services/user_session_service.dart';
import 'models/rental_models.dart';
import 'rental_detail_screen.dart';
import 'my_rentals_screen.dart';

class RentalCatalogueScreen extends StatefulWidget {
  const RentalCatalogueScreen({super.key});

  @override
  State<RentalCatalogueScreen> createState() => _RentalCatalogueScreenState();
}

class _RentalCatalogueScreenState extends State<RentalCatalogueScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  // Real data
  List<RentalCar> _allCars = [];
  List<RentalCategory> _categories = [];
  int? _selectedCategoryId; // null = All

  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Load categories + available vehicles in parallel
      final results = await Future.wait([
        RentalApiService.getCategories(),
        RentalApiService.getAvailableVehicles(),
      ]);

      if (!mounted) return;

      setState(() {
        _categories = results[0] as List<RentalCategory>;
        _allCars = results[1] as List<RentalCar>;
        _isLoading = false;
      });
      print(
        '[RentalCatalogue] Loaded ${_categories.length} categories, '
        '${_allCars.length} vehicles',
      );
    } catch (e) {
      print('[RentalCatalogue] Load error: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  List<RentalCar> get _filteredCars {
    return _allCars.where((c) {
      // Category filter
      if (_selectedCategoryId != null) {
        final catId = c.categorieId ?? c.categorie?.id;
        if (catId != _selectedCategoryId) return false;
      }
      // Search
      if (_query.trim().isNotEmpty) {
        final q = _query.toLowerCase();
        final haystack =
            '${c.name} ${c.brand} ${c.model} ${c.categoryName} ${c.immatriculation ?? ''}'
                .toLowerCase();
        if (!haystack.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  void _clearFilters() {
    setState(() {
      _query = '';
      _searchController.clear();
      _selectedCategoryId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cars = _filteredCars;

    return MainLayout(
      backgroundColor: AppColors.surface,
      currentRoute: AppRoutes.rental,
      title: l.t('rental.title'),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                l.t('rental.subtitle'),
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Search bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.outlineVariant.withOpacity(0.5),
                        ),
                      ),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        style: AppTypography.bodyMd,
                        decoration: InputDecoration(
                          hintText: l.t('rental.searchHint'),
                          hintStyle: AppTypography.bodyMd.copyWith(
                            color: AppColors.outline,
                          ),
                          prefixIcon: const Icon(
                            LucideIcons.search,
                            size: 20,
                            color: AppColors.outline,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 14,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: _isLoading ? null : _loadData,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.deepNavy,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child:
                          _isLoading
                              ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                              : const Icon(
                                LucideIcons.compass,
                                color: Colors.white,
                                size: 20,
                              ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            // Category chips (from API)
            SizedBox(
              height: 40,
              child:
                  _isLoading && _categories.isEmpty
                      ? const SizedBox.shrink()
                      : ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        children: [
                          _CategoryChip(
                            label: l.t('rental.all'),
                            selected: _selectedCategoryId == null,
                            onTap:
                                () =>
                                    setState(() => _selectedCategoryId = null),
                          ),
                          ..._categories.map(
                            (cat) => _CategoryChip(
                              label: cat.nom,
                              selected: _selectedCategoryId == cat.id,
                              onTap:
                                  () => setState(() {
                                    _selectedCategoryId =
                                        _selectedCategoryId == cat.id
                                            ? null
                                            : cat.id;
                                  }),
                            ),
                          ),
                        ],
                      ),
            ),
            const SizedBox(height: 12),
            // Results header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text(
                    l.t('rental.availableCars', {'count': '${cars.length}'}),
                    style: AppTypography.labelLg.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (_selectedCategoryId != null || _query.isNotEmpty)
                    GestureDetector(
                      onTap: _clearFilters,
                      child: Text(
                        l.t('rental.clearFilters'),
                        style: AppTypography.labelMd.copyWith(
                          color: AppColors.fleetGreen,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: _buildBody(l, cars)),
          ],
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(LucideIcons.clipboard_list),
          color: AppColors.onSurface,
          tooltip: 'Mes locations',
          onPressed: () {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const MyRentalsScreen()));
          },
        ),
      ],
    );
  }

  Widget _buildBody(AppLocalizations l, List<RentalCar> cars) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.fleetGreen),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.wifi,
                size: 48,
                color: AppColors.outline.withOpacity(0.6),
              ),
              const SizedBox(height: 12),
              Text(
                l.t('common.error'),
                style: AppTypography.headlineMd.copyWith(fontSize: 18),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextButton.icon(
                onPressed: _loadData,
                icon: const Icon(LucideIcons.compass, size: 18),
                label: Text(l.t('common.retry')),
              ),
            ],
          ),
        ),
      );
    }

    if (cars.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.car,
              size: 48,
              color: AppColors.outline.withOpacity(0.5),
            ),
            const SizedBox(height: 12),
            Text(
              l.t('common.noResults'),
              style: AppTypography.bodyMd.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      color: AppColors.fleetGreen,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        itemCount: cars.length,
        itemBuilder: (context, index) {
          final car = cars[index];
          return _CarCard(
            car: car,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => RentalDetailScreen(car: car)),
              );
            },
          );
        },
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color:
                selected
                    ? AppColors.fleetGreen
                    : AppColors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color:
                  selected
                      ? AppColors.fleetGreen
                      : AppColors.outlineVariant.withOpacity(0.6),
            ),
          ),
          child: Text(
            label,
            style: AppTypography.labelMd.copyWith(
              color: selected ? Colors.white : AppColors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _CarCard extends StatelessWidget {
  final RentalCar car;
  final VoidCallback onTap;

  const _CarCard({required this.car, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final imageUrl = RentalApiService.photoUrl(car.primaryPhotoFilename());

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.outlineVariant.withOpacity(0.35)),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 110,
                height: 80,
                color: AppColors.surfaceContainer,
                child:
                    imageUrl.isNotEmpty
                        ? Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          width: 110,
                          height: 80,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return const Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.fleetGreen,
                                ),
                              ),
                            );
                          },
                          errorBuilder: (_, __, ___) => _placeholder(),
                        )
                        : _placeholder(),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    car.name,
                    style: AppTypography.labelLg.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  if (car.categoryName.isNotEmpty)
                    Text(
                      car.categoryName,
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    '${CurrencyFormatter.formatCompact(car.pricePerDay)} / ${l.t('rental.perDay')}',
                    style: AppTypography.labelLg.copyWith(
                      color: AppColors.deepNavy,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.fleetGreen,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        l.t('rental.rentNow'),
                        style: AppTypography.labelMd.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    return const Center(
      child: Icon(LucideIcons.car, size: 36, color: AppColors.outline),
    );
  }
}
