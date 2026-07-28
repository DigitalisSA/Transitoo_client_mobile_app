// lib/screens/home_screen.dart
// Map-first home screen with bottom booking sheet.
// Uses Google Maps with real-time marker updates.
// FULLY LOCALIZED.

import 'dart:async';
import 'dart:math' show max;
import 'package:client_app/core/services/booking_api_service.dart';
import 'package:client_app/core/services/notification_service.dart';
import 'package:client_app/core/services/notification_socket_service.dart';
import 'package:client_app/core/services/websocket_service.dart';
import 'package:client_app/screens/messages_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
import '../core/services/user_service.dart';
import '../core/theme/app_colors.dart';
import '../core/utils/location_utils.dart';
import '../core/widgets/main_layout.dart';
import '../core/widgets/map_overlay.dart';
import '../screens/booking/models/booking_models.dart';
import 'home/booking_sheet.dart';
import 'profile_screen.dart';

// ── Replace with your actual Google Maps API key ──
const String _kGoogleApiKey = 'AIzaSyCyg4kMtbHgQusVM3Wen9j5AsYkuogayI0';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  String _userFirstName = '';
  String? _avatarUrl;
  bool _isLoading = true;

  int _unreadNotificationCount = 0;
  StreamSubscription? _notificationSub;
  StreamSubscription? _orderAcceptedSub;

  // Booking state
  LocationPlace? _pickup;
  LocationPlace? _delivery;
  VehicleCategory? _selectedCategory;
  ApiVehicle? _selectedApiVehicle;
  int? _fragilityLevel;
  OrderResponse? _orderResponse;
  List<LatLng> _routePoints = [];
  bool _showUserLocationOnMap = false;

  // Driver tracking state
  LatLng? _driverPosition;

  // Animation
  late AnimationController _headerFadeController;
  late Animation<double> _headerFade;

  @override
  void initState() {
    super.initState();
    _loadUserData();
    _initSockets();
    _initOrderAcceptedListener();

    _headerFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _headerFade = CurvedAnimation(
      parent: _headerFadeController,
      curve: Curves.easeOut,
    );
    _headerFadeController.forward();
  }


  // ── NEW: Listen for driver acceptance via Socket ──
  void _initOrderAcceptedListener() {
    _orderAcceptedSub = NotificationSocketService.instance.orderAcceptedStream.listen((data) {
      print('[HomeScreen] 🚗 Driver accepted order via Socket!');
      
      final orderId = data['orderId']?.toString() ?? data['metadata']?['orderId']?.toString();
      if (orderId == null || orderId.isEmpty) {
        print('[HomeScreen] No orderId in socket payload');
        return;
      }

      // Only refresh if we have an active order with matching ID
      if (_orderResponse?.id == orderId) {
        _forceRefreshOrderAndDriver(orderId);
      }
    });
  }

  Future<void> _forceRefreshOrderAndDriver(String orderId) async {
    try {
      // 1. Fetch fresh order details
      final order = await BookingApiService.getOrderById(orderId);
      print('[HomeScreen] Refreshed order: ${order.status}, driverId: ${order.driverId}');

      // 2. Update order response (triggers BookingSheet didUpdateWidget)
      setState(() => _orderResponse = order);

      // 3. If driver assigned, fetch profile and location immediately
      if (order.driverId != null) {
        // Fetch driver profile
        final profile = await BookingApiService.getDriverProfile(order.driverId!);
        print('[HomeScreen] Driver profile: ${profile?.displayName}');

        // Fetch driver location
        final location = await BookingApiService.getDriverLocation(order.driverId!);
        print('[HomeScreen] Driver location: ${location?.latitude}, ${location?.longitude}');

        if (mounted) {
          setState(() {
            if (location != null) {
              _driverPosition = location.latLng;
            }
          });
        }
      }
    } catch (e) {
      print('[HomeScreen] Force refresh error: $e');
    }
  }

  Future<void> _initSockets() async {
    try {
      await WebSocketService.connect();
      print('[HomeScreen] ✅ Client socket (TCS) connected');

      await NotificationService.instance.initialize();
      print('[HomeScreen] ✅ Notification service (TNOT) connected');

      _notificationSub = NotificationService.instance.historyStream.listen((history) {
        if (!mounted) return;
        setState(() {
          _unreadNotificationCount = history.where((n) => n['read'] != true).length;
        });
      });
    } catch (e) {
      print('[HomeScreen] Socket init failed: $e');
    }
  }

  Future<void> _loadUserData() async {
    final result = await AuthService.getCurrentUser();
    if (result['success'] == true && mounted) {
      final user = result['data']['user'] as Map<String, dynamic>;
      setState(() {
        _userFirstName = user['first_name'] ?? '';
        _avatarUrl = user['avatar_url'];
        _isLoading = false;
      });
      return;
    }

    final firstName = await UserService.getFirstName();
    if (mounted) {
      setState(() {
        _userFirstName = firstName ?? '';
        _isLoading = false;
      });
    }
  }

  String _getGreeting(AppLocalizations l) {
    final hour = DateTime.now().hour;
    if (hour < 12) return l.t('home.greetingMorning');
    if (hour < 17) return l.t('home.greetingAfternoon');
    return l.t('home.greetingEvening');
  }

  // ── Booking Flow Handlers ──

  void _onPickupChanged(LocationPlace? place) {
    setState(() {
      _pickup = place;
      if (_pickup == null) {
        _routePoints = [];
        _selectedCategory = null;
        _selectedApiVehicle = null;
        _fragilityLevel = null;
        _orderResponse = null;
        _driverPosition = null;
      }
    });
    _maybeUpdateRoute();
  }

  void _onDeliveryChanged(LocationPlace? place) {
    setState(() {
      _delivery = place;
      if (_delivery == null) {
        _routePoints = [];
        _selectedCategory = null;
        _selectedApiVehicle = null;
        _fragilityLevel = null;
        _orderResponse = null;
        _driverPosition = null;
      }
    });
    _maybeUpdateRoute();
  }

  Future<void> _maybeUpdateRoute() async {
    if (_pickup == null || _delivery == null) {
      if (mounted) {
        setState(() {
          _routePoints = [];
        });
      }
      return;
    }

    final route = await fetchRealRoute(
      _pickup!.latLng,
      _delivery!.latLng,
      _kGoogleApiKey,
    );

    if (!mounted) return;

    setState(() {
      _routePoints = route;
    });
  }

  void _onCategorySelected(VehicleCategory? category) {
    setState(() {
      _selectedCategory = category;
      _selectedApiVehicle = null;
      if (category == null) {
        _orderResponse = null;
        _driverPosition = null;
      }
    });
  }

  void _onApiVehicleSelected(ApiVehicle? vehicle) {
    setState(() => _selectedApiVehicle = vehicle);
  }

  void _onFragilitySelected(int? level) {
    setState(() => _fragilityLevel = level);
  }

  void _onOrderResponse(OrderResponse? response) {
    setState(() => _orderResponse = response);
    // If driver is assigned but no position yet, use pickup as fallback
    if (response?.driverId != null && _driverPosition == null) {
      // Don't set fallback — wait for real location from polling
    }
  }

  void _onDriverPositionChanged(LatLng? position) {
    if (mounted && position != null) {
      setState(() {
        _driverPosition = position;
      });
    }
  }

  void _onConfirmBooking() {
    HapticFeedback.mediumImpact();
    setState(() => _isLoading = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _isLoading = false);
    });
  }

  void _onReset() {
    HapticFeedback.lightImpact();
    setState(() {
      _pickup = null;
      _delivery = null;
      _selectedCategory = null;
      _selectedApiVehicle = null;
      _fragilityLevel = null;
      _orderResponse = null;
      _routePoints = [];
      _showUserLocationOnMap = false;
      _driverPosition = null;
    });
  }

  // ── Navigation ──

  void _handleNavTap(BuildContext context, int index, String routeName) {
    if (index == 0) return;

    Widget? targetScreen;
    switch (routeName) {
      case '/home':
        targetScreen = const HomeScreen();
        break;
      case '/messages':
        targetScreen = const MessagesScreen(); 
        break;
      case '/profile':
        targetScreen = const ProfileScreen();
        break;
    }

    if (targetScreen != null) {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          pageBuilder: (_, animation, __) => targetScreen!,
          transitionsBuilder: (_, animation, __, child) {
            return FadeTransition(opacity: animation, child: child);
          },
          transitionDuration: const Duration(milliseconds: 200),
        ),
      );
    }
  }

  void _showComingSoon(String translationKey) {
    final l = AppLocalizations.of(context);
    final featureName = l.t(translationKey);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$featureName ${l.t('common.comingSoon')}'),
        backgroundColor: AppColors.deepNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  void dispose() {
    _headerFadeController.dispose();
    _notificationSub?.cancel();
    _orderAcceptedSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return MainLayout(
      currentNavIndex: 0,
      backgroundColor: AppColors.background,
      drawerUserName: _userFirstName.isEmpty ? l.t('home.welcome') : _userFirstName,
      drawerGreeting: _getGreeting(l),
      avatarUrl: _avatarUrl,
      onNavTap: (index, route) => _handleNavTap(context, index, route),
      body: Stack(
        children: [
          Positioned.fill(
            child: MapOverlay(
              pickup: _pickup,
              delivery: _delivery,
              routePoints:
                  _pickup != null &&
                          _delivery != null &&
                          _routePoints.isNotEmpty
                      ? _routePoints
                      : null,
              driverPosition: _driverPosition,
              showUserLocation: _showUserLocationOnMap,
            ),
          ),
          if (_isLoading && _orderResponse == null)
            Container(
              color: Colors.black.withOpacity(0.3),
              child: const Center(
                child: CircularProgressIndicator(
                  color: AppColors.fleetGreen,
                  strokeWidth: 3,
                ),
              ),
            ),
          Positioned.fill(
            child: BookingSheet(
              pickup: _pickup,
              delivery: _delivery,
              routePoints: _routePoints.isNotEmpty ? _routePoints : null,
              selectedCategory: _selectedCategory,
              selectedApiVehicle: _selectedApiVehicle,
              fragilityLevel: _fragilityLevel,
              orderResponse: _orderResponse,
              onPickupChanged: _onPickupChanged,
              onDeliveryChanged: _onDeliveryChanged,
              onCategorySelected: _onCategorySelected,
              onApiVehicleSelected: _onApiVehicleSelected,
              onFragilitySelected: _onFragilitySelected,
              onOrderResponse: _onOrderResponse,
              onDriverPositionChanged: _onDriverPositionChanged,
              onConfirmBooking: _onConfirmBooking,
              onReset: _onReset,
              onUseCurrentLocation: () {
                setState(() {
                  _showUserLocationOnMap = true;
                });
              },
              googleApiKey: _kGoogleApiKey,
            ),
          ),
        ],
      ),
    );
  }
}