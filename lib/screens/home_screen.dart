// lib/screens/home_screen.dart
import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:client_app/core/services/booking_api_service.dart';
import 'package:client_app/core/services/notification_service.dart';
import 'package:client_app/core/services/notification_socket_service.dart';
import 'package:client_app/core/services/websocket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/services/booking_draft_storage.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/active_order_storage.dart';
import '../core/services/auth_service.dart';
import '../core/services/user_service.dart';
import '../core/theme/app_colors.dart';
import '../core/utils/frame_safe_mixin.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/utils/location_utils.dart';
import '../core/widgets/main_layout.dart';
import '../core/widgets/map_overlay.dart';
import '../screens/booking/models/booking_models.dart';
import 'home/booking_sheet.dart';

// ── Replace with your actual Google Maps API key ──
const String _kGoogleApiKey = 'AIzaSyCyg4kMtbHgQusVM3Wen9j5AsYkuogayI0';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, FrameSafeMixin<HomeScreen> {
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

  // ── NEW: flow-stage persistence ──
  /// true once the client confirmed the price → persisted so a restart
  /// resumes at "Searching for driver", not back at pricing.
  bool _priceAccepted = false;

  /// One-shot resume hint consumed by BookingSheet when the restored
  /// order first appears (null → non-null transition).
  bool _resumeDriverSearch = false;

  /// Pre-order step restored from the draft (consumed once by BookingSheet).
  BookingStep? _resumeStep;

  /// Latest step reported by BookingSheet — persisted with the draft.
  BookingStep _flowStep = BookingStep.welcome;

  // Driver tracking state
  LatLng? _driverPosition;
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
    _restoreFlow();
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

  // ── Listen for driver acceptance via Socket ──
  void _initOrderAcceptedListener() {
    _orderAcceptedSub = NotificationSocketService.instance.orderAcceptedStream
        .listen((data) {
          _onOrderAccepted(data);
        });
  }

  // ═══════════════════════════════════════════════════════════
  // FLOW RESTORE — order snapshot first, pre-order draft second.
  // Fixes: backgrounding on the vehicle step (MIUI kills the
  // process) cold-started back to welcome with everything lost.
  // ═══════════════════════════════════════════════════════════
  Future<void> _restoreFlow() async {
    await _restoreActiveOrder();
    if (!mounted) return;
    if (_orderResponse != null) {
      await BookingDraftStorage.clear(); // order snapshot supersedes draft
      return;
    }
    final draft = await BookingDraftStorage.load();
    if (draft == null || !mounted) return;
    setState(() {
      _pickup = draft.pickup;
      _delivery = draft.delivery;
      _selectedCategory = draft.category;
      _fragilityLevel = draft.fragilityLevel;
      _resumeStep = draft.step;
      _flowStep = draft.step;
    });
    _maybeUpdateRoute();
    _reconcileCategoryFromApi(); // re-hydrate vehicules for the availability gate
  }

  /// Single draft persistence entry point (pre-order only).
  void _persistDraft() {
    if (_orderResponse != null) return; // ActiveOrderStorage owns this stage
    BookingDraftStorage.save(
      BookingDraft(
        pickup: _pickup,
        delivery: _delivery,
        category: _selectedCategory,
        fragilityLevel: _fragilityLevel,
        step: _flowStep,
      ),
    );
  }

  void _onStepChanged(BookingStep step) {
    _flowStep = step;
    _persistDraft();
  }

  // ═══════════════════════════════════════════════════════════
  // RESTORE — full snapshot, crash-safe, server re-hydrated
  // ═══════════════════════════════════════════════════════════
  Future<void> _restoreActiveOrder() async {
    final snapshot = await ActiveOrderStorage.load();
    if (snapshot == null || !mounted) return;

    final order = snapshot.order;
    const terminal = {'COMPLETED', 'CANCELLED', 'REJECTED', 'EXPIRED'};
    if (terminal.contains(order.status.toUpperCase())) {
      await ActiveOrderStorage.clear();
      return;
    }

    // NOTE: DELIVERED is intentionally NOT cleared — the client must
    // still be able to confirm receipt ("Complete Order") after a restart.
    final hasDriver = order.driverId != null && order.driverId!.isNotEmpty;
    final priceAccepted = snapshot.priceAccepted || hasDriver;

    setState(() {
      _orderResponse = order;
      _pickup = snapshot.pickup;
      _delivery = snapshot.delivery;
      _selectedCategory = snapshot.category;
      _selectedApiVehicle = snapshot.apiVehicle;
      _fragilityLevel = snapshot.fragilityLevel ?? order.fragility;
      _priceAccepted = priceAccepted;
      _resumeDriverSearch =
          priceAccepted &&
          !hasDriver &&
          order.status.toUpperCase() != 'DELIVERED';
    });
    _maybeUpdateRoute();
    _persistSnapshot(); // re-save in the upgraded v2 format

    // Server is the source of truth — repairs legacy/partial snapshots
    // (price, distance, duration, status, createdAt, driver assignment).
    await _refreshRestoredOrder(order.id);
    if (!mounted) return;

    // Fill the category's vehicle list back in (best effort, non-blocking).
    _reconcileCategoryFromApi();

    final current = _orderResponse;
    if (current == null) return; // refreshed order was terminal → reset

    final driverId = current.driverId;
    if (driverId != null && driverId.isNotEmpty) {
      await _handleDriverAssigned(current);
    } else if (current.status.toUpperCase() != 'DELIVERED') {
      _startFallbackPolling(current.id);
    }
  }

  /// Fetches the authoritative order after a restore and merges it into
  /// state. 404 → the order is gone → reset. 403/network → keep the
  /// snapshot (it already carries real data, unlike the old zeros).
  Future<void> _refreshRestoredOrder(String orderId) async {
    try {
      final fresh = await BookingApiService.getOrderById(orderId);
      if (!mounted) return;

      final status = fresh.status.toUpperCase();
      if (status == 'COMPLETED' ||
          status == 'CANCELLED' ||
          status == 'REJECTED' ||
          status == 'EXPIRED') {
        _onReset();
        return;
      }

      final current = _orderResponse;
      final merged = fresh.copyWith(
        price: fresh.price > 0 ? fresh.price : (current?.price ?? 0),
        distanceKm:
            fresh.distanceKm > 0
                ? fresh.distanceKm
                : (current?.distanceKm ?? 0),
        durationMinutes:
            fresh.durationMinutes > 0
                ? fresh.durationMinutes
                : (current?.durationMinutes ?? 0),
        driverId: fresh.driverId ?? current?.driverId,
        clientId:
            fresh.clientId.isNotEmpty
                ? fresh.clientId
                : (current?.clientId ?? ''),
        createdAt:
            fresh.createdAt.isNotEmpty
                ? fresh.createdAt
                : (current?.createdAt ?? ''),
      );

      setState(() {
        _orderResponse = merged;
        if (merged.driverId != null && merged.driverId!.isNotEmpty) {
          _priceAccepted = true;
          _resumeDriverSearch = false;
        }
      });
      _persistSnapshot();
    } on BookingApiException catch (e) {
      if (e.statusCode == 404) {
        if (mounted) _onReset();
      } else {
        print(
          '[HomeScreen] Restore refresh skipped (${e.statusCode}) — '
          'keeping snapshot data',
        );
      }
    } catch (e) {
      print('[HomeScreen] Restore refresh error (kept snapshot): $e');
    }

    await _repairPlaceNames();
  }

  /// Legacy snapshots had no real place names — reverse-geocode them once.
  Future<void> _repairPlaceNames() async {
    Future<LocationPlace?> repair(LocationPlace? p) async {
      if (p == null) return null;
      final n = p.name.trim();
      if (n.isNotEmpty && n != 'Pickup Location' && n != 'Delivery Location') {
        return null;
      }
      try {
        final address = await reverseGeocode(
          p.latLng.latitude,
          p.latLng.longitude,
        );
        return LocationPlace(
          id: p.id,
          name: address,
          address: address,
          latLng: p.latLng,
        );
      } catch (_) {
        return null;
      }
    }

    final pickup = await repair(_pickup);
    final delivery = await repair(_delivery);
    if (!mounted) return;
    if (pickup != null || delivery != null) {
      setState(() {
        if (pickup != null) _pickup = pickup;
        if (delivery != null) _delivery = delivery;
      });
      _persistSnapshot();
    }
  }

  /// The persisted category is lightweight (no vehicules list). Swap in
  /// the full live category + matching vehicle so the vehicle step is
  /// fully functional if the client navigates back to it.
  Future<void> _reconcileCategoryFromApi() async {
    final selected = _selectedCategory;
    if (selected == null) return;
    try {
      final categories = await BookingApiService.getVehicleCategories();
      if (!mounted) return;

      VehicleCategory? full;
      for (final c in categories) {
        if (c.id == selected.id) {
          full = c;
          break;
        }
      }
      if (full == null) return;

      ApiVehicle? vehicle;
      final wantedId = _selectedApiVehicle?.id;
      if (wantedId != null) {
        for (final v in full.vehicules) {
          if (v.id == wantedId) {
            vehicle = v;
            break;
          }
        }
      }

      setState(() {
        _selectedCategory = full;
        if (vehicle != null) _selectedApiVehicle = vehicle;
      });
      _persistSnapshot();
    } catch (e) {
      print('[HomeScreen] Category reconcile skipped: $e');
    }
  }

  /// Single persistence entry point — full snapshot, or clear when the
  /// booking is no longer valid.
  void _persistSnapshot() {
    final order = _orderResponse;
    final pickup = _pickup;
    final delivery = _delivery;
    if (order == null || pickup == null || delivery == null) {
      ActiveOrderStorage.clear();
      return;
    }
    ActiveOrderStorage.save(
      ActiveOrderSnapshot(
        order: order,
        pickup: pickup,
        delivery: delivery,
        category: _selectedCategory,
        apiVehicle: _selectedApiVehicle,
        fragilityLevel: _fragilityLevel,
        priceAccepted: _priceAccepted,
      ),
    );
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

      if (_orderResponse?.id == orderId) {
        _stopFallbackPolling();
        try {
          final order = await BookingApiService.getOrderById(orderId);
          print('[HomeScreen] Refreshed order from API: ${order.status}');
          await _handleDriverAssigned(order);
        } catch (e) {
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

  // ── Fallback polling (ping) every 8s ──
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
        '[HomeScreen] Fallback poll — status: ${order.status}, '
        'driverId: ${order.driverId}',
      );

      final status = order.status.toUpperCase();

      // Terminal → the booking is over, reset cleanly.
      if (status == 'COMPLETED' ||
          status == 'CANCELLED' ||
          status == 'REJECTED' ||
          status == 'EXPIRED') {
        _stopFallbackPolling();
        if (mounted) _onReset();
        return;
      }

      // FIX: DELIVERED must NOT wipe the flow — the client still has to
      // confirm receipt. Push it so BookingSheet shows the delivered UI.
      if (status == 'DELIVERED') {
        _stopFallbackPolling();
        if (mounted) {
          setState(() => _orderResponse = order);
          _persistSnapshot();
        }
        return;
      }

      if ((order.status == 'DRIVER_ASSIGNED' || order.driverId != null) &&
          order.driverId != null) {
        _stopFallbackPolling();
        await _handleDriverAssigned(order);
      }
    } on BookingApiException catch (e) {
      if (e.statusCode == 403) {
        print('[HomeScreen] Fallback poll — 403 Forbidden. Retrying...');
      } else {
        print('[HomeScreen] Fallback poll — API error: ${e.userMessage}');
      }
    } catch (e) {
      print('[HomeScreen] Fallback poll error: $e');
    }
  }

  // ── Centralized driver assignment handler ──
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
        '[HomeScreen] Driver location: '
        '${location?.latitude}, ${location?.longitude}',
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
        _driverName = profile?.displayName;
        _driverAvatarUrl =
            'https://api.dicebear.com/9.x/adventurer/png?seed=${order.driverId}';
        _priceAccepted = true;
        _resumeDriverSearch = false;
      });
      _persistSnapshot();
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
        _priceAccepted = false;
        _resumeDriverSearch = false;
      }
    });
    _persistSnapshot();
    _persistDraft();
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
        _priceAccepted = false;
        _resumeDriverSearch = false;
      }
    });
    _persistSnapshot();
    _persistDraft();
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
        _priceAccepted = false;
        _resumeDriverSearch = false;
      }
    });
    _persistSnapshot();
    _persistDraft();
  }

  void _onApiVehicleSelected(ApiVehicle? vehicle) {
    setState(() => _selectedApiVehicle = vehicle);
    _persistSnapshot();
  }

  void _onFragilitySelected(int? level) {
    setState(() => _fragilityLevel = level);
    _persistSnapshot();
    _persistDraft();
  }

  void _onOrderResponse(OrderResponse? response) {
    // May be called by BookingSheet during its build phase → defer.
    frameSafe(() {
      if (!mounted) return;
      setState(() {
        _orderResponse = response;
        if (response == null) {
          _priceAccepted = false;
          _resumeDriverSearch = false;
        } else {
          final status = response.status.toUpperCase();
          final hasDriver =
              response.driverId != null && response.driverId!.isNotEmpty;
          if (hasDriver ||
              status == 'DRIVER_ASSIGNED' ||
              status == 'DELIVERED' ||
              status == 'IN_PROGRESS' ||
              status == 'IN_TRANSIT') {
            _priceAccepted = true;
            _resumeDriverSearch = false;
          }
        }
      });
      _persistSnapshot();
      if (response != null) {
        _resumeStep = null;
        BookingDraftStorage.clear(); // order snapshot takes over
      } else {
        _persistDraft();
      }

      if (response != null) {
        if (response.driverId == null && response.status != 'DRIVER_ASSIGNED') {
          _startFallbackPolling(response.id);
        } else {
          _stopFallbackPolling();
        }
      }
    });
  }

  void _onDriverPositionChanged(LatLng? position) {
    if (position == null) return;
    frameSafe(() {
      if (!mounted) return;
      setState(() => _driverPosition = position);
    });
  }

  void _onConfirmBooking() {
    frameSafe(() {
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _isLoading = true;
        _priceAccepted = true;
        _resumeDriverSearch = false;
      });
      _persistSnapshot();
      _maybeRequestBatteryExemption();
      Future.delayed(const Duration(seconds: 2), () {
        if (!mounted) return;
        setState(() => _isLoading = false);
      });
    });
  }

  void _onReset() {
    frameSafe(() {
      if (!mounted) return;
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
        _driverName = null;
        _driverAvatarUrl = null;
        _priceAccepted = false;
        _resumeDriverSearch = false;
      });
      ActiveOrderStorage.clear();
      _resumeStep = null;
      _flowStep = BookingStep.welcome;
      BookingDraftStorage.clear();
    });
  }

    // ═══════════════════════════════════════════════════════════
  // ONE-TIME battery-optimization exemption — asked exactly when
  // it matters (price confirmed → live trip). This is the lever
  // that stops MIUI/EMUI from killing the process in background.
  // ═══════════════════════════════════════════════════════════
  Future<void> _maybeRequestBatteryExemption() async {
    const flagKey = 'battery_opt_prompt_shown';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(flagKey) == true) return;
    if (await Permission.ignoreBatteryOptimizations.isGranted) {
      await prefs.setBool(flagKey, true);
      return;
    }
    await prefs.setBool(flagKey, true); // ask ONCE, never nag
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l.t('booking.keepAliveTitle')),
        content: Text(l.t('booking.keepAliveMessage')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.t('booking.keepAliveSkip')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.fleetGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.t('booking.keepAliveAllow')),
          ),
        ],
      ),
    );
    if (allow == true) {
      await Permission.ignoreBatteryOptimizations.request();
    }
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
              driverName: _driverName,
              driverAvatarUrl: _driverAvatarUrl,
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
              resumeDriverSearch: _resumeDriverSearch, // ← NEW
              resumeStep: _resumeStep,
              onStepChanged: _onStepChanged,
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
