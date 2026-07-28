// // lib/screens/home/booking_sheet.dart
// // Draggable bottom sheet with step-by-step booking flow.
// // Updated: real API categories, order creation, price acceptance.

// import 'dart:math' show max;
// import 'package:flutter/material.dart';
// import 'package:flutter/services.dart';
// import 'package:google_maps_flutter/google_maps_flutter.dart';
// import 'package:lucide_icons/lucide_icons.dart';
// import 'package:url_launcher/url_launcher.dart';
// import 'package:geolocator/geolocator.dart';
// import '../../core/localization/app_localizations.dart';
// import '../../core/services/booking_api_service.dart';
// import '../../core/theme/app_colors.dart';
// import '../../core/theme/app_typography.dart';
// import '../../core/utils/currency_formatter.dart';
// import '../../core/utils/location_utils.dart';
// import '../../core/widgets/location_autocomplete_field.dart';
// import '../booking/models/booking_models.dart';

// enum BookingStep { welcome, locations, vehicle, fragility, pricing, driver }

// class BookingSheet extends StatefulWidget {
//   final LocationPlace? pickup;
//   final LocationPlace? delivery;
//   final List<LatLng>? routePoints;
//   final VehicleCategory? selectedCategory;
//   final ApiVehicle? selectedApiVehicle;
//   final int? fragilityLevel;
//   final OrderResponse? orderResponse;
//   final ValueChanged<LocationPlace?> onPickupChanged;
//   final ValueChanged<LocationPlace?> onDeliveryChanged;
//   final ValueChanged<VehicleCategory?> onCategorySelected;
//   final ValueChanged<ApiVehicle?> onApiVehicleSelected;
//   final ValueChanged<int?> onFragilitySelected;
//   final ValueChanged<OrderResponse?> onOrderResponse;
//   final VoidCallback onConfirmBooking;
//   final VoidCallback onReset;
//   final VoidCallback? onUseCurrentLocation;
//   final String googleApiKey;

//   const BookingSheet({
//     super.key,
//     this.pickup,
//     this.delivery,
//     this.routePoints,
//     this.selectedCategory,
//     this.selectedApiVehicle,
//     this.fragilityLevel,
//     this.orderResponse,
//     required this.onPickupChanged,
//     required this.onDeliveryChanged,
//     required this.onCategorySelected,
//     required this.onApiVehicleSelected,
//     required this.onFragilitySelected,
//     required this.onOrderResponse,
//     required this.onConfirmBooking,
//     required this.onReset,
//     this.onUseCurrentLocation,
//     required this.googleApiKey,
//   });

//   @override
//   State<BookingSheet> createState() => _BookingSheetState();
// }

// class _BookingSheetState extends State<BookingSheet> {
//   BookingStep _uiStep = BookingStep.welcome;
//   final DraggableScrollableController _sheetController =
//       DraggableScrollableController();

//   // API state
//   List<VehicleCategory> _categories = [];
//   bool _categoriesLoading = false;
//   String? _categoriesError;
//   String? _authToken;
//   bool _orderLoading = false;
//   bool _acceptPriceLoading = false;
//   bool _termsAccepted = false;

//   // ← ADDED: prevent infinite didUpdateWidget loops
//   bool _isUpdatingFromProps = false;
//   int _propsHash = 0;

//   @override
//   void initState() {
//     super.initState();
//     _syncStepFromProps();
//     _loadAuthToken();
//     WidgetsBinding.instance.addPostFrameCallback((_) {
//       _animateSheetTo(0.50);
//     });
//   }

//   Future<void> _loadAuthToken() async {
//     _authToken = await BookingApiService.getToken();
//   }

//   // ← CHANGED: compute a hash of the props that affect step state
//   int _computePropsHash() {
//     return Object.hash(
//       widget.orderResponse?.id,
//       widget.pickup?.id,
//       widget.delivery?.id,
//       widget.selectedCategory?.id,
//       widget.fragilityLevel,
//     );
//   }

//   @override
//   void didUpdateWidget(covariant BookingSheet oldWidget) {
//     super.didUpdateWidget(oldWidget);

//     // ← CHANGED: guard against re-entrant updates
//     if (_isUpdatingFromProps) return;

//     final newHash = _computePropsHash();
//     if (newHash == _propsHash) return; // nothing meaningful changed
//     _propsHash = newHash;

//     // Only transition to pricing when orderResponse appears for the first time
//     if (widget.orderResponse != null && oldWidget.orderResponse == null) {
//       if (_uiStep.index < BookingStep.pricing.index) {
//         _isUpdatingFromProps = true;
//         setState(() => _uiStep = BookingStep.pricing);
//         _isUpdatingFromProps = false;
//       }
//     }

//     // Only reset to welcome when ALL booking data is cleared (not on every rebuild)
//     final allCleared =
//         widget.pickup == null &&
//         widget.delivery == null &&
//         widget.selectedCategory == null &&
//         widget.fragilityLevel == null &&
//         widget.orderResponse == null;

//     final wasAllCleared =
//         oldWidget.pickup == null &&
//         oldWidget.delivery == null &&
//         oldWidget.selectedCategory == null &&
//         oldWidget.fragilityLevel == null &&
//         oldWidget.orderResponse == null;

//     if (allCleared && !wasAllCleared && _uiStep != BookingStep.welcome) {
//       _isUpdatingFromProps = true;
//       setState(() => _uiStep = BookingStep.welcome);
//       _isUpdatingFromProps = false;
//     }
//   }

//   void _syncStepFromProps() {
//     _propsHash = _computePropsHash();
//     if (widget.orderResponse != null) {
//       _uiStep = BookingStep.pricing;
//     }
//   }

//   void _goToStep(BookingStep step) {
//     setState(() => _uiStep = step);
//     switch (step) {
//       case BookingStep.welcome:
//         _animateSheetTo(0.50);
//         break;
//       case BookingStep.locations:
//         _animateSheetTo(0.50);
//         break;
//       case BookingStep.vehicle:
//         _animateSheetTo(0.55);
//         _fetchCategoriesIfNeeded();
//         break;
//       case BookingStep.fragility:
//         _animateSheetTo(0.50);
//         break;
//       case BookingStep.pricing:
//         _animateSheetTo(0.55);
//         break;
//       case BookingStep.driver:
//         _animateSheetTo(0.40);
//         break;
//     }
//   }

//   void _animateSheetTo(double size) {
//     _sheetController.animateTo(
//       size,
//       duration: const Duration(milliseconds: 300),
//       curve: Curves.easeInOut,
//     );
//   }

//   double _getMinChildSize() {
//     switch (_uiStep) {
//       case BookingStep.welcome:
//         return 0.50;
//       case BookingStep.locations:
//         return 0.50;
//       case BookingStep.vehicle:
//         return 0.55;
//       case BookingStep.fragility:
//         return 0.50;
//       case BookingStep.pricing:
//         return 0.55;
//       case BookingStep.driver:
//         return 0.40;
//     }
//   }

//   double _getMaxChildSize() => 0.95;

//   Future<void> _fetchCategoriesIfNeeded() async {
//     if (_categories.isNotEmpty || _categoriesLoading) return;
//     setState(() {
//       _categoriesLoading = true;
//       _categoriesError = null;
//     });
//     try {
//       final list = await BookingApiService.getVehicleCategories();
//       if (mounted) {
//         setState(() {
//           _categories = list;
//           _categoriesLoading = false;
//         });
//       }
//     } catch (e) {
//       print('[BookingSheet] Error fetching categories: $e');
//       if (mounted) {
//         setState(() {
//           _categoriesError = e.toString();
//           _categoriesLoading = false;
//         });
//       }
//     }
//   }

//   Future<void> _createOrderAndProceed() async {
//     if (widget.pickup == null ||
//         widget.delivery == null ||
//         widget.selectedCategory == null)
//       return;
//     setState(() => _orderLoading = true);
//     try {
//       final order = await BookingApiService.createOrder(
//         pickupLat: widget.pickup!.latLng.latitude,
//         pickupLng: widget.pickup!.latLng.longitude,
//         dropoffLat: widget.delivery!.latLng.latitude,
//         dropoffLng: widget.delivery!.latLng.longitude,
//         vehicleTypeId: widget.selectedCategory!.id,
//         fragility: widget.fragilityLevel ?? 0,
//       );
//       widget.onOrderResponse(order);
//       if (mounted) {
//         setState(() => _orderLoading = false);
//         _goToStep(BookingStep.pricing);
//       }
//     } on BookingApiException catch (e) {
//       print(
//         '[BookingSheet] BookingApiException: ${e.userMessage} (status: ${e.statusCode}, raw: ${e.rawError})',
//       );
//       if (mounted) {
//         setState(() => _orderLoading = false);
//         ScaffoldMessenger.of(context).showSnackBar(
//           SnackBar(
//             content: Row(
//               children: [
//                 const Icon(
//                   LucideIcons.alertCircle,
//                   color: Colors.white,
//                   size: 18,
//                 ),
//                 const SizedBox(width: 10),
//                 Expanded(
//                   child: Text(
//                     e.userMessage,
//                     style: AppTypography.bodyMd.copyWith(
//                       color: Colors.white,
//                       fontSize: 13,
//                     ),
//                   ),
//                 ),
//               ],
//             ),
//             backgroundColor: AppColors.error,
//             behavior: SnackBarBehavior.floating,
//             shape: RoundedRectangleBorder(
//               borderRadius: BorderRadius.circular(14),
//             ),
//             margin: const EdgeInsets.all(16),
//             duration: const Duration(seconds: 4),
//             action: SnackBarAction(
//               label: 'Retry',
//               textColor: Colors.white,
//               onPressed: _createOrderAndProceed,
//             ),
//           ),
//         );
//       }
//     } catch (e) {
//       print('[BookingSheet] Unexpected error: $e');
//       if (mounted) {
//         setState(() => _orderLoading = false);
//         ScaffoldMessenger.of(context).showSnackBar(
//           SnackBar(
//             content: Row(
//               children: [
//                 const Icon(LucideIcons.wifi, color: Colors.white, size: 18),
//                 const SizedBox(width: 10),
//                 const Expanded(
//                   child: Text(
//                     'An unexpected error occurred. Please try again.',
//                     style: TextStyle(fontSize: 13),
//                   ),
//                 ),
//               ],
//             ),
//             backgroundColor: AppColors.error,
//             behavior: SnackBarBehavior.floating,
//             shape: RoundedRectangleBorder(
//               borderRadius: BorderRadius.circular(14),
//             ),
//             margin: const EdgeInsets.all(16),
//             duration: const Duration(seconds: 4),
//             action: SnackBarAction(
//               label: 'Retry',
//               textColor: Colors.white,
//               onPressed: _createOrderAndProceed,
//             ),
//           ),
//         );
//       }
//     }
//   }

//     Future<void> _acceptPriceAndProceed() async {
//     if (widget.orderResponse == null || !_termsAccepted) return;
//     setState(() => _acceptPriceLoading = true);
//     try {
//       final result = await BookingApiService.acceptPrice(
//         widget.orderResponse!.id,
//       );
//       widget.onOrderResponse(result);
//       if (mounted) {
//         setState(() => _acceptPriceLoading = false);
//         widget.onConfirmBooking();
//         _goToStep(BookingStep.driver);
//       }
//     } on BookingApiException catch (e) {
//       print(
//         '[BookingSheet] BookingApiException accepting price: ${e.userMessage}',
//       );
//       if (mounted) {
//         setState(() => _acceptPriceLoading = false);
//         ScaffoldMessenger.of(context).showSnackBar(
//           SnackBar(
//             content: Row(
//               children: [
//                 const Icon(
//                   LucideIcons.alertCircle,
//                   color: Colors.white,
//                   size: 18,
//                 ),
//                 const SizedBox(width: 10),
//                 Expanded(
//                   child: Text(
//                     e.userMessage,
//                     style: AppTypography.bodyMd.copyWith(
//                       color: Colors.white,
//                       fontSize: 13,
//                     ),
//                   ),
//                 ),
//               ],
//             ),
//             backgroundColor: AppColors.error,
//             behavior: SnackBarBehavior.floating,
//             shape: RoundedRectangleBorder(
//               borderRadius: BorderRadius.circular(14),
//             ),
//             margin: const EdgeInsets.all(16),
//             duration: const Duration(seconds: 5),
//             action: SnackBarAction(
//               label: 'Retry',
//               textColor: Colors.white,
//               onPressed: _acceptPriceAndProceed,
//             ),
//           ),
//         );
//       }
//     } catch (e) {
//       print('[BookingSheet] Error accepting price: $e');
//       if (mounted) {
//         setState(() => _acceptPriceLoading = false);
//         ScaffoldMessenger.of(context).showSnackBar(
//           SnackBar(
//             content: Text('Failed to confirm booking: $e'),
//             backgroundColor: AppColors.error,
//             behavior: SnackBarBehavior.floating,
//             shape: RoundedRectangleBorder(
//               borderRadius: BorderRadius.circular(12),
//             ),
//           ),
//         );
//       }
//     }
//   }

//   @override
//   Widget build(BuildContext context) {
//     return LayoutBuilder(
//       builder: (context, constraints) {
//         return DraggableScrollableSheet(
//           controller: _sheetController,
//           initialChildSize: _getMinChildSize(),
//           minChildSize: _getMinChildSize(),
//           maxChildSize: _getMaxChildSize(),
//           snap: true,
//           snapSizes: [_getMinChildSize(), _getMaxChildSize()],
//           builder: (context, scrollController) {
//             return Container(
//               decoration: BoxDecoration(
//                 color: AppColors.surfaceContainerLowest,
//                 borderRadius: const BorderRadius.vertical(
//                   top: Radius.circular(28),
//                 ),
//                 boxShadow: [
//                   BoxShadow(
//                     color: AppColors.deepNavy.withOpacity(0.12),
//                     blurRadius: 30,
//                     offset: const Offset(0, -8),
//                   ),
//                 ],
//               ),
//               child: Column(
//                 mainAxisSize: MainAxisSize.min,
//                 children: [
//                   // Drag Handle
//                   Center(
//                     child: Container(
//                       margin: const EdgeInsets.only(top: 12, bottom: 8),
//                       width: 40,
//                       height: 4,
//                       decoration: BoxDecoration(
//                         color: AppColors.outlineVariant,
//                         borderRadius: BorderRadius.circular(2),
//                       ),
//                     ),
//                   ),

//                   // Step Indicator
//                   if (_uiStep != BookingStep.driver) _buildStepIndicator(),

//                   // Content
//                   Expanded(
//                     child: ListView(
//                       controller: scrollController,
//                       padding: const EdgeInsets.symmetric(horizontal: 20),
//                       children: [
//                         const SizedBox(height: 4),
//                         _buildStepContent(),
//                         SizedBox(
//                           height: MediaQuery.of(context).padding.bottom + 16,
//                         ),
//                       ],
//                     ),
//                   ),
//                 ],
//               ),
//             );
//           },
//         );
//       },
//     );
//   }

//   Widget _buildStepIndicator() {
//     final steps = ['Route', 'Vehicle', 'Fragility', 'Price'];
//     int activeIndex;
//     switch (_uiStep) {
//       case BookingStep.welcome:
//         activeIndex = 0;
//         break;
//       case BookingStep.locations:
//         activeIndex = 0;
//         break;
//       case BookingStep.vehicle:
//         activeIndex = 1;
//         break;
//       case BookingStep.fragility:
//         activeIndex = 2;
//         break;
//       case BookingStep.pricing:
//         activeIndex = 3;
//         break;
//       case BookingStep.driver:
//         activeIndex = 3;
//         break;
//     }

//     return Padding(
//       padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
//       child: Row(
//         children: List.generate(steps.length * 2 - 1, (index) {
//           if (index.isOdd) {
//             final stepIndex = index ~/ 2;
//             return Expanded(
//               child: Container(
//                 height: 2,
//                 color:
//                     stepIndex < activeIndex
//                         ? AppColors.fleetGreen
//                         : AppColors.outlineVariant.withOpacity(0.3),
//               ),
//             );
//           }
//           final stepIndex = index ~/ 2;
//           final isCompleted = stepIndex < activeIndex;
//           final isCurrent = stepIndex == activeIndex;
//           return Container(
//             width: 24,
//             height: 24,
//             decoration: BoxDecoration(
//               color:
//                   isCompleted || isCurrent
//                       ? AppColors.fleetGreen
//                       : AppColors.surfaceContainer,
//               shape: BoxShape.circle,
//               border: Border.all(
//                 color:
//                     isCompleted || isCurrent
//                         ? AppColors.fleetGreen
//                         : AppColors.outlineVariant,
//                 width: 2,
//               ),
//             ),
//             child: Center(
//               child:
//                   isCompleted
//                       ? const Icon(
//                         LucideIcons.check,
//                         size: 12,
//                         color: Colors.white,
//                       )
//                       : Text(
//                         '${stepIndex + 1}',
//                         style: AppTypography.labelMd.copyWith(
//                           color: isCurrent ? Colors.white : AppColors.outline,
//                           fontWeight: FontWeight.w700,
//                           fontSize: 10,
//                         ),
//                       ),
//             ),
//           );
//         }),
//       ),
//     );
//   }

//   Widget _buildStepContent() {
//     switch (_uiStep) {
//       case BookingStep.welcome:
//         return _buildWelcomeStep();
//       case BookingStep.locations:
//         return _buildLocationsStep();
//       case BookingStep.vehicle:
//         return _buildVehicleStep();
//       case BookingStep.fragility:
//         return _buildFragilityStep();
//       case BookingStep.pricing:
//         return _buildPricingStep();
//       case BookingStep.driver:
//         return _buildDriverStep();
//     }
//   }

//   // ═══════════════════════════════════════════════════════════
//   // WELCOME STEP
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildWelcomeStep() {
//     final l = AppLocalizations.of(context);
//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.center,
//       children: [
//         const SizedBox(height: 20),
//         Text(
//           l.t('booking.welcomeTitle'),
//           style: AppTypography.headlineLg.copyWith(
//             fontSize: 26,
//             fontWeight: FontWeight.w800,
//             letterSpacing: -0.5,
//           ),
//           textAlign: TextAlign.center,
//         ),
//         const SizedBox(height: 10),
//         Padding(
//           padding: const EdgeInsets.symmetric(horizontal: 16),
//           child: Text(
//             l.t('booking.welcomeSubtitle'),
//             style: AppTypography.bodyMd.copyWith(
//               color: AppColors.onSurfaceVariant,
//               height: 1.5,
//             ),
//             textAlign: TextAlign.center,
//           ),
//         ),
//         const SizedBox(height: 24),
//         GestureDetector(
//           onTap: () {
//             HapticFeedback.mediumImpact();
//             _goToStep(BookingStep.locations);
//           },
//           child: Container(
//             height: 56,
//             decoration: BoxDecoration(
//               gradient: const LinearGradient(
//                 begin: Alignment.centerLeft,
//                 end: Alignment.centerRight,
//                 colors: [AppColors.fleetGreen, AppColors.secondary],
//               ),
//               borderRadius: BorderRadius.circular(16),
//               boxShadow: [
//                 BoxShadow(
//                   color: AppColors.fleetGreen.withOpacity(0.35),
//                   blurRadius: 20,
//                   offset: const Offset(0, 8),
//                 ),
//               ],
//             ),
//             child: Center(
//               child: Row(
//                 mainAxisAlignment: MainAxisAlignment.center,
//                 children: [
//                   Text(
//                     l.t('booking.begin'),
//                     style: AppTypography.labelLg.copyWith(
//                       color: Colors.white,
//                       fontWeight: FontWeight.w800,
//                       fontSize: 17,
//                       letterSpacing: 0.5,
//                     ),
//                   ),
//                   const SizedBox(width: 10),
//                   Container(
//                     padding: const EdgeInsets.all(5),
//                     decoration: BoxDecoration(
//                       color: Colors.white.withOpacity(0.2),
//                       borderRadius: BorderRadius.circular(8),
//                     ),
//                     child: const Icon(
//                       LucideIcons.arrowRight,
//                       color: Colors.white,
//                       size: 16,
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ),
//         ),
//         const SizedBox(height: 12),
//         Text(
//           l.t('booking.tapToStart'),
//           style: AppTypography.bodySm.copyWith(
//             color: AppColors.outline,
//             fontSize: 12,
//           ),
//         ),
//         const SizedBox(height: 20),
//       ],
//     );
//   }

//   // ═══════════════════════════════════════════════════════════
//   // LOCATIONS STEP
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildLocationsStep() {
//     final l = AppLocalizations.of(context);
//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         Text(
//           l.t('booking.whereGoing'),
//           style: AppTypography.headlineMd.copyWith(
//             fontSize: 18,
//             fontWeight: FontWeight.w700,
//           ),
//         ),
//         const SizedBox(height: 4),
//         Text(
//           l.t('booking.enterLocations'),
//           style: AppTypography.bodySm.copyWith(
//             color: AppColors.onSurfaceVariant,
//             fontSize: 13,
//           ),
//         ),
//         const SizedBox(height: 16),
//         LocationAutocompleteField(
//           labelKey: 'booking.pickup',
//           hintKey: 'booking.pickupHint',
//           icon: LucideIcons.mapPin,
//           iconColor: AppColors.fleetGreen,
//           selectedPlace: widget.pickup,
//           onPlaceSelected: widget.onPickupChanged,
//           onUseCurrentLocation: () async {
//             HapticFeedback.lightImpact();
//             widget.onUseCurrentLocation?.call();
//             widget.onPickupChanged(
//               const LocationPlace(
//                 id: 'current',
//                 name: 'Detecting location...',
//                 address: 'Detecting location...',
//                 latLng: LatLng(0, 0),
//               ),
//             );
//             try {
//               LocationPermission permission =
//                   await Geolocator.checkPermission();
//               if (permission == LocationPermission.denied) {
//                 permission = await Geolocator.requestPermission();
//                 if (permission == LocationPermission.denied) {
//                   throw Exception('Location permission denied');
//                 }
//               }
//               if (permission == LocationPermission.deniedForever) {
//                 throw Exception('Location permission permanently denied');
//               }
//               final position = await Geolocator.getCurrentPosition(
//                 desiredAccuracy: LocationAccuracy.high,
//               );
//               final address = await reverseGeocode(
//                 position.latitude,
//                 position.longitude,
//                 widget.googleApiKey,
//               );
//               widget.onPickupChanged(
//                 LocationPlace(
//                   id: 'current_${position.latitude}_${position.longitude}',
//                   name: address,
//                   address: address,
//                   latLng: LatLng(position.latitude, position.longitude),
//                 ),
//               );
//             } catch (e) {
//               widget.onPickupChanged(
//                 const LocationPlace(
//                   id: 'current',
//                   name: 'Current Location',
//                   address: 'Current Location',
//                   latLng: LatLng(3.8480, 11.5021),
//                 ),
//               );
//               if (mounted) {
//                 ScaffoldMessenger.of(context).showSnackBar(
//                   SnackBar(
//                     content: Text('Could not get location: $e'),
//                     backgroundColor: AppColors.error,
//                     behavior: SnackBarBehavior.floating,
//                     shape: RoundedRectangleBorder(
//                       borderRadius: BorderRadius.circular(12),
//                     ),
//                   ),
//                 );
//               }
//             }
//           },
//           googleApiKey: widget.googleApiKey,
//         ),
//         const SizedBox(height: 10),
//         LocationAutocompleteField(
//           labelKey: 'booking.delivery',
//           hintKey: 'booking.deliveryHint',
//           icon: LucideIcons.navigation,
//           iconColor: AppColors.navOrange,
//           selectedPlace: widget.delivery,
//           onPlaceSelected: widget.onDeliveryChanged,
//           googleApiKey: widget.googleApiKey,
//         ),
//         const SizedBox(height: 16),
//         if (widget.pickup != null && widget.delivery != null)
//           _buildContinueButton(
//             l.t('booking.continueVehicle'),
//             () => _goToStep(BookingStep.vehicle),
//           ),
//       ],
//     );
//   }

//   // ── Category icon with auth header ──
//   Widget _buildCategoryIcon(
//     VehicleCategory category, {
//     double size = 36,
//     double iconSize = 18,
//     Color? fallbackColor,
//     Color? backgroundColor,
//     double borderRadius = 10,
//   }) {
//     final bg = backgroundColor ?? AppColors.fleetGreen.withOpacity(0.12);
//     final fallback = fallbackColor ?? AppColors.deepNavy;

//     if (category.iconUrl == null || category.iconUrl!.isEmpty) {
//       return Container(
//         width: size,
//         height: size,
//         decoration: BoxDecoration(
//           color: bg,
//           borderRadius: BorderRadius.circular(borderRadius),
//         ),
//         child: Icon(LucideIcons.truck, color: fallback, size: iconSize),
//       );
//     }

//     final filename = category.iconUrl!.split('/').last;
//     final imageUrl =
//         'https://tvs.digitalissa.com/api/vehicules/vehicule-categories/icons/$filename';

//     return Container(
//       width: size,
//       height: size,
//       decoration: BoxDecoration(
//         color: bg,
//         borderRadius: BorderRadius.circular(borderRadius),
//       ),
//       child: ClipRRect(
//         borderRadius: BorderRadius.circular(borderRadius),
//         child: Image.network(
//           imageUrl,
//           headers:
//               _authToken != null
//                   ? {'Authorization': 'Bearer $_authToken'}
//                   : null,
//           fit: BoxFit.cover,
//           errorBuilder: (context, error, stackTrace) {
//             return Icon(LucideIcons.truck, color: fallback, size: iconSize);
//           },
//         ),
//       ),
//     );
//   }

//   // ═══════════════════════════════════════════════════════════
//   // VEHICLE STEP — CATEGORIES + VEHICLES
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildVehicleStep() {
//     final l = AppLocalizations.of(context);
//     final categories = _categories;

//     if (_categoriesLoading) {
//       return const Padding(
//         padding: EdgeInsets.only(top: 40),
//         child: Center(
//           child: CircularProgressIndicator(color: AppColors.fleetGreen),
//         ),
//       );
//     }

//     if (_categoriesError != null) {
//       return Padding(
//         padding: const EdgeInsets.only(top: 40),
//         child: Column(
//           children: [
//             Icon(
//               LucideIcons.alertTriangle,
//               size: 40,
//               color: AppColors.navOrange,
//             ),
//             const SizedBox(height: 12),
//             Text(
//               'Failed to load vehicles',
//               style: AppTypography.bodyMd.copyWith(color: AppColors.error),
//             ),
//             const SizedBox(height: 8),
//             GestureDetector(
//               onTap: _fetchCategoriesIfNeeded,
//               child: Text(
//                 'Retry',
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.fleetGreen,
//                   fontWeight: FontWeight.w700,
//                 ),
//               ),
//             ),
//           ],
//         ),
//       );
//     }

//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       mainAxisSize: MainAxisSize.min,
//       children: [
//         // Header
//         Row(
//           mainAxisAlignment: MainAxisAlignment.spaceBetween,
//           children: [
//             Text(
//               l.t('booking.chooseVehicle'),
//               style: AppTypography.headlineMd.copyWith(
//                 fontSize: 18,
//                 fontWeight: FontWeight.w700,
//               ),
//             ),
//             GestureDetector(
//               onTap: () => _goToStep(BookingStep.locations),
//               child: Text(
//                 l.t('booking.editRoute'),
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.fleetGreen,
//                   fontWeight: FontWeight.w600,
//                   fontSize: 12,
//                 ),
//               ),
//             ),
//           ],
//         ),
//         const SizedBox(height: 2),
//         Text(
//           l.t('booking.selectVehicle'),
//           style: AppTypography.bodySm.copyWith(
//             color: AppColors.onSurfaceVariant,
//             fontSize: 12,
//           ),
//         ),
//         const SizedBox(height: 10),

//         // Compact route summary
//         _buildCompactRouteSummary(),
//         const SizedBox(height: 10),

//         // ── EXPANDED CATEGORY DETAILS — ABOVE CARDS ──
//         AnimatedSize(
//           duration: const Duration(milliseconds: 300),
//           curve: Curves.easeOutCubic,
//           child:
//               widget.selectedCategory != null
//                   ? _buildCompactExpandedDetails(widget.selectedCategory!)
//                   : const SizedBox.shrink(),
//         ),

//         const SizedBox(height: 10),

//         // ── HORIZONTAL CATEGORY CARDS ──
//         SizedBox(
//           height: 120,
//           child: ListView.builder(
//             scrollDirection: Axis.horizontal,
//             physics: const BouncingScrollPhysics(),
//             padding: const EdgeInsets.symmetric(horizontal: 2),
//             itemCount: categories.length,
//             itemBuilder: (context, index) {
//               final category = categories[index];
//               final isSelected = widget.selectedCategory?.id == category.id;
//               return _buildCompactHorizontalCard(
//                 category: category,
//                 isSelected: isSelected,
//                 onTap: () {
//                   HapticFeedback.lightImpact();
//                   widget.onCategorySelected(isSelected ? null : category);
//                   if (!isSelected) {
//                     widget.onApiVehicleSelected(null);
//                   }
//                 },
//               );
//             },
//           ),
//         ),

//         const SizedBox(height: 10),

//         // Continue button — DISABLED until a specific vehicle is chosen
//         AnimatedSize(
//           duration: const Duration(milliseconds: 250),
//           curve: Curves.easeOutCubic,
//           child:
//               widget.selectedApiVehicle != null
//                   ? _buildContinueButton(
//                     'Continue to Fragility',
//                     () => _goToStep(BookingStep.fragility),
//                   )
//                   : widget.selectedCategory != null
//                   ? Padding(
//                     padding: const EdgeInsets.only(top: 12, bottom: 4),
//                     child: Center(
//                       child: Text(
//                         'Select an available vehicle above to continue',
//                         style: AppTypography.bodySm.copyWith(
//                           color: AppColors.navOrange,
//                           fontSize: 12,
//                           fontWeight: FontWeight.w600,
//                         ),
//                         textAlign: TextAlign.center,
//                       ),
//                     ),
//                   )
//                   : const SizedBox.shrink(),
//         ),
//       ],
//     );
//   }

//     // ── Compact Expanded Details (category + vehicles) ──
//   Widget _buildCompactExpandedDetails(VehicleCategory category) {
//     return Container(
//       width: double.infinity,
//       padding: const EdgeInsets.all(12),
//       decoration: BoxDecoration(
//         color: AppColors.fleetGreen.withOpacity(0.06),
//         borderRadius: BorderRadius.circular(16),
//         border: Border.all(
//           color: AppColors.fleetGreen.withOpacity(0.2),
//           width: 1.5,
//         ),
//       ),
//       child: Column(
//         crossAxisAlignment: CrossAxisAlignment.start,
//         mainAxisSize: MainAxisSize.min,
//         children: [
//           // Header row: icon + name + capacity + price
//           Row(
//             children: [
//               _buildCategoryIcon(
//                 category,
//                 size: 36,
//                 iconSize: 18,
//                 fallbackColor: AppColors.fleetGreen,
//                 backgroundColor: AppColors.fleetGreen.withOpacity(0.12),
//                 borderRadius: 10,
//               ),
//               const SizedBox(width: 10),
//               Expanded(
//                 child: Column(
//                   crossAxisAlignment: CrossAxisAlignment.start,
//                   children: [
//                     Text(
//                       category.displayName,
//                       style: AppTypography.labelLg.copyWith(
//                         fontSize: 14,
//                         fontWeight: FontWeight.w800,
//                       ),
//                     ),
//                     Text(
//                       '${category.code} • ${category.capacityDisplay}',
//                       style: AppTypography.bodySm.copyWith(
//                         color: AppColors.onSurfaceVariant,
//                         fontSize: 11,
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//               Container(
//                 padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
//                 decoration: BoxDecoration(
//                   color: AppColors.deepNavy,
//                   borderRadius: BorderRadius.circular(8),
//                 ),
//                 child: Column(
//                   mainAxisSize: MainAxisSize.min,
//                   children: [
//                     Text(
//                       'Tarif de base',
//                       style: AppTypography.labelMd.copyWith(
//                         color: Colors.white.withOpacity(0.7),
//                         fontWeight: FontWeight.w500,
//                         fontSize: 8,
//                       ),
//                     ),
//                     Text(
//                       '${category.tarifBase.toStringAsFixed(0)} FCFA',
//                       style: AppTypography.labelMd.copyWith(
//                         color: Colors.white,
//                         fontWeight: FontWeight.w700,
//                         fontSize: 10,
//                       ),
//                     ),
//                   ],
//                 ),
//               ),
//             ],
//           ),
//           const SizedBox(height: 8),
//           const Divider(height: 1, color: Color(0xFFE5EEFF)),
//           const SizedBox(height: 8),
//           // Description
//           Text(
//             category.displayDescription,
//             style: AppTypography.bodySm.copyWith(
//               color: AppColors.onSurface,
//               height: 1.4,
//               fontSize: 12,
//             ),
//           ),
//           // Available vehicles in category
//           if (category.vehicules.isNotEmpty) ...[
//             const SizedBox(height: 10),
//             Text(
//               'Available vehicles',
//               style: AppTypography.labelMd.copyWith(
//                 fontWeight: FontWeight.w700,
//                 fontSize: 12,
//               ),
//             ),
//             const SizedBox(height: 6),
//             SizedBox(
//               height: 70,
//               child: ListView.separated(
//                 scrollDirection: Axis.horizontal,
//                 physics: const BouncingScrollPhysics(),
//                 itemCount: category.vehicules.length,
//                 separatorBuilder: (_, __) => const SizedBox(width: 8),
//                 itemBuilder: (context, index) {
//                   final v = category.vehicules[index];
//                   final isSelected = widget.selectedApiVehicle?.id == v.id;
//                   return GestureDetector(
//                     onTap: () {
//                       HapticFeedback.lightImpact();
//                       widget.onApiVehicleSelected(isSelected ? null : v);
//                     },
//                     child: Container(
//                       width: 140,
//                       padding: const EdgeInsets.all(8),
//                       decoration: BoxDecoration(
//                         color:
//                             isSelected
//                                 ? AppColors.fleetGreen.withOpacity(0.08)
//                                 : AppColors.surfaceContainerLowest,
//                         borderRadius: BorderRadius.circular(12),
//                         border: Border.all(
//                           color:
//                               isSelected
//                                   ? AppColors.fleetGreen
//                                   : AppColors.outlineVariant.withOpacity(0.3),
//                           width: isSelected ? 2 : 1,
//                         ),
//                       ),
//                       child: Column(
//                         mainAxisAlignment: MainAxisAlignment.center,
//                         crossAxisAlignment: CrossAxisAlignment.start,
//                         children: [
//                           Text(
//                             v.displayName,
//                             style: AppTypography.labelMd.copyWith(
//                               fontSize: 11,
//                               fontWeight: FontWeight.w700,
//                             ),
//                             maxLines: 1,
//                             overflow: TextOverflow.ellipsis,
//                           ),
//                           const SizedBox(height: 2),
//                           Text(
//                             v.immatriculation,
//                             style: AppTypography.bodySm.copyWith(
//                               fontSize: 9,
//                               color: AppColors.onSurfaceVariant,
//                             ),
//                           ),
//                           if (isSelected)
//                             Row(
//                               children: [
//                                 const Icon(
//                                   LucideIcons.check,
//                                   size: 10,
//                                   color: AppColors.fleetGreen,
//                                 ),
//                                 const SizedBox(width: 4),
//                                 Text(
//                                   'Selected',
//                                   style: AppTypography.labelMd.copyWith(
//                                     fontSize: 9,
//                                     color: AppColors.fleetGreen,
//                                   ),
//                                 ),
//                               ],
//                             ),
//                         ],
//                       ),
//                     ),
//                   );
//                 },
//               ),
//             ),
//           ],
//           // No vehicles fallback
//           if (category.vehicules.isEmpty) ...[
//             const SizedBox(height: 10),
//             Container(
//               width: double.infinity,
//               padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
//               decoration: BoxDecoration(
//                 color: AppColors.navOrange.withOpacity(0.06),
//                 borderRadius: BorderRadius.circular(10),
//                 border: Border.all(
//                   color: AppColors.navOrange.withOpacity(0.2),
//                 ),
//               ),
//               child: Row(
//                 children: [
//                   Icon(
//                     LucideIcons.alertTriangle,
//                     size: 14,
//                     color: AppColors.navOrange,
//                   ),
//                   const SizedBox(width: 8),
//                   Expanded(
//                     child: Text(
//                       'No vehicles available in this category right now.',
//                       style: AppTypography.bodySm.copyWith(
//                         color: AppColors.navOrange,
//                         fontSize: 12,
//                         fontWeight: FontWeight.w600,
//                       ),
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ],
//         ],
//       ),
//     );
//   }

//   // ── Compact Horizontal Category Card ──
//   Widget _buildCompactHorizontalCard({
//     required VehicleCategory category,
//     required bool isSelected,
//     required VoidCallback onTap,
//   }) {
//     return GestureDetector(
//       onTap: onTap,
//       child: AnimatedContainer(
//         duration: const Duration(milliseconds: 200),
//         curve: Curves.easeInOut,
//         width: 96,
//         margin: const EdgeInsets.only(right: 10),
//         padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
//         decoration: BoxDecoration(
//           color:
//               isSelected
//                   ? AppColors.fleetGreen.withOpacity(0.08)
//                   : AppColors.surfaceContainerLowest,
//           borderRadius: BorderRadius.circular(16),
//           border: Border.all(
//             color:
//                 isSelected
//                     ? AppColors.fleetGreen
//                     : AppColors.outlineVariant.withOpacity(0.25),
//             width: isSelected ? 2 : 1,
//           ),
//           boxShadow:
//               isSelected
//                   ? [
//                     BoxShadow(
//                       color: AppColors.fleetGreen.withOpacity(0.12),
//                       blurRadius: 12,
//                       offset: const Offset(0, 4),
//                     ),
//                   ]
//                   : [
//                     BoxShadow(
//                       color: AppColors.primary.withOpacity(0.02),
//                       blurRadius: 6,
//                       offset: const Offset(0, 2),
//                     ),
//                   ],
//         ),
//         child: Column(
//           mainAxisAlignment: MainAxisAlignment.center,
//           mainAxisSize: MainAxisSize.min,
//           children: [
//             _buildCategoryIcon(
//               category,
//               size: 36,
//               iconSize: 18,
//               fallbackColor: AppColors.deepNavy,
//               backgroundColor:
//                   isSelected
//                       ? AppColors.fleetGreen.withOpacity(0.12)
//                       : AppColors.surfaceContainerHigh,
//               borderRadius: 10,
//             ),
//             const SizedBox(height: 4),
//             Text(
//               category.nom,
//               style: AppTypography.labelLg.copyWith(
//                 fontSize: 10,
//                 fontWeight: FontWeight.w700,
//               ),
//               textAlign: TextAlign.center,
//               maxLines: 1,
//               overflow: TextOverflow.ellipsis,
//             ),
//             const SizedBox(height: 1),
//             Text(
//               category.code,
//               style: AppTypography.labelMd.copyWith(
//                 fontSize: 9,
//                 color: AppColors.onSurfaceVariant,
//               ),
//               maxLines: 1,
//               overflow: TextOverflow.ellipsis,
//             ),
//             const SizedBox(height: 2),
//             AnimatedContainer(
//               duration: const Duration(milliseconds: 150),
//               width: isSelected ? 16 : 0,
//               height: isSelected ? 16 : 0,
//               decoration: const BoxDecoration(
//                 color: AppColors.fleetGreen,
//                 shape: BoxShape.circle,
//               ),
//               child:
//                   isSelected
//                       ? const Icon(
//                         LucideIcons.check,
//                         color: Colors.white,
//                         size: 10,
//                       )
//                       : null,
//             ),
//           ],
//         ),
//       ),
//     );
//   }

//   // ── Compact Route Summary ──
//   Widget _buildCompactRouteSummary() {
//     final distance =
//         widget.pickup != null && widget.delivery != null
//             ? calculateDistanceKm(
//               widget.pickup!.latLng,
//               widget.delivery!.latLng,
//             )
//             : 0.0;

//     return Container(
//       padding: const EdgeInsets.all(10),
//       decoration: BoxDecoration(
//         color: AppColors.deepNavy.withOpacity(0.05),
//         borderRadius: BorderRadius.circular(12),
//         border: Border.all(color: AppColors.deepNavy.withOpacity(0.08)),
//       ),
//       child: Row(
//         children: [
//           Container(
//             margin: const EdgeInsets.only(right: 10),
//             child: Column(
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Container(
//                   width: 10,
//                   height: 10,
//                   decoration: const BoxDecoration(
//                     color: AppColors.fleetGreen,
//                     shape: BoxShape.circle,
//                   ),
//                 ),
//                 Container(
//                   width: 1.5,
//                   height: 18,
//                   color: AppColors.outlineVariant.withOpacity(0.3),
//                 ),
//                 Container(
//                   width: 10,
//                   height: 10,
//                   decoration: const BoxDecoration(
//                     color: AppColors.navOrange,
//                     shape: BoxShape.circle,
//                   ),
//                 ),
//               ],
//             ),
//           ),
//           Expanded(
//             child: Column(
//               crossAxisAlignment: CrossAxisAlignment.start,
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Text(
//                   widget.pickup?.name ?? 'Pickup',
//                   style: AppTypography.labelLg.copyWith(
//                     fontSize: 12,
//                     fontWeight: FontWeight.w600,
//                   ),
//                   maxLines: 1,
//                   overflow: TextOverflow.ellipsis,
//                 ),
//                 const SizedBox(height: 6),
//                 Container(
//                   height: 1,
//                   color: AppColors.outlineVariant.withOpacity(0.2),
//                 ),
//                 const SizedBox(height: 6),
//                 Text(
//                   widget.delivery?.name ?? 'Delivery',
//                   style: AppTypography.labelLg.copyWith(
//                     fontSize: 12,
//                     fontWeight: FontWeight.w600,
//                   ),
//                   maxLines: 1,
//                   overflow: TextOverflow.ellipsis,
//                 ),
//               ],
//             ),
//           ),

//         ],
//       ),
//     );
//   }

//   // ═══════════════════════════════════════════════════════════
//   // FRAGILITY STEP
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildFragilityStep() {
//     final currentLevel = widget.fragilityLevel ?? 0;
//     final l = AppLocalizations.of(context);
//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         Row(
//           mainAxisAlignment: MainAxisAlignment.spaceBetween,
//           children: [
//             Text(
//               l.t('booking.fragilityTitle'),
//               style: AppTypography.headlineMd.copyWith(
//                 fontSize: 18,
//                 fontWeight: FontWeight.w700,
//               ),
//             ),
//             GestureDetector(
//               onTap: () => _goToStep(BookingStep.vehicle),
//               child: Text(
//                 'Back',
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.fleetGreen,
//                   fontWeight: FontWeight.w600,
//                   fontSize: 12,
//                 ),
//               ),
//             ),
//           ],
//         ),
//         const SizedBox(height: 2),
//         Text(
//           l.t('booking.fragilitySubtitle'),
//           style: AppTypography.bodySm.copyWith(
//             color: AppColors.onSurfaceVariant,
//             fontSize: 12,
//           ),
//         ),
//         const SizedBox(height: 24),
//         Center(
//           child: Container(
//             width: 72,
//             height: 72,
//             decoration: BoxDecoration(
//               color: _fragilityColor(currentLevel),
//               shape: BoxShape.circle,
//               boxShadow: [
//                 BoxShadow(
//                   color: _fragilityColor(currentLevel).withOpacity(0.3),
//                   blurRadius: 16,
//                   offset: const Offset(0, 6),
//                 ),
//               ],
//             ),
//             child: Center(
//               child: Text(
//                 '$currentLevel',
//                 style: AppTypography.headlineXl.copyWith(
//                   color: Colors.white,
//                   fontSize: 28,
//                   fontWeight: FontWeight.w800,
//                 ),
//               ),
//             ),
//           ),
//         ),
//         const SizedBox(height: 6),
//         Center(
//           child: Text(
//             _fragilityLabel(currentLevel),
//             style: AppTypography.labelLg.copyWith(
//               color: AppColors.onSurfaceVariant,
//               fontWeight: FontWeight.w600,
//               fontSize: 13,
//             ),
//           ),
//         ),
//         const SizedBox(height: 16),
//         SliderTheme(
//           data: SliderTheme.of(context).copyWith(
//             activeTrackColor: _fragilityColor(currentLevel),
//             inactiveTrackColor: AppColors.outlineVariant.withOpacity(0.3),
//             thumbColor: _fragilityColor(currentLevel),
//             overlayColor: _fragilityColor(currentLevel).withOpacity(0.2),
//             trackHeight: 5,
//             thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
//             overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
//           ),
//           child: Slider(
//             value: currentLevel.toDouble(),
//             min: 0,
//             max: 10,
//             divisions: 10,
//             onChanged: (value) {
//               HapticFeedback.lightImpact();
//               widget.onFragilitySelected(value.toInt());
//             },
//           ),
//         ),
//         Row(
//           mainAxisAlignment: MainAxisAlignment.spaceBetween,
//           children: [
//             Text(
//               'Very sturdy',
//               style: AppTypography.bodySm.copyWith(
//                 color: AppColors.outline,
//                 fontSize: 11,
//               ),
//             ),
//             Text(
//               'Extremely fragile',
//               style: AppTypography.bodySm.copyWith(
//                 color: AppColors.outline,
//                 fontSize: 11,
//               ),
//             ),
//           ],
//         ),
//         const SizedBox(height: 16),
//         _orderLoading
//             ? Container(
//               height: 52,
//               alignment: Alignment.center,
//               child: const CircularProgressIndicator(
//                 color: AppColors.fleetGreen,
//                 strokeWidth: 3,
//               ),
//             )
//             : _buildContinueButton(
//               'Continue to Pricing',
//               _createOrderAndProceed,
//             ),
//       ],
//     );
//   }

//   Color _fragilityColor(int level) {
//     if (level <= 2) return AppColors.fleetGreen;
//     if (level <= 5) return const Color(0xFFF59E0B);
//     if (level <= 8) return AppColors.navOrange;
//     return const Color(0xFFEF4444);
//   }

//   String _fragilityLabel(int level) {
//     if (level == 0) return 'No special handling needed';
//     if (level <= 2) return 'Low fragility — standard care';
//     if (level <= 5) return 'Moderate — handle with care';
//     if (level <= 8) return 'High — extra padding required';
//     return 'Extreme — specialized transport';
//   }

//   // ═══════════════════════════════════════════════════════════
//   // PRICING STEP — displays real API response
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildPricingStep() {
//     final order = widget.orderResponse;
//     final l = AppLocalizations.of(context);

//     if (order == null) {
//       return const Padding(
//         padding: EdgeInsets.only(top: 40),
//         child: Center(child: CircularProgressIndicator()),
//       );
//     }

//     final distance = order.distanceKm;
//     final duration = order.durationMinutes;
//     final price = order.price;

//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         Row(
//           mainAxisAlignment: MainAxisAlignment.spaceBetween,
//           children: [
//             Flexible(
//               child: Text(
//                 l.t('booking.confirmBooking'),
//                 style: AppTypography.headlineMd.copyWith(
//                   fontSize: 18,
//                   fontWeight: FontWeight.w700,
//                 ),
//                 overflow: TextOverflow.ellipsis,
//               ),
//             ),
//             GestureDetector(
//               onTap: () => _goToStep(BookingStep.fragility),
//               child: Text(
//                 'Back',
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.fleetGreen,
//                   fontWeight: FontWeight.w600,
//                   fontSize: 12,
//                 ),
//               ),
//             ),
//           ],
//         ),
//         const SizedBox(height: 2),
//         Text(
//           l.t('booking.reviewDetails'),
//           style: AppTypography.bodySm.copyWith(
//             color: AppColors.onSurfaceVariant,
//             fontSize: 12,
//           ),
//         ),
//         const SizedBox(height: 16),

//         // Price Card
//         _buildPriceCard(price, distance, duration),

//         const SizedBox(height: 16),

//         // Route summary
//         _buildCompactRouteSummary(),

//         const SizedBox(height: 16),

//         // Vehicle summary
//         if (widget.selectedCategory != null)
//           _buildCompactCategorySummary(widget.selectedCategory!),

//         const SizedBox(height: 16),

//         // Fragility summary
//         Container(
//           padding: const EdgeInsets.all(12),
//           decoration: BoxDecoration(
//             color: _fragilityColor(
//               widget.fragilityLevel ?? 0,
//             ).withOpacity(0.06),
//             borderRadius: BorderRadius.circular(14),
//             border: Border.all(
//               color: _fragilityColor(
//                 widget.fragilityLevel ?? 0,
//               ).withOpacity(0.2),
//             ),
//           ),
//           child: Row(
//             children: [
//               Icon(
//                 LucideIcons.alertTriangle,
//                 size: 18,
//                 color: _fragilityColor(widget.fragilityLevel ?? 0),
//               ),
//               const SizedBox(width: 10),
//               Expanded(
//                 child: Text(
//                   'Fragility level: ${widget.fragilityLevel ?? 0}/10',
//                   style: AppTypography.labelMd.copyWith(
//                     fontWeight: FontWeight.w600,
//                     fontSize: 12,
//                   ),
//                 ),
//               ),
//             ],
//           ),
//         ),

//         const SizedBox(height: 20),

//         // Confirm button + terms checkbox
//         _acceptPriceLoading
//             ? Container(
//                 height: 52,
//                 alignment: Alignment.center,
//                 child: const CircularProgressIndicator(
//                   color: AppColors.fleetGreen,
//                   strokeWidth: 3,
//                 ),
//               )
//             : Column(
//                 children: [
//                   // Terms checkbox
//                   GestureDetector(
//                     onTap: () {
//                       HapticFeedback.lightImpact();
//                       setState(() => _termsAccepted = !_termsAccepted);
//                     },
//                     child: Container(
//                       padding: const EdgeInsets.all(12),
//                       decoration: BoxDecoration(
//                         color: _termsAccepted
//                             ? AppColors.fleetGreen.withOpacity(0.06)
//                             : AppColors.surfaceContainerLow,
//                         borderRadius: BorderRadius.circular(12),
//                         border: Border.all(
//                           color: _termsAccepted
//                               ? AppColors.fleetGreen.withOpacity(0.3)
//                               : AppColors.outlineVariant.withOpacity(0.3),
//                         ),
//                       ),
//                       child: Row(
//                         children: [
//                           SizedBox(
//                             width: 20,
//                             height: 20,
//                             child: Checkbox(
//                               value: _termsAccepted,
//                               onChanged: (value) {
//                                 HapticFeedback.lightImpact();
//                                 setState(
//                                   () => _termsAccepted = value ?? false,
//                                 );
//                               },
//                               activeColor: AppColors.fleetGreen,
//                               materialTapTargetSize:
//                                   MaterialTapTargetSize.shrinkWrap,
//                               visualDensity: VisualDensity.compact,
//                             ),
//                           ),
//                           const SizedBox(width: 10),
//                           Expanded(
//                             child: Text(
//                               'I have read and approve the booking details',
//                               style: AppTypography.bodySm.copyWith(
//                                 fontSize: 12,
//                                 fontWeight: FontWeight.w600,
//                                 color: _termsAccepted
//                                     ? AppColors.onSurface
//                                     : AppColors.onSurfaceVariant,
//                               ),
//                             ),
//                           ),
//                         ],
//                       ),
//                     ),
//                   ),
//                   const SizedBox(height: 12),
//                   _buildConfirmButton(price),
//                 ],
//               ),
//       ],
//     );
//   }

//   Widget _buildPriceCard(double price, double distance, double duration) {
//     final l = AppLocalizations.of(context);
//     return Container(
//       padding: const EdgeInsets.all(20),
//       decoration: BoxDecoration(
//         gradient: const LinearGradient(
//           begin: Alignment.topLeft,
//           end: Alignment.bottomRight,
//           colors: [AppColors.deepNavy, AppColors.primaryContainer],
//         ),
//         borderRadius: BorderRadius.circular(20),
//         boxShadow: [
//           BoxShadow(
//             color: AppColors.deepNavy.withOpacity(0.25),
//             blurRadius: 20,
//             offset: const Offset(0, 10),
//           ),
//         ],
//       ),
//       child: Column(
//         children: [
//           Text(
//             l.t('booking.estimatedPrice'),
//             style: AppTypography.bodyMd.copyWith(
//               color: Colors.white.withOpacity(0.7),
//               fontSize: 13,
//             ),
//           ),
//           const SizedBox(height: 6),
//           TweenAnimationBuilder<double>(
//             tween: Tween<double>(begin: 0.0, end: price),
//             duration: const Duration(milliseconds: 800),
//             curve: Curves.easeOutCubic,
//             builder: (context, value, child) {
//               return Text(
//                 CurrencyFormatter.formatFCFA(value),
//                 style: AppTypography.headlineXl.copyWith(
//                   color: Colors.white,
//                   fontSize: 28,
//                 ),
//               );
//             },
//           ),
//           const SizedBox(height: 2),
//           Text(
//             '${distance.toStringAsFixed(1)} km • ${duration.toStringAsFixed(0)} min • ${widget.selectedCategory?.nom ?? ''}',
//             style: AppTypography.bodySm.copyWith(
//               color: Colors.white.withOpacity(0.6),
//               fontSize: 11,
//             ),
//           ),
//         ],
//       ),
//     );
//   }

//     Widget _buildCompactCategorySummary(VehicleCategory category) {
//     return Container(
//       padding: const EdgeInsets.all(12),
//       decoration: BoxDecoration(
//         color: AppColors.fleetGreen.withOpacity(0.06),
//         borderRadius: BorderRadius.circular(14),
//         border: Border.all(color: AppColors.fleetGreen.withOpacity(0.2)),
//       ),
//       child: Row(
//         children: [
//           _buildCategoryIcon(
//             category,
//             size: 40,
//             iconSize: 20,
//             fallbackColor: AppColors.fleetGreen,
//             backgroundColor: AppColors.fleetGreen.withOpacity(0.12),
//             borderRadius: 10,
//           ),
//           const SizedBox(width: 10),
//           Expanded(
//             child: Column(
//               crossAxisAlignment: CrossAxisAlignment.start,
//               children: [
//                 Text(
//                   category.displayName,
//                   style: AppTypography.labelLg.copyWith(
//                     fontWeight: FontWeight.w700,
//                     fontSize: 13,
//                   ),
//                 ),
//                 Text(
//                   '${category.code} • ${category.capacityDisplay}',
//                   style: AppTypography.bodySm.copyWith(fontSize: 11),
//                 ),
//               ],
//             ),
//           ),
//         ],
//       ),
//     );
//   }

//     Widget _buildConfirmButton(double total) {
//     final isDisabled = !_termsAccepted;

//     return GestureDetector(
//       onTap: isDisabled
//           ? null
//           : () {
//               HapticFeedback.mediumImpact();
//               _acceptPriceAndProceed();
//             },
//       child: Container(
//         height: 52,
//         decoration: BoxDecoration(
//           color: isDisabled ? AppColors.outlineVariant : AppColors.fleetGreen,
//           borderRadius: BorderRadius.circular(14),
//           boxShadow: isDisabled
//               ? []
//               : [
//                   BoxShadow(
//                     color: AppColors.fleetGreen.withOpacity(0.35),
//                     blurRadius: 14,
//                     offset: const Offset(0, 5),
//                   ),
//                 ],
//         ),
//         child: Center(
//           child: Row(
//             mainAxisAlignment: MainAxisAlignment.center,
//             children: [
//               Icon(
//                 LucideIcons.checkCircle,
//                 color: isDisabled ? AppColors.outline : Colors.white,
//                 size: 18,
//               ),
//               const SizedBox(width: 8),
//               Text(
//                 isDisabled
//                     ? 'Approve booking to confirm'
//                     : 'Confirm — ${CurrencyFormatter.formatFCFA(total)}',
//                 style: AppTypography.labelLg.copyWith(
//                   color: isDisabled ? AppColors.outline : Colors.white,
//                   fontWeight: FontWeight.w700,
//                   fontSize: 14,
//                 ),
//               ),
//             ],
//           ),
//         ),
//       ),
//     );
//   }

//     // ═══════════════════════════════════════════════════════════
//   // DRIVER STEP — Updated: waiting for driver acceptance
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildDriverStep() {
//     final l = AppLocalizations.of(context);
//     final order = widget.orderResponse;

//     return Column(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         // Status badge
//         Center(
//           child: Container(
//             padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
//             decoration: BoxDecoration(
//               color: AppColors.fleetGreen.withOpacity(0.12),
//               borderRadius: BorderRadius.circular(16),
//             ),
//             child: Row(
//               mainAxisSize: MainAxisSize.min,
//               children: [
//                 Container(
//                   width: 8,
//                   height: 8,
//                   decoration: const BoxDecoration(
//                     color: AppColors.fleetGreen,
//                     shape: BoxShape.circle,
//                   ),
//                 ),
//                 const SizedBox(width: 6),
//                 Text(
//                   l.t('booking.driverSearching'),
//                   style: AppTypography.labelMd.copyWith(
//                     color: AppColors.fleetGreen,
//                     fontWeight: FontWeight.w700,
//                     fontSize: 12,
//                   ),
//                 ),
//               ],
//             ),
//           ),
//         ),
//         const SizedBox(height: 16),

//         // Main message card
//         Container(
//           width: double.infinity,
//           padding: const EdgeInsets.all(20),
//           decoration: BoxDecoration(
//             color: AppColors.surfaceContainerLow,
//             borderRadius: BorderRadius.circular(20),
//             border: Border.all(
//               color: AppColors.outlineVariant.withOpacity(0.3),
//             ),
//             boxShadow: [
//               BoxShadow(
//                 color: AppColors.primary.withOpacity(0.04),
//                 blurRadius: 12,
//                 offset: const Offset(0, 4),
//               ),
//             ],
//           ),
//           child: Column(
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               // Searching animation/icon
//               Center(
//                 child: Container(
//                   width: 64,
//                   height: 64,
//                   decoration: BoxDecoration(
//                     color: AppColors.fleetGreen.withOpacity(0.1),
//                     shape: BoxShape.circle,
//                   ),
//                   child: const Icon(
//                     LucideIcons.search,
//                     size: 28,
//                     color: AppColors.fleetGreen,
//                   ),
//                 ),
//               ),
//               const SizedBox(height: 16),

//               // Main message
//               Text(
//                 l.t('booking.requestSentToDrivers'),
//                 style: AppTypography.headlineMd.copyWith(
//                   fontSize: 16,
//                   fontWeight: FontWeight.w700,
//                   height: 1.4,
//                 ),
//                 textAlign: TextAlign.center,
//               ),
//               const SizedBox(height: 8),
//               Text(
//                 l.t('booking.waitingForDriverConfirm'),
//                 style: AppTypography.bodyMd.copyWith(
//                   color: AppColors.onSurfaceVariant,
//                   fontSize: 14,
//                   height: 1.5,
//                 ),
//                 textAlign: TextAlign.center,
//               ),

//               const SizedBox(height: 24),
//               const Divider(height: 1, color: Color(0xFFE5EEFF)),
//               const SizedBox(height: 16),

//               // Request details section
//               Text(
//                 l.t('booking.yourRequestDetails'),
//                 style: AppTypography.labelLg.copyWith(
//                   fontWeight: FontWeight.w700,
//                   fontSize: 13,
//                 ),
//               ),
//               const SizedBox(height: 12),

//               // Route
//               _buildDetailRow(
//                 icon: LucideIcons.mapPin,
//                 label: l.t('booking.route'),
//                 value: '${order?.distanceKm.toStringAsFixed(1) ?? '--'} ${l.t('common.km')}',
//                 iconColor: AppColors.deepNavy,
//               ),
//               const SizedBox(height: 10),

//               // Duration
//               _buildDetailRow(
//                 icon: LucideIcons.clock,
//                 label: l.t('booking.estimatedDuration'),
//                 value: '${order?.durationMinutes.toStringAsFixed(0) ?? '--'} ${l.t('common.min')}',
//                 iconColor: AppColors.navOrange,
//               ),
//               const SizedBox(height: 10),

//               // Vehicle
//               _buildDetailRow(
//                 icon: LucideIcons.truck,
//                 label: l.t('booking.vehicleType'),
//                 value: widget.selectedCategory?.displayName ?? '--',
//                 iconColor: AppColors.fleetGreen,
//               ),
//               const SizedBox(height: 10),

//               // Fragility
//               _buildDetailRow(
//                 icon: LucideIcons.alertTriangle,
//                 label: l.t('booking.fragilityLevel'),
//                 value: '${widget.fragilityLevel ?? 0}/10',
//                 iconColor: _fragilityColor(widget.fragilityLevel ?? 0),
//               ),
//               const SizedBox(height: 10),

//               // Price
//               _buildDetailRow(
//                 icon: LucideIcons.creditCard,
//                 label: l.t('booking.offeredPrice'),
//                 value: CurrencyFormatter.formatFCFA(order?.price ?? 0),
//                 iconColor: AppColors.deepNavy,
//                 isPrice: true,
//               ),

//               const SizedBox(height: 16),

//               // Pickup / Delivery addresses
//               if (widget.pickup != null || widget.delivery != null) ...[
//                 const Divider(height: 1, color: Color(0xFFE5EEFF)),
//                 const SizedBox(height: 12),
//                 if (widget.pickup != null)
//                   _buildAddressRow(
//                     icon: LucideIcons.mapPin,
//                     label: l.t('booking.pickup'),
//                     address: widget.pickup!.name,
//                     iconColor: AppColors.fleetGreen,
//                   ),
//                 if (widget.pickup != null && widget.delivery != null)
//                   const SizedBox(height: 8),
//                 if (widget.delivery != null)
//                   _buildAddressRow(
//                     icon: LucideIcons.navigation,
//                     label: l.t('booking.delivery'),
//                     address: widget.delivery!.name,
//                     iconColor: AppColors.navOrange,
//                   ),
//               ],
//             ],
//           ),
//         ),

//         const SizedBox(height: 16),

//         // Subtle hint
//         Center(
//           child: Text(
//             l.t('booking.driverWillNotify'),
//             style: AppTypography.bodySm.copyWith(
//               color: AppColors.outline,
//               fontSize: 12,
//             ),
//             textAlign: TextAlign.center,
//           ),
//         ),
//       ],
//     );
//   }

//   // ── Helper: Detail row for request details ──
//   Widget _buildDetailRow({
//     required IconData icon,
//     required String label,
//     required String value,
//     required Color iconColor,
//     bool isPrice = false,
//   }) {
//     return Row(
//       children: [
//         Container(
//           width: 36,
//           height: 36,
//           decoration: BoxDecoration(
//             color: iconColor.withOpacity(0.1),
//             borderRadius: BorderRadius.circular(10),
//           ),
//           child: Icon(icon, size: 18, color: iconColor),
//         ),
//         const SizedBox(width: 12),
//         Expanded(
//           child: Column(
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               Text(
//                 label,
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.onSurfaceVariant,
//                   fontSize: 11,
//                   fontWeight: FontWeight.w500,
//                 ),
//               ),
//               const SizedBox(height: 2),
//               Text(
//                 value,
//                 style: AppTypography.labelLg.copyWith(
//                   fontSize: isPrice ? 15 : 13,
//                   fontWeight: isPrice ? FontWeight.w800 : FontWeight.w600,
//                   color: isPrice ? AppColors.fleetGreen : AppColors.onSurface,
//                 ),
//               ),
//             ],
//           ),
//         ),
//       ],
//     );
//   }

//   // ── Helper: Address row ──
//   Widget _buildAddressRow({
//     required IconData icon,
//     required String label,
//     required String address,
//     required Color iconColor,
//   }) {
//     return Row(
//       crossAxisAlignment: CrossAxisAlignment.start,
//       children: [
//         Container(
//           margin: const EdgeInsets.only(top: 2),
//           width: 36,
//           height: 36,
//           decoration: BoxDecoration(
//             color: iconColor.withOpacity(0.1),
//             borderRadius: BorderRadius.circular(10),
//           ),
//           child: Icon(icon, size: 18, color: iconColor),
//         ),
//         const SizedBox(width: 12),
//         Expanded(
//           child: Column(
//             crossAxisAlignment: CrossAxisAlignment.start,
//             children: [
//               Text(
//                 label,
//                 style: AppTypography.labelMd.copyWith(
//                   color: AppColors.onSurfaceVariant,
//                   fontSize: 11,
//                   fontWeight: FontWeight.w500,
//                 ),
//               ),
//               const SizedBox(height: 2),
//               Text(
//                 address,
//                 style: AppTypography.bodySm.copyWith(
//                   color: AppColors.onSurface,
//                   fontSize: 13,
//                   fontWeight: FontWeight.w500,
//                 ),
//                 maxLines: 2,
//                 overflow: TextOverflow.ellipsis,
//               ),
//             ],
//           ),
//         ),
//       ],
//     );
//   }

//   Widget _buildDriverMeta({
//     required IconData icon,
//     required String label,
//     required Color color,
//   }) {
//     return Expanded(
//       child: Container(
//         padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
//         decoration: BoxDecoration(
//           color: color.withOpacity(0.08),
//           borderRadius: BorderRadius.circular(10),
//         ),
//         child: Row(
//           children: [
//             Icon(icon, size: 14, color: color),
//             const SizedBox(width: 6),
//             Expanded(
//               child: Text(
//                 label,
//                 style: AppTypography.labelMd.copyWith(
//                   color: color,
//                   fontWeight: FontWeight.w700,
//                   fontSize: 11,
//                 ),
//                 maxLines: 1,
//                 overflow: TextOverflow.ellipsis,
//               ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }

//   Future<void> _makePhoneCall(String phoneNumber) async {
//     HapticFeedback.mediumImpact();
//     final Uri launchUri = Uri(scheme: 'tel', path: phoneNumber);
//     if (await canLaunchUrl(launchUri)) {
//       await launchUrl(launchUri);
//     } else {
//       if (mounted) {
//         ScaffoldMessenger.of(context).showSnackBar(
//           const SnackBar(
//             content: Text('Could not launch phone call'),
//             backgroundColor: AppColors.error,
//           ),
//         );
//       }
//     }
//   }

//   // ═══════════════════════════════════════════════════════════
//   // SHARED WIDGETS
//   // ═══════════════════════════════════════════════════════════
//   Widget _buildContinueButton(String text, VoidCallback onTap) {
//     return GestureDetector(
//       onTap: onTap,
//       child: Container(
//         height: 52,
//         decoration: BoxDecoration(
//           color: AppColors.deepNavy,
//           borderRadius: BorderRadius.circular(14),
//           boxShadow: [
//             BoxShadow(
//               color: AppColors.deepNavy.withOpacity(0.25),
//               blurRadius: 14,
//               offset: const Offset(0, 5),
//             ),
//           ],
//         ),
//         child: Center(
//           child: Row(
//             mainAxisAlignment: MainAxisAlignment.center,
//             children: [
//               Text(
//                 text,
//                 style: AppTypography.labelLg.copyWith(
//                   color: Colors.white,
//                   fontWeight: FontWeight.w700,
//                   fontSize: 14,
//                 ),
//               ),
//               const SizedBox(width: 6),
//               const Icon(LucideIcons.arrowRight, color: Colors.white, size: 16),
//             ],
//           ),
//         ),
//       ),
//     );
//   }
// }
// lib/screens/home/booking_sheet.dart
// Draggable bottom sheet with step-by-step booking flow.
// Updated: real API categories, order creation, price acceptance,
// driver tracking with polling, full-screen draggable sheet.

import 'dart:async';
import 'dart:math' show max;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/services/booking_api_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/location_utils.dart';
import '../../core/widgets/location_autocomplete_field.dart';
import '../booking/models/booking_models.dart';

enum BookingStep { welcome, locations, vehicle, fragility, pricing, driver }

class BookingSheet extends StatefulWidget {
  final LocationPlace? pickup;
  final LocationPlace? delivery;
  final List<LatLng>? routePoints;
  final VehicleCategory? selectedCategory;
  final ApiVehicle? selectedApiVehicle;
  final int? fragilityLevel;
  final OrderResponse? orderResponse;
  final ValueChanged<LocationPlace?> onPickupChanged;
  final ValueChanged<LocationPlace?> onDeliveryChanged;
  final ValueChanged<VehicleCategory?> onCategorySelected;
  final ValueChanged<ApiVehicle?> onApiVehicleSelected;
  final ValueChanged<int?> onFragilitySelected;
  final ValueChanged<OrderResponse?> onOrderResponse;
  final ValueChanged<LatLng?> onDriverPositionChanged;
  final VoidCallback onConfirmBooking;
  final VoidCallback onReset;
  final VoidCallback? onUseCurrentLocation;
  final String googleApiKey;

  const BookingSheet({
    super.key,
    this.pickup,
    this.delivery,
    this.routePoints,
    this.selectedCategory,
    this.selectedApiVehicle,
    this.fragilityLevel,
    this.orderResponse,
    required this.onPickupChanged,
    required this.onDeliveryChanged,
    required this.onCategorySelected,
    required this.onApiVehicleSelected,
    required this.onFragilitySelected,
    required this.onOrderResponse,
    required this.onDriverPositionChanged,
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

  // API state
  List<VehicleCategory> _categories = [];
  bool _categoriesLoading = false;
  String? _categoriesError;
  String? _authToken;
  bool _orderLoading = false;
  bool _acceptPriceLoading = false;
  bool _termsAccepted = false;

  // Driver tracking state
  Timer? _orderPollTimer;
  Timer? _locationPollTimer;
  DriverLocation? _driverLocation;
  DriverProfile? _driverProfile;
  bool _driverAssigned = false;
  bool _pollingOrder = false;

  // Prevent infinite didUpdateWidget loops
  bool _isUpdatingFromProps = false;
  int _propsHash = 0;

  @override
  void initState() {
    super.initState();
    _syncStepFromProps();
    _loadAuthToken();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animateSheetTo(0.50);
    });
  }

  @override
  void dispose() {
    _orderPollTimer?.cancel();
    _locationPollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadAuthToken() async {
    _authToken = await BookingApiService.getToken();
  }

  int _computePropsHash() {
    return Object.hash(
      widget.orderResponse?.id,
      widget.pickup?.id,
      widget.delivery?.id,
      widget.selectedCategory?.id,
      widget.fragilityLevel,
    );
  }

  @override
  void didUpdateWidget(covariant BookingSheet oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_isUpdatingFromProps) return;

    final newHash = _computePropsHash();
    if (newHash == _propsHash) return;
    _propsHash = newHash;

    if (widget.orderResponse != null && oldWidget.orderResponse == null) {
      if (_uiStep.index < BookingStep.pricing.index) {
        _isUpdatingFromProps = true;
        setState(() => _uiStep = BookingStep.pricing);
        _isUpdatingFromProps = false;
      }
    }

    final allCleared =
        widget.pickup == null &&
        widget.delivery == null &&
        widget.selectedCategory == null &&
        widget.fragilityLevel == null &&
        widget.orderResponse == null;

    final wasAllCleared =
        oldWidget.pickup == null &&
        oldWidget.delivery == null &&
        oldWidget.selectedCategory == null &&
        oldWidget.fragilityLevel == null &&
        oldWidget.orderResponse == null;

    if (allCleared && !wasAllCleared && _uiStep != BookingStep.welcome) {
      _isUpdatingFromProps = true;
      setState(() => _uiStep = BookingStep.welcome);
      _isUpdatingFromProps = false;
    }

    // Start polling when entering driver step
    if (_uiStep == BookingStep.driver && widget.orderResponse != null) {
      _startOrderPolling();
    }
  }

  void _syncStepFromProps() {
    _propsHash = _computePropsHash();
    if (widget.orderResponse != null) {
      _uiStep = BookingStep.pricing;
    }
  }

  // ── ORDER POLLING ──
  void _startOrderPolling() {
    if (_orderPollTimer != null) return;
    print('[BookingSheet] Starting order polling...');

    _orderPollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (widget.orderResponse == null) return;
      if (_driverAssigned) {
        _orderPollTimer?.cancel();
        return;
      }

      await _pollOrderStatus();
    });

    // Immediate first poll
    _pollOrderStatus();
  }

  Future<void> _pollOrderStatus() async {
    if (_pollingOrder || widget.orderResponse == null) return;
    _pollingOrder = true;

    try {
      final order = await BookingApiService.getOrderById(
        widget.orderResponse!.id,
      );
      print(
        '[BookingSheet] Order status: ${order.status}, driverId: ${order.driverId}',
      );

      if (order.status == 'DRIVER_ASSIGNED' && order.driverId != null) {
        _orderPollTimer?.cancel();

        // Fetch driver profile
        final profile = await BookingApiService.getDriverProfile(
          order.driverId!,
        );

        // Fetch driver location and START location polling
        _startLocationPolling(order.driverId!);

        if (mounted) {
          setState(() {
            _driverAssigned = true;
            _driverProfile = profile;
          });
          _collapseSheetToBottom();
        }

        // Notify parent of updated order (so HomeScreen updates its _orderResponse too)
        widget.onOrderResponse(order);
      }
    } catch (e) {
      print('[BookingSheet] Order poll error: $e');
    } finally {
      _pollingOrder = false;
    }
  }

  // ── LOCATION POLLING ──
  void _startLocationPolling(String driverId) {
    _locationPollTimer?.cancel();
    print('[BookingSheet] Starting location polling for driver: $driverId');

    _locationPollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      await _pollDriverLocation(driverId);
    });

    // Immediate first fetch
    _pollDriverLocation(driverId);
  }

  Future<void> _pollDriverLocation(String driverId) async {
    try {
      final location = await BookingApiService.getDriverLocation(driverId);
      if (location != null && mounted) {
        setState(() => _driverLocation = location);
        // THIS is what moves the marker on the map:
        widget.onDriverPositionChanged(location.latLng);
        print(
          '[BookingSheet] Driver location updated: ${location.latitude}, ${location.longitude}',
        );
      }
    } catch (e) {
      print('[BookingSheet] Location poll error: $e');
    }
  }

  void _collapseSheetToBottom() {
    _sheetController.animateTo(
      0.12,  // Small peek at bottom (or 0.0 to hide completely)
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
  }

  // Future<void> _pollDriverLocation(String driverId) async {
  //   try {
  //     final location = await BookingApiService.getDriverLocation(driverId);
  //     if (location != null && mounted) {
  //       setState(() => _driverLocation = location);
  //       widget.onDriverPositionChanged(location.latLng);
  //       print(
  //         '[BookingSheet] Driver location updated: ${location.latitude}, ${location.longitude}',
  //       );
  //     }
  //   } catch (e) {
  //     print('[BookingSheet] Location poll error: $e');
  //   }
  // }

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
        _animateSheetTo(0.55);
        _fetchCategoriesIfNeeded();
        break;
      case BookingStep.fragility:
        _animateSheetTo(0.50);
        break;
      case BookingStep.pricing:
        _animateSheetTo(0.55);
        break;
      case BookingStep.driver:
        _animateSheetTo(0.45);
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
        return 0.55;
      case BookingStep.fragility:
        return 0.50;
      case BookingStep.pricing:
        return 0.55;
      case BookingStep.driver:
        return 0.45;
    }
  }

  double _getMaxChildSize() => 1.0;

  Future<void> _fetchCategoriesIfNeeded() async {
    if (_categories.isNotEmpty || _categoriesLoading) return;
    setState(() {
      _categoriesLoading = true;
      _categoriesError = null;
    });
    try {
      final list = await BookingApiService.getVehicleCategories();
      if (mounted) {
        setState(() {
          _categories = list;
          _categoriesLoading = false;
        });
      }
    } catch (e) {
      print('[BookingSheet] Error fetching categories: $e');
      if (mounted) {
        setState(() {
          _categoriesError = e.toString();
          _categoriesLoading = false;
        });
      }
    }
  }

  Future<void> _createOrderAndProceed() async {
    if (widget.pickup == null ||
        widget.delivery == null ||
        widget.selectedCategory == null)
      return;
    setState(() => _orderLoading = true);
    try {
      final order = await BookingApiService.createOrder(
        pickupLat: widget.pickup!.latLng.latitude,
        pickupLng: widget.pickup!.latLng.longitude,
        dropoffLat: widget.delivery!.latLng.latitude,
        dropoffLng: widget.delivery!.latLng.longitude,
        vehicleTypeId: widget.selectedCategory!.id,
        fragility: widget.fragilityLevel ?? 0,
      );
      widget.onOrderResponse(order);
      if (mounted) {
        setState(() => _orderLoading = false);
        _goToStep(BookingStep.pricing);
      }
    } on BookingApiException catch (e) {
      print(
        '[BookingSheet] BookingApiException: ${e.userMessage} (status: ${e.statusCode}, raw: ${e.rawError})',
      );
      if (mounted) {
        setState(() => _orderLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  LucideIcons.alertCircle,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    e.userMessage,
                    style: AppTypography.bodyMd.copyWith(
                      color: Colors.white,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            margin: const EdgeInsets.all(16),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: _createOrderAndProceed,
            ),
          ),
        );
      }
    } catch (e) {
      print('[BookingSheet] Unexpected error: $e');
      if (mounted) {
        setState(() => _orderLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(LucideIcons.wifi, color: Colors.white, size: 18),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'An unexpected error occurred. Please try again.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            margin: const EdgeInsets.all(16),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: _createOrderAndProceed,
            ),
          ),
        );
      }
    }
  }

  Future<void> _acceptPriceAndProceed() async {
    if (widget.orderResponse == null || !_termsAccepted) return;
    setState(() => _acceptPriceLoading = true);
    try {
      final result = await BookingApiService.acceptPrice(
        widget.orderResponse!.id,
      );
      widget.onOrderResponse(result);
      if (mounted) {
        setState(() => _acceptPriceLoading = false);
        widget.onConfirmBooking();
        _goToStep(
          BookingStep.driver,
        ); // This triggers didUpdateWidget → _startOrderPolling
      }
    } on BookingApiException catch (e) {
      print(
        '[BookingSheet] BookingApiException accepting price: ${e.userMessage}',
      );
      if (mounted) {
        setState(() => _acceptPriceLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  LucideIcons.alertCircle,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    e.userMessage,
                    style: AppTypography.bodyMd.copyWith(
                      color: Colors.white,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            margin: const EdgeInsets.all(16),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: _acceptPriceAndProceed,
            ),
          ),
        );
      }
    } catch (e) {
      print('[BookingSheet] Error accepting price: $e');
      if (mounted) {
        setState(() => _acceptPriceLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to confirm booking: $e'),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    }
  }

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
          snapSizes: [_getMinChildSize(), 0.75, _getMaxChildSize()],
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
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
                  if (_uiStep != BookingStep.driver) _buildStepIndicator(),

                  // Content
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      children: [
                        const SizedBox(height: 4),
                        _buildStepContent(),
                        SizedBox(
                          height: MediaQuery.of(context).padding.bottom + 16,
                        ),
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
                color:
                    stepIndex < activeIndex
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
              color:
                  isCompleted || isCurrent
                      ? AppColors.fleetGreen
                      : AppColors.surfaceContainer,
              shape: BoxShape.circle,
              border: Border.all(
                color:
                    isCompleted || isCurrent
                        ? AppColors.fleetGreen
                        : AppColors.outlineVariant,
                width: 2,
              ),
            ),
            child: Center(
              child:
                  isCompleted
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
        return _driverAssigned
            ? _buildDriverDetailStep()
            : _buildDriverSearchingStep();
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

  // ── Category icon with auth header ──
  Widget _buildCategoryIcon(
    VehicleCategory category, {
    double size = 36,
    double iconSize = 18,
    Color? fallbackColor,
    Color? backgroundColor,
    double borderRadius = 10,
  }) {
    final bg = backgroundColor ?? AppColors.fleetGreen.withOpacity(0.12);
    final fallback = fallbackColor ?? AppColors.deepNavy;

    if (category.iconUrl == null || category.iconUrl!.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        child: Icon(LucideIcons.truck, color: fallback, size: iconSize),
      );
    }

    final filename = category.iconUrl!.split('/').last;
    final imageUrl =
        'https://tvs.digitalissa.com/api/vehicules/vehicule-categories/icons/$filename';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.network(
          imageUrl,
          headers:
              _authToken != null
                  ? {'Authorization': 'Bearer $_authToken'}
                  : null,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return Icon(LucideIcons.truck, color: fallback, size: iconSize);
          },
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // VEHICLE STEP — CATEGORIES + VEHICLES
  // ═══════════════════════════════════════════════════════════
  Widget _buildVehicleStep() {
    final l = AppLocalizations.of(context);
    final categories = _categories;

    if (_categoriesLoading) {
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.fleetGreen),
        ),
      );
    }

    if (_categoriesError != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Column(
          children: [
            Icon(
              LucideIcons.alertTriangle,
              size: 40,
              color: AppColors.navOrange,
            ),
            const SizedBox(height: 12),
            Text(
              'Failed to load vehicles',
              style: AppTypography.bodyMd.copyWith(color: AppColors.error),
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _fetchCategoriesIfNeeded,
              child: Text(
                'Retry',
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.fleetGreen,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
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
        _buildCompactRouteSummary(),
        const SizedBox(height: 10),
        AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          child:
              widget.selectedCategory != null
                  ? _buildCompactExpandedDetails(widget.selectedCategory!)
                  : const SizedBox.shrink(),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 120,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];
              final isSelected = widget.selectedCategory?.id == category.id;
              return _buildCompactHorizontalCard(
                category: category,
                isSelected: isSelected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  widget.onCategorySelected(isSelected ? null : category);
                  if (!isSelected) {
                    widget.onApiVehicleSelected(null);
                  }
                },
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child:
              widget.selectedApiVehicle != null
                  ? _buildContinueButton(
                    'Continue to Fragility',
                    () => _goToStep(BookingStep.fragility),
                  )
                  : widget.selectedCategory != null
                  ? Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Center(
                      child: Text(
                        'Select an available vehicle above to continue',
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.navOrange,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                  : const SizedBox.shrink(),
        ),
      ],
    );
  }

  // ── Compact Expanded Details ──
  Widget _buildCompactExpandedDetails(VehicleCategory category) {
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
          Row(
            children: [
              _buildCategoryIcon(
                category,
                size: 36,
                iconSize: 18,
                fallbackColor: AppColors.fleetGreen,
                backgroundColor: AppColors.fleetGreen.withOpacity(0.12),
                borderRadius: 10,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.displayName,
                      style: AppTypography.labelLg.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${category.code} • ${category.capacityDisplay}',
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Tarif de base',
                      style: AppTypography.labelMd.copyWith(
                        color: Colors.white.withOpacity(0.7),
                        fontWeight: FontWeight.w500,
                        fontSize: 8,
                      ),
                    ),
                    Text(
                      '${category.tarifBase.toStringAsFixed(0)} FCFA',
                      style: AppTypography.labelMd.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1, color: Color(0xFFE5EEFF)),
          const SizedBox(height: 8),
          Text(
            category.displayDescription,
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurface,
              height: 1.4,
              fontSize: 12,
            ),
          ),
          if (category.vehicules.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Available vehicles',
              style: AppTypography.labelMd.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 70,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: category.vehicules.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final v = category.vehicules[index];
                  final isSelected = widget.selectedApiVehicle?.id == v.id;
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      widget.onApiVehicleSelected(isSelected ? null : v);
                    },
                    child: Container(
                      width: 140,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color:
                            isSelected
                                ? AppColors.fleetGreen.withOpacity(0.08)
                                : AppColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color:
                              isSelected
                                  ? AppColors.fleetGreen
                                  : AppColors.outlineVariant.withOpacity(0.3),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            v.displayName,
                            style: AppTypography.labelMd.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            v.immatriculation,
                            style: AppTypography.bodySm.copyWith(
                              fontSize: 9,
                              color: AppColors.onSurfaceVariant,
                            ),
                          ),
                          if (isSelected)
                            Row(
                              children: [
                                const Icon(
                                  LucideIcons.check,
                                  size: 10,
                                  color: AppColors.fleetGreen,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Selected',
                                  style: AppTypography.labelMd.copyWith(
                                    fontSize: 9,
                                    color: AppColors.fleetGreen,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          if (category.vehicules.isEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.navOrange.withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.navOrange.withOpacity(0.2)),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.alertTriangle,
                    size: 14,
                    color: AppColors.navOrange,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No vehicles available in this category right now.',
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.navOrange,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Compact Horizontal Category Card ──
  Widget _buildCompactHorizontalCard({
    required VehicleCategory category,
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
          color:
              isSelected
                  ? AppColors.fleetGreen.withOpacity(0.08)
                  : AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color:
                isSelected
                    ? AppColors.fleetGreen
                    : AppColors.outlineVariant.withOpacity(0.25),
            width: isSelected ? 2 : 1,
          ),
          boxShadow:
              isSelected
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
            _buildCategoryIcon(
              category,
              size: 36,
              iconSize: 18,
              fallbackColor: AppColors.deepNavy,
              backgroundColor:
                  isSelected
                      ? AppColors.fleetGreen.withOpacity(0.12)
                      : AppColors.surfaceContainerHigh,
              borderRadius: 10,
            ),
            const SizedBox(height: 4),
            Text(
              category.nom,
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
              category.code,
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
              child:
                  isSelected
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
    final distance =
        widget.pickup != null && widget.delivery != null
            ? calculateDistanceKm(
              widget.pickup!.latLng,
              widget.delivery!.latLng,
            )
            : 0.0;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.deepNavy.withOpacity(0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.deepNavy.withOpacity(0.08)),
      ),
      child: Row(
        children: [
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
        _orderLoading
            ? Container(
              height: 52,
              alignment: Alignment.center,
              child: const CircularProgressIndicator(
                color: AppColors.fleetGreen,
                strokeWidth: 3,
              ),
            )
            : _buildContinueButton(
              'Continue to Pricing',
              _createOrderAndProceed,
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
    final order = widget.orderResponse;
    final l = AppLocalizations.of(context);

    if (order == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final distance = order.distanceKm;
    final duration = order.durationMinutes;
    final price = order.price;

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
        _buildPriceCard(price, distance, duration),
        const SizedBox(height: 16),
        _buildCompactRouteSummary(),
        const SizedBox(height: 16),
        if (widget.selectedCategory != null)
          _buildCompactCategorySummary(widget.selectedCategory!),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _fragilityColor(
              widget.fragilityLevel ?? 0,
            ).withOpacity(0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _fragilityColor(
                widget.fragilityLevel ?? 0,
              ).withOpacity(0.2),
            ),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.alertTriangle,
                size: 18,
                color: _fragilityColor(widget.fragilityLevel ?? 0),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Fragility level: ${widget.fragilityLevel ?? 0}/10',
                  style: AppTypography.labelMd.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _acceptPriceLoading
            ? Container(
              height: 52,
              alignment: Alignment.center,
              child: const CircularProgressIndicator(
                color: AppColors.fleetGreen,
                strokeWidth: 3,
              ),
            )
            : Column(
              children: [
                GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() => _termsAccepted = !_termsAccepted);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          _termsAccepted
                              ? AppColors.fleetGreen.withOpacity(0.06)
                              : AppColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color:
                            _termsAccepted
                                ? AppColors.fleetGreen.withOpacity(0.3)
                                : AppColors.outlineVariant.withOpacity(0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: Checkbox(
                            value: _termsAccepted,
                            onChanged: (value) {
                              HapticFeedback.lightImpact();
                              setState(() => _termsAccepted = value ?? false);
                            },
                            activeColor: AppColors.fleetGreen,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'I have read and approve the booking details',
                            style: AppTypography.bodySm.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color:
                                  _termsAccepted
                                      ? AppColors.onSurface
                                      : AppColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _buildConfirmButton(price),
              ],
            ),
      ],
    );
  }

  Widget _buildPriceCard(double price, double distance, double duration) {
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
            tween: Tween<double>(begin: 0.0, end: price),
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
            '${distance.toStringAsFixed(1)} km • ${duration.toStringAsFixed(0)} min • ${widget.selectedCategory?.nom ?? ''}',
            style: AppTypography.bodySm.copyWith(
              color: Colors.white.withOpacity(0.6),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactCategorySummary(VehicleCategory category) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.fleetGreen.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.fleetGreen.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          _buildCategoryIcon(
            category,
            size: 40,
            iconSize: 20,
            fallbackColor: AppColors.fleetGreen,
            backgroundColor: AppColors.fleetGreen.withOpacity(0.12),
            borderRadius: 10,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  category.displayName,
                  style: AppTypography.labelLg.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '${category.code} • ${category.capacityDisplay}',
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
    final isDisabled = !_termsAccepted;

    return GestureDetector(
      onTap:
          isDisabled
              ? null
              : () {
                HapticFeedback.mediumImpact();
                _acceptPriceAndProceed();
              },
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: isDisabled ? AppColors.outlineVariant : AppColors.fleetGreen,
          borderRadius: BorderRadius.circular(14),
          boxShadow:
              isDisabled
                  ? []
                  : [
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
              Icon(
                LucideIcons.checkCircle,
                color: isDisabled ? AppColors.outline : Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                isDisabled
                    ? 'Approve booking to confirm'
                    : 'Confirm — ${CurrencyFormatter.formatFCFA(total)}',
                style: AppTypography.labelLg.copyWith(
                  color: isDisabled ? AppColors.outline : Colors.white,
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
  // DRIVER SEARCHING STEP (waiting for assignment)
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverSearchingStep() {
    final l = AppLocalizations.of(context);
    final order = widget.orderResponse;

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
                  l.t('booking.driverSearching'),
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
          width: double.infinity,
          padding: const EdgeInsets.all(20),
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
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.search,
                    size: 28,
                    color: AppColors.fleetGreen,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                l.t('booking.requestSentToDrivers'),
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                l.t('booking.waitingForDriverConfirm'),
                style: AppTypography.bodyMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontSize: 14,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              const Divider(height: 1, color: Color(0xFFE5EEFF)),
              const SizedBox(height: 16),
              Text(
                l.t('booking.yourRequestDetails'),
                style: AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              _buildDetailRow(
                icon: LucideIcons.mapPin,
                label: l.t('booking.route'),
                value:
                    '${order?.distanceKm.toStringAsFixed(1) ?? '--'} ${l.t('common.km')}',
                iconColor: AppColors.deepNavy,
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.clock,
                label: l.t('booking.estimatedDuration'),
                value:
                    '${order?.durationMinutes.toStringAsFixed(0) ?? '--'} ${l.t('common.min')}',
                iconColor: AppColors.navOrange,
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.truck,
                label: l.t('booking.vehicleType'),
                value: widget.selectedCategory?.displayName ?? '--',
                iconColor: AppColors.fleetGreen,
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.alertTriangle,
                label: l.t('booking.fragilityLevel'),
                value: '${widget.fragilityLevel ?? 0}/10',
                iconColor: _fragilityColor(widget.fragilityLevel ?? 0),
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.creditCard,
                label: l.t('booking.offeredPrice'),
                value: CurrencyFormatter.formatFCFA(order?.price ?? 0),
                iconColor: AppColors.deepNavy,
                isPrice: true,
              ),
              const SizedBox(height: 16),
              if (widget.pickup != null || widget.delivery != null) ...[
                const Divider(height: 1, color: Color(0xFFE5EEFF)),
                const SizedBox(height: 12),
                if (widget.pickup != null)
                  _buildAddressRow(
                    icon: LucideIcons.mapPin,
                    label: l.t('booking.pickup'),
                    address: widget.pickup!.name,
                    iconColor: AppColors.fleetGreen,
                  ),
                if (widget.pickup != null && widget.delivery != null)
                  const SizedBox(height: 8),
                if (widget.delivery != null)
                  _buildAddressRow(
                    icon: LucideIcons.navigation,
                    label: l.t('booking.delivery'),
                    address: widget.delivery!.name,
                    iconColor: AppColors.navOrange,
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            l.t('booking.driverWillNotify'),
            style: AppTypography.bodySm.copyWith(
              color: AppColors.outline,
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // DRIVER DETAIL STEP — shown when driver is assigned
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverDetailStep() {
    final l = AppLocalizations.of(context);
    final order = widget.orderResponse;
    final profile = _driverProfile;
    final location = _driverLocation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Status badge — Driver assigned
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
                  'Driver assigned',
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

        // Driver info card
        Container(
          width: double.infinity,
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
              // Driver avatar + name
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.fleetGreen.withOpacity(0.12),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.fleetGreen.withOpacity(0.3),
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child:
                          profile?.displayName.isNotEmpty == true
                              ? Text(
                                profile!.displayName
                                    .substring(0, 1)
                                    .toUpperCase(),
                                style: AppTypography.headlineLg.copyWith(
                                  color: AppColors.fleetGreen,
                                  fontWeight: FontWeight.w800,
                                ),
                              )
                              : const Icon(
                                LucideIcons.user,
                                color: AppColors.fleetGreen,
                                size: 24,
                              ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile?.displayName ?? 'Your Driver',
                          style: AppTypography.headlineMd.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (profile?.phone != null)
                          Text(
                            profile!.phone!,
                            style: AppTypography.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: Color(0xFFE5EEFF)),
              const SizedBox(height: 14),

              // Call driver button
              GestureDetector(
                onTap:
                    profile?.phone != null
                        ? () => _makePhoneCall(profile!.phone!)
                        : null,
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.fleetGreen.withOpacity(0.25),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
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
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Call Driver',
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
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Live location status
        if (location != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.fleetGreen.withOpacity(0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.fleetGreen.withOpacity(0.2)),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    LucideIcons.navigation,
                    size: 18,
                    color: AppColors.fleetGreen,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Driver location live',
                        style: AppTypography.labelMd.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Lat: ${location.latitude.toStringAsFixed(5)}, Lng: ${location.longitude.toStringAsFixed(5)}',
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppColors.fleetGreen,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 16),

        // Order details
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.deepNavy.withOpacity(0.03),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.deepNavy.withOpacity(0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Trip Details',
                style: AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              _buildDetailRow(
                icon: LucideIcons.mapPin,
                label: l.t('booking.route'),
                value:
                    '${order?.distanceKm.toStringAsFixed(1) ?? '--'} ${l.t('common.km')}',
                iconColor: AppColors.deepNavy,
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.clock,
                label: l.t('booking.estimatedDuration'),
                value:
                    '${order?.durationMinutes.toStringAsFixed(0) ?? '--'} ${l.t('common.min')}',
                iconColor: AppColors.navOrange,
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.creditCard,
                label: l.t('booking.offeredPrice'),
                value: CurrencyFormatter.formatFCFA(order?.price ?? 0),
                iconColor: AppColors.deepNavy,
                isPrice: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Helper: Detail row ──
  Widget _buildDetailRow({
    required IconData icon,
    required String label,
    required String value,
    required Color iconColor,
    bool isPrice = false,
  }) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: AppTypography.labelLg.copyWith(
                  fontSize: isPrice ? 15 : 13,
                  fontWeight: isPrice ? FontWeight.w800 : FontWeight.w600,
                  color: isPrice ? AppColors.fleetGreen : AppColors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Helper: Address row ──
  Widget _buildAddressRow({
    required IconData icon,
    required String label,
    required String address,
    required Color iconColor,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 2),
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                address,
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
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
          const SnackBar(
            content: Text('Could not launch phone call'),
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
              const Icon(LucideIcons.arrowRight, color: Colors.white, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}
