// lib/screens/booking/booking_screen.dart
// Main booking flow orchestrator — thin, delegates to steps and widgets.

import 'package:client_app/core/localization/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/main_layout.dart';
import '../home_screen.dart';
import '../profile_screen.dart';
import 'models/booking_models.dart';
import 'steps/confirmation_step.dart';
import 'steps/driver_step.dart';
import 'steps/items_step.dart';
import 'steps/pricing_step.dart';
import 'steps/vehicle_step.dart';
import 'widgets/bottom_action_bar.dart';
import 'widgets/stepper_header.dart';

class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key});

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen>
    with TickerProviderStateMixin {
  int _currentStep = 0;
  final BookingState _booking = BookingState();
  final PageController _pageController = PageController();
  bool _isLoading = false;

  List<String> get _stepTitles {
    final l = AppLocalizations.of(context);
    return [
      l.t('booking.bookingSteps.0'),
      l.t('booking.bookingSteps.1'),
      l.t('booking.bookingSteps.2'),
      l.t('booking.bookingSteps.3'),
      l.t('booking.bookingSteps.4'),
    ];
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToStep(int step) {
    if (step < 0 || step > 4) return;
    HapticFeedback.lightImpact();
    setState(() => _currentStep = step);
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOutCubic,
    );
  }

  bool get _canProceed {
    switch (_currentStep) {
      case 0:
        return _booking.selectedVehicle != null;
      case 1:
        return _booking.selectedDriver != null;
      case 2:
        return _booking.items.isNotEmpty &&
            _booking.items.every((i) => i.name.trim().isNotEmpty);
      case 3:
        return _booking.pickupLocation.isNotEmpty &&
            _booking.deliveryLocation.isNotEmpty;
      case 4:
        return true;
      default:
        return false;
    }
  }

  double _calculatePrice() {
    if (_booking.selectedVehicle == null) return 0;
    final base = (_booking.selectedVehicle!.minPrice +
            _booking.selectedVehicle!.maxPrice) /
        2;
    final driverDistFactor =
        1 + (_booking.selectedDriver?.distanceKm ?? 0) * 0.05;
    final deliveryDist = _booking.pickupToDeliveryDistanceKm ?? 5.0;
    final deliveryFactor = 1 + deliveryDist * 0.1;
    final itemCount =
        _booking.items.fold<int>(0, (sum, i) => sum + i.quantity);
    final itemFactor = 1 + (itemCount - 1) * 0.15;
    final fragileFactor = _booking.items.any((i) => i.isFragile) ? 1.2 : 1.0;
    return base * driverDistFactor * deliveryFactor * itemFactor * fragileFactor;
  }

  List<Map<String, dynamic>> _getSavingsTips() {
    final l = AppLocalizations.of(context);
    final tips = <Map<String, dynamic>>[];
    final price = _calculatePrice();

    if (_booking.selectedDriver != null &&
        _booking.selectedDriver!.distanceKm > 3) {
      tips.add({
        'icon': LucideIcons.mapPin,
        'title': l.t('booking.savingsCloserDriver'),
        'saving': '~${CurrencyFormatter.formatCompact(price * 0.15)}',
      });
    }
    if (_booking.items.length > 3) {
      tips.add({
        'icon': LucideIcons.package,
        'title': l.t('booking.savingsReduceItems'),
        'saving': '~${CurrencyFormatter.formatCompact(price * 0.1)}',
      });
    }
    if (_booking.selectedVehicle != null &&
        _booking.selectedVehicle!.type != 'Small') {
      tips.add({
        'icon': LucideIcons.truck,
        'title': l.t('booking.savingsSmallerVehicle'),
        'saving': '~${CurrencyFormatter.formatCompact(price * 0.2)}',
      });
    }
    tips.add({
      'icon': LucideIcons.clock,
      'title': l.t('booking.savingsFlexibleTime'),
      'saving': '~${CurrencyFormatter.formatCompact(price * 0.08)}',
    });
    return tips;
  }

  void _handleNavTap(BuildContext context, int index, String routeName) {
    final l = AppLocalizations.of(context);
    if (index == 2) return;
    Widget? targetScreen;
    switch (routeName) {
      case '/home':
        targetScreen = const HomeScreen();
        break;
      case '/search':
        _showToast('${l.t('navigation.search')} ${l.t('common.comingSoon')}');
        return;
      case '/bookings':
        return;
      case '/messages':
         _showToast('${l.t('navigation.messages')} ${l.t('common.comingSoon')}');
        return;
      case '/profile':
        targetScreen = const ProfileScreen();
        break;
    }
    if (targetScreen != null) {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          pageBuilder: (_, animation, __) => targetScreen!,
          transitionsBuilder: (_, animation, __, child) =>
              FadeTransition(opacity: animation, child: child),
          transitionDuration: const Duration(milliseconds: 200),
        ),
      );
    }
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.deepNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _onConfirm() {
    final l = AppLocalizations.of(context);
    _showToast(l.t('booking.bookingConfirmed'));
    Future.delayed(const Duration(seconds: 1), () {
      _goToStep(0);
      setState(() {
        _booking.selectedVehicle = null;
        _booking.selectedDriver = null;
        _booking.items.clear();
        _booking.pickupLocation = '';
        _booking.deliveryLocation = '';
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return MainLayout(
      currentNavIndex: 2,
      backgroundColor: AppColors.background,
      onNavTap: (index, route) => _handleNavTap(context, index, route),
      body: Column(
        children: [
          StepperHeader(
            currentStep: _currentStep,
            stepTitles: _stepTitles,
            onBack: () => _goToStep(_currentStep - 1),
          ),
          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                VehicleStep(
                  booking: _booking,
                  onVehicleSelected: (v) =>
                      setState(() => _booking.selectedVehicle = v),
                ),
                DriverStep(
                  booking: _booking,
                  onDriverSelected: (d) =>
                      setState(() => _booking.selectedDriver = d),
                ),
                ItemsStep(
                  booking: _booking,
                  onItemsChanged: () => setState(() {}),
                ),
                PricingStep(
                  booking: _booking,
                  calculatePrice: _calculatePrice,
                  savingsTips: _getSavingsTips(),
                  onPickupChanged: (v) => _booking.pickupLocation = v,
                  onDeliveryChanged: (v) => _booking.deliveryLocation = v,
                ),
                ConfirmationStep(
                  booking: _booking,
                  price: _calculatePrice(),
                  onConfirm: _onConfirm,
                ),
              ],
            ),
          ),
          BottomActionBar(
            currentStep: _currentStep,
            totalSteps: _stepTitles.length,
            canProceed: _canProceed,
            isLoading: _isLoading,
            onBack: () => _goToStep(_currentStep - 1),
            onContinue: () {
              if (_currentStep == 4) {
                _onConfirm();
              } else {
                _goToStep(_currentStep + 1);
              }
            },
          ),
        ],
      ),
    );
  }
}