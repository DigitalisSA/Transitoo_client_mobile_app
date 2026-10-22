// lib/screens/home_screen.dart
// Map-first home screen with bottom booking sheet.
// Uses Google Maps with real-time marker updates.
// FULLY LOCALIZED.

import 'dart:async';
import 'dart:math' show max;
import 'dart:convert';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:client_app/core/services/booking_api_service.dart';
import 'package:client_app/core/services/notification_service.dart';
import 'package:client_app/core/services/notification_socket_service.dart';
import 'package:client_app/core/services/websocket_service.dart';
import 'package:client_app/screens/messages_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'rental/rental_catalogue_screen.dart';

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
  // Driver identity for the avatar map marker
  String? _driverName;
  String? _driverAvatarUrl;

  // Fallback polling (ping) when socket is missed
  Timer? _fallbackPollTimer;

  // Animation
  late AnimationController _headerFadeController;
  late Animation<double> _headerFade;

  @override
  void initState() {
    super.initState();
    _loadUserData();
    _initSockets();
    _initOrderAcceptedListener();
    _restoreActiveOrder();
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
    _orderAcceptedSub = NotificationSocketService.instance.orderAcceptedStream
        .listen((data) {
          _onOrderAccepted(data);
        });
  }

  Future<void> _restoreActiveOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final activeOrderJson = prefs.getString('active_order');
    if (activeOrderJson != null) {
      try {
        final Map<String, dynamic> orderData = jsonDecode(activeOrderJson);
        final String orderId = orderData['id'];

        final String status = orderData['status'] ?? '';
        // If the order is no longer active, clear it
        if (status == 'COMPLETED' ||
            status == 'DELIVERED' ||
            status == 'CANCELLED') {
          prefs.remove('active_order');
          return;
        }

        setState(() {
          _orderResponse = OrderResponse(
            id: orderId,
            clientId: '',
            pickupLat: (orderData['pickupLat'] as num).toDouble(),
            pickupLng: (orderData['pickupLng'] as num).toDouble(),
            dropoffLat: (orderData['dropoffLat'] as num).toDouble(),
            dropoffLng: (orderData['dropoffLng'] as num).toDouble(),
            vehicleTypeId: 0,
            fragility: 0,
            status: status,
            price: 0,
            distanceKm: 0,
            durationMinutes: 0,
            driverId: orderData['driverId'],
            createdAt: '',
            updatedAt: '',
          );
          _pickup = LocationPlace(
            id:
                'pickup_${_orderResponse!.pickupLat}_${_orderResponse!.pickupLng}',
            name: 'Pickup Location',
            address: 'Pickup Location',
            latLng: LatLng(
              _orderResponse!.pickupLat,
              _orderResponse!.pickupLng,
            ),
          );
          _delivery = LocationPlace(
            id:
                'delivery_${_orderResponse!.dropoffLat}_${_orderResponse!.dropoffLng}',
            name: 'Delivery Location',
            address: 'Delivery Location',
            latLng: LatLng(
              _orderResponse!.dropoffLat,
              _orderResponse!.dropoffLng,
            ),
          );
        });

        _maybeUpdateRoute();

        if (_orderResponse!.driverId != null &&
            _orderResponse!.driverId!.isNotEmpty) {
          await _handleDriverAssigned(_orderResponse!);
        } else {
          _startFallbackPolling(orderId);
        }
      } catch (e) {
        print('[HomeScreen] Failed to restore active order: $e');
        prefs.remove('active_order');
      }
    }
  }

  Future<void> _onOrderAccepted(Map<String, dynamic> data) async {
    try {
      print('[HomeScreen] 🚗 Driver accepted order via Socket!');
      print('[HomeScreen] Payload: $data');

      final orderId =
          data['orderId']?.toString() ??
          data['metadata']?['orderId']?.toString();
      final driverId =
          data['driverId']?.toString() ??
          data['metadata']?['driverId']?.toString();

      if (orderId == null || orderId.isEmpty) {
        print('[HomeScreen] No orderId in socket payload');
        return;
      }

      // Only act if this socket belongs to our active order
      if (_orderResponse?.id == orderId) {
        _stopFallbackPolling();

        try {
          // 1. Try to refresh from API first
          final order = await BookingApiService.getOrderById(orderId);
          print('[HomeScreen] Refreshed order from API: ${order.status}');
          await _handleDriverAssigned(order);
        } catch (e) {
          // 2. API failed (likely 403) → use socket data as fallback
          print('[HomeScreen] API refresh failed ($e). Using socket fallback.');
          if (_orderResponse != null && mounted) {
            final updatedOrder = _orderResponse!.copyWith(
              status: 'DRIVER_ASSIGNED',
              driverId: driverId,
            );
            await _handleDriverAssigned(updatedOrder);
          }
        }
      }
    } catch (e, stack) {
      print('[HomeScreen] Error in order accepted handler: $e');
      print(stack);
    }
  }

  // ── NEW: Fallback polling (ping) every 8s ──
  void _startFallbackPolling(String orderId) {
    _stopFallbackPolling();
    print('[HomeScreen] ▶ Fallback polling started for order: $orderId');

    _fallbackPollTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      if (!mounted || _orderResponse == null) {
        _stopFallbackPolling();
        return;
      }
      if (_orderResponse?.driverId != null ||
          _orderResponse?.status == 'DRIVER_ASSIGNED') {
        _stopFallbackPolling();
        return;
      }
      await _pollOrderForDriverAssignment(orderId);
    });

    // Immediate first poll
    Future.delayed(Duration.zero, () => _pollOrderForDriverAssignment(orderId));
  }

  void _stopFallbackPolling() {
    if (_fallbackPollTimer != null) {
      print('[HomeScreen] ⏹ Fallback polling stopped');
      _fallbackPollTimer?.cancel();
      _fallbackPollTimer = null;
    }
  }

  Future<void> _pollOrderForDriverAssignment(String orderId) async {
    try {
      final order = await BookingApiService.getOrderById(orderId);
      print(
        '[HomeScreen] Fallback poll — status: ${order.status}, driverId: ${order.driverId}',
      );

      // Clear if order is finished
      if (order.status == 'COMPLETED' ||
          order.status == 'DELIVERED' ||
          order.status == 'CANCELLED') {
        _stopFallbackPolling();
        SharedPreferences.getInstance().then(
          (prefs) => prefs.remove('active_order'),
        );
        if (mounted) _onReset();
        return;
      }

      if ((order.status == 'DRIVER_ASSIGNED' || order.driverId != null) &&
          order.driverId != null) {
        _stopFallbackPolling();
        await _handleDriverAssigned(order);
      }
    } on BookingApiException catch (e) {
      if (e.statusCode == 403) {
        print(
          '[HomeScreen] Fallback poll — 403 Forbidden (client token may not read assigned order). Retrying...',
        );
      } else {
        print('[HomeScreen] Fallback poll — API error: ${e.userMessage}');
      }
    } catch (e) {
      print('[HomeScreen] Fallback poll error: $e');
    }
  }

  // ── NEW: Centralized driver assignment handler ──
  Future<void> _handleDriverAssigned(OrderResponse order) async {
    if (order.driverId == null) return;
    print('[HomeScreen] Handling driver assigned: ${order.driverId}');
    DriverProfile? profile;
    try {
      profile = await BookingApiService.getDriverProfile(order.driverId!);
      print('[HomeScreen] Driver profile: ${profile?.displayName}');
    } catch (e) {
      print('[HomeScreen] Failed to load driver profile: $e');
    }
    DriverLocation? location;
    try {
      location = await BookingApiService.getDriverLocation(order.driverId!);
      print(
        '[HomeScreen] Driver location: ${location?.latitude}, ${location?.longitude}',
      );
    } catch (e) {
      print('[HomeScreen] Failed to load driver location: $e');
    }
    if (mounted) {
      setState(() {
        _orderResponse = order;
        if (location != null) {
          _driverPosition = location.latLng;
        }
        // ── 4b: driver identity for the avatar map marker ──
        _driverName = profile?.displayName;
        // FREE deterministic avatar (DiceBear — open-source, no API key,
        // stable per driver). Replace with your backend's real driver
        // photo URL once the profile exposes one.
        _driverAvatarUrl =
            'https://api.dicebear.com/9.x/adventurer/png?seed=${order.driverId}';
      });

      // Update saved state to ensure it persists across navigation
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString(
          'active_order',
          jsonEncode({
            'id': order.id,
            'pickupLat': order.pickupLat,
            'pickupLng': order.pickupLng,
            'dropoffLat': order.dropoffLat,
            'dropoffLng': order.dropoffLng,
            'status': order.status,
            'driverId': order.driverId,
          }),
        );
      });
    }
  }

  Future<void> _initSockets() async {
    try {
      await WebSocketService.connect();
      print('[HomeScreen] ✅ Client socket (TCS) connected');

      await NotificationService.instance.initialize();
      print('[HomeScreen] ✅ Notification service (TNOT) connected');

      _notificationSub = NotificationService.instance.historyStream.listen((
        history,
      ) {
        if (!mounted) return;
        setState(() {
          _unreadNotificationCount =
              history.where((n) => n['read'] != true).length;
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
    if (response != null) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString(
          'active_order',
          jsonEncode({
            'id': response.id,
            'pickupLat': response.pickupLat,
            'pickupLng': response.pickupLng,
            'dropoffLat': response.dropoffLat,
            'dropoffLng': response.dropoffLng,
            'status': response.status,
            'driverId': response.driverId,
          }),
        );
      });
      if (response.driverId == null && response.status != 'DRIVER_ASSIGNED') {
        _startFallbackPolling(response.id);
      } else {
        _stopFallbackPolling();
      }
    } else {
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove('active_order');
      });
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
    _stopFallbackPolling();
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
      _driverName = null; // ← 4c ADD
      _driverAvatarUrl = null; // ← 4c ADD
    });
    SharedPreferences.getInstance().then((prefs) {
      prefs.remove('active_order');
    });
  }



  @override
  void dispose() {
    _headerFadeController.dispose();
    _notificationSub?.cancel();
    _orderAcceptedSub?.cancel();
    _stopFallbackPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return MainLayout(
      backgroundColor: AppColors.background,
      drawerUserName:
          _userFirstName.isEmpty ? l.t('home.welcome') : _userFirstName,
      drawerGreeting: _getGreeting(l),
      avatarUrl: _avatarUrl,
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
              driverName: _driverName, // ← 4c ADD
              driverAvatarUrl: _driverAvatarUrl, // ← 4c ADD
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
