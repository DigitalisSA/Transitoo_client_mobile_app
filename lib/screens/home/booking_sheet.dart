// lib/screens/home/booking_sheet.dart
// Draggable bottom sheet with step-by-step booking flow.
// Updated: real API categories, order creation, price acceptance,
// driver tracking with polling, full-screen draggable sheet.
//
// NEW in this revision:
//  - DRIVER RATING: after Complete Order, a modal asks the client to rate
//    the driver (POST {TDS}/api/drivers/{driverId}/ratings — path id =
//    DRIVER id, body trip_id = ORDER id). Close button skips the rating.
//    The booking flow resets when the rating modal closes (any way).
//  - FULL LOCALIZATION: every previously hardcoded English string now
//    goes through AppLocalizations (see translations.dart additions).

import 'dart:async';
import 'dart:math' show max;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:latlong2/latlong.dart';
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

  // DELIVERY WATCH (ping GET /api/orders/{id} until DELIVERED)
  Timer? _deliveryWatchTimer;
  bool _pollingDelivery = false;
  bool _orderDelivered = false; // driver marked the order DELIVERED
  bool _completingOrder = false; // client tapped "Complete Order"

  // Order validity (server-side) guard
  bool _isVerifyingOrder = false;
  String? _lastVerifiedOrderId;
  bool _restartAtLocationsPending = false;

  // Prevent infinite didUpdateWidget loops
  bool _isUpdatingFromProps = false;
  int _propsHash = 0;

    // ── LOCATION SEARCH MODE (keyboard-aware sheet expansion) ──
  // While a location field is focused, the sheet expands into a
  // near-fullscreen "search panel" so suggestions render ABOVE the
  // keyboard (fixes: results hidden behind the keyboard / sheet).
  bool _locationSearchMode = false;
  double? _lastSheetSize;
  final FocusNode _pickupFocusNode = FocusNode();
  final FocusNode _deliveryFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _syncStepFromProps();
    _loadAuthToken();
    // Collapse search mode when the user drags the sheet down.
    _sheetController.addListener(_onSheetPositionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animateSheetTo(0.50);
      _verifyOrderExists();
    });
  }

  @override
  void dispose() {
    _orderPollTimer?.cancel();
    _locationPollTimer?.cancel();
    _deliveryWatchTimer?.cancel();
    _sheetController.removeListener(_onSheetPositionChanged);
    _pickupFocusNode.dispose();
    _deliveryFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadAuthToken() async {
    _authToken = await BookingApiService.getToken();
  }

  int _computePropsHash() {
    return Object.hashAll([
      widget.orderResponse?.id,
      widget.orderResponse?.status,
      widget.orderResponse?.driverId,
      widget.pickup?.id,
      widget.delivery?.id,
      widget.selectedCategory?.id,
      widget.fragilityLevel,
    ]);
  }

  @override
  void didUpdateWidget(covariant BookingSheet oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_isUpdatingFromProps) return;

    final newHash = _computePropsHash();
    if (newHash == _propsHash) return;
    _propsHash = newHash;

    // Detect order created or restored (null -> non-null)
    if (widget.orderResponse != null && oldWidget.orderResponse == null) {
      _isUpdatingFromProps = true;
      setState(() {
        final hasDriver =
            widget.orderResponse!.driverId != null &&
            widget.orderResponse!.driverId!.isNotEmpty;
        final isAssigned = widget.orderResponse!.status == 'DRIVER_ASSIGNED';
        if (hasDriver || isAssigned) {
          _uiStep = BookingStep.driver;
        } else {
          _uiStep = BookingStep.pricing;
        }
      });
      _isUpdatingFromProps = false;
      _verifyOrderExists();
    }

    // Detect driver assignment via prop change
    final newDriverId = widget.orderResponse?.driverId;
    final oldDriverId = oldWidget.orderResponse?.driverId;
    final newStatus = widget.orderResponse?.status;

    if (newDriverId != null &&
        newDriverId.isNotEmpty &&
        (oldDriverId == null ||
            oldDriverId.isEmpty ||
            newStatus == 'DRIVER_ASSIGNED')) {
      print(
        '[BookingSheet] Driver assignment detected via props: driverId=$newDriverId, status=$newStatus',
      );

      _orderPollTimer?.cancel();
      _orderPollTimer = null;

      if (!_driverAssigned) {
        _handleDriverAssignedFromProps(widget.orderResponse!);
      }
    }

    // DELIVERED pushed by the parent (socket / fallback poll)
    if (widget.orderResponse != null &&
        widget.orderResponse!.status.toUpperCase() == 'DELIVERED' &&
        !_orderDelivered) {
      _handleOrderDelivered(widget.orderResponse!);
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
      final restartToLocations = _restartAtLocationsPending;
      _restartAtLocationsPending = false;
            _pickupFocusNode.unfocus();
      _deliveryFocusNode.unfocus();

      _isUpdatingFromProps = true;
      setState(() {
        _uiStep =
            restartToLocations ? BookingStep.locations : BookingStep.welcome;
        _driverAssigned = false;
        _driverProfile = null;
        _driverLocation = null;
        _orderDelivered = false;
        _completingOrder = false;
        _stopAllTimers();
        _locationSearchMode = false;
      });
      _isUpdatingFromProps = false;
    }

    // Start polling when entering driver step (only if not already assigned)
    if (_uiStep == BookingStep.driver &&
        widget.orderResponse != null &&
        widget.orderResponse?.driverId == null) {
      _startOrderPolling();
    }
  }

  void _syncStepFromProps() {
    _propsHash = _computePropsHash();
    if (widget.orderResponse != null) {
      final hasDriver =
          widget.orderResponse!.driverId != null &&
          widget.orderResponse!.driverId!.isNotEmpty;
      final isAssigned = widget.orderResponse!.status == 'DRIVER_ASSIGNED';
      final isDelivered =
          widget.orderResponse!.status.toUpperCase() == 'DELIVERED';
      if (hasDriver || isAssigned || isDelivered) {
        _uiStep = BookingStep.driver;
      } else {
        _uiStep = BookingStep.pricing;
      }
      if (isDelivered) {
        _driverAssigned = true;
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ORDER VALIDITY GUARD
  // ═══════════════════════════════════════════════════════════

  Future<void> _verifyOrderExists() async {
    final order = widget.orderResponse;
    if (order == null || _isVerifyingOrder) return;
    if (_lastVerifiedOrderId == order.id) return;

    _isVerifyingOrder = true;
    try {
      final fresh = await BookingApiService.getOrderById(order.id);
      _lastVerifiedOrderId = order.id;

      if (fresh.status.toUpperCase() == 'DELIVERED') {
        _handleOrderDelivered(fresh);
        return;
      }

      if (fresh.status.toUpperCase() == 'COMPLETED') {
        _handleOrderAlreadyCompleted();
        return;
      }

      final hadDriver = order.driverId != null && order.driverId!.isNotEmpty;
      final hasDriverNow = fresh.driverId != null && fresh.driverId!.isNotEmpty;
      if (hasDriverNow) {
        if (mounted && !hadDriver) {
          widget.onOrderResponse(fresh);
        } else if (mounted && !_driverAssigned) {
          _handleDriverAssignedFromProps(fresh);
        }
      }

      if (_isTerminalOrderStatus(fresh.status)) {
        _handleOrderMissing('order status is ${fresh.status}');
      }
    } on BookingApiException catch (e) {
      if (e.statusCode == 404) {
        _lastVerifiedOrderId = null;
        _handleOrderMissing('order not found on server (404)');
      } else {
        print('[BookingSheet] Order verify skipped (status ${e.statusCode})');
        _lastVerifiedOrderId = order.id;
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('404') || msg.contains('not found')) {
        _lastVerifiedOrderId = null;
        _handleOrderMissing('order not found on server');
      } else {
        print('[BookingSheet] Order verify network error (flow kept): $e');
      }
    } finally {
      _isVerifyingOrder = false;
    }
  }

  bool _isTerminalOrderStatus(String status) {
    const terminal = {'CANCELLED', 'REJECTED', 'EXPIRED'};
    return terminal.contains(status.toUpperCase());
  }

  void _stopAllTimers() {
    _orderPollTimer?.cancel();
    _orderPollTimer = null;
    _locationPollTimer?.cancel();
    _locationPollTimer = null;
    _deliveryWatchTimer?.cancel();
    _deliveryWatchTimer = null;
  }

    // ═══════════════════════════════════════════════════════════
  // LOCATION SEARCH MODE — the sheet becomes a near-fullscreen search
  // panel while a location field is focused, so suggestions render
  // ABOVE the keyboard instead of behind it.
  // ═══════════════════════════════════════════════════════════
  void _onLocationFieldFocusChanged(bool focused) {
    // Re-evaluate AFTER the focus transition settles: chaining
    // pickup → delivery fires blur + focus within the same frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anyFocused =
          _pickupFocusNode.hasFocus || _deliveryFocusNode.hasFocus;
      _setLocationSearchMode(anyFocused);
    });
  }

  void _setLocationSearchMode(bool active) {
    if (_uiStep != BookingStep.locations) active = false;
    if (_locationSearchMode == active) return;
    _locationSearchMode = active;
    _lastSheetSize = null; // re-arm the drag-to-collapse detector
    if (mounted) setState(() {});

    if (!_sheetController.isAttached) return;
    _sheetController.animateTo(
      active ? 0.92 : _getMinChildSize(),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  /// Dragging the sheet DOWN while searching (keyboard open) → leave
  /// search mode (unfocus → keyboard closes → sheet collapses).
  void _onSheetPositionChanged() {
    if (!_locationSearchMode || !_sheetController.isAttached) return;
    final size = _sheetController.size;
    final shrinking =
        _lastSheetSize != null && size < _lastSheetSize! - 0.002;
    _lastSheetSize = size;
    if (shrinking && size < 0.90) {
      _pickupFocusNode.unfocus();
      _deliveryFocusNode.unfocus();
    }
  }

  void _handleOrderMissing(String reason) {
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    print('[BookingSheet] Order invalid ($reason) — restarting flow');

    _stopAllTimers();
    _driverAssigned = false;
    _driverProfile = null;
    _driverLocation = null;
    _orderLoading = false;
    _acceptPriceLoading = false;
    _termsAccepted = false;
    _lastVerifiedOrderId = null;
    _orderDelivered = false;
    _completingOrder = false;

    _restartAtLocationsPending = true;
    widget.onReset();
    _goToStep(BookingStep.locations);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.circle_alert, color: Colors.white, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l.t('booking.orderNoLongerAvailable'),
                style: const TextStyle(fontSize: 13, color: Colors.white),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // DELIVERY WATCH (the "ping")
  // ═══════════════════════════════════════════════════════════
  void _startDeliveryWatch(String orderId) {
    if (_orderDelivered) return;
    _deliveryWatchTimer?.cancel();
    print('[BookingSheet] Starting delivery watch for order: $orderId');

    _deliveryWatchTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_orderDelivered || widget.orderResponse == null) {
        _deliveryWatchTimer?.cancel();
        _deliveryWatchTimer = null;
        return;
      }
      await _pollDeliveryStatus();
    });

    _pollDeliveryStatus();
  }

  Future<void> _pollDeliveryStatus() async {
    if (_pollingDelivery || widget.orderResponse == null) return;
    _pollingDelivery = true;

    try {
      final order = await BookingApiService.getOrderById(
        widget.orderResponse!.id,
      );
      print('[BookingSheet] Delivery watch → status: ${order.status}');

      if (!mounted) return;
      final status = order.status.toUpperCase();

      if (status == 'DELIVERED') {
        _handleOrderDelivered(order);
        return;
      }

      if (status == 'COMPLETED') {
        _stopAllTimers();
        _handleOrderAlreadyCompleted();
        return;
      }

      if (_isTerminalOrderStatus(order.status)) {
        _stopAllTimers();
        _handleOrderMissing('order status is ${order.status} (delivery watch)');
        return;
      }
    } on BookingApiException catch (e) {
      if (e.statusCode == 404) {
        _deliveryWatchTimer?.cancel();
        _deliveryWatchTimer = null;
        _handleOrderMissing('order not found (404) while watching delivery');
      } else {
        print('[BookingSheet] Delivery watch API error: ${e.userMessage}');
      }
    } catch (e) {
      print('[BookingSheet] Delivery watch error: $e');
    } finally {
      _pollingDelivery = false;
    }
  }

  void _handleOrderDelivered(OrderResponse fresh) {
    if (_orderDelivered) return;
    print('[BookingSheet] Order DELIVERED — showing delivered section');
    _orderDelivered = true;

    _stopAllTimers();
    _driverAssigned = true;

    final current = widget.orderResponse;
    if (current == null ||
        current.id != fresh.id ||
        current.status != fresh.status) {
      widget.onOrderResponse(fresh);
    }

    final driverId = fresh.driverId;
    if (_driverProfile == null && driverId != null && driverId.isNotEmpty) {
      _fetchDriverProfileBestEffort(driverId);
    }

    if (!mounted) return;
    setState(() {
      if (_uiStep != BookingStep.driver) _uiStep = BookingStep.driver;
    });

    _animateSheetTo(0.55);

    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              LucideIcons.circle_check,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                AppLocalizations.of(context).t('booking.orderDeliveredSnackbar'),
                style: const TextStyle(fontSize: 13, color: Colors.white),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _fetchDriverProfileBestEffort(
    String driverId, {
    int retriesLeft = 2,
  }) async {
    if (_driverProfile != null) return;
    try {
      final p = await BookingApiService.getDriverProfile(driverId);
      if (mounted && p != null) {
        print('[BookingSheet] Driver profile loaded: ${p.phone}');
        setState(() => _driverProfile = p);
      }
    } catch (e) {
      print('[BookingSheet] Driver profile fetch failed: $e');
      if (retriesLeft > 0) {
        Future.delayed(const Duration(seconds: 3), () {
          if (!mounted || _driverProfile != null) return;
          _fetchDriverProfileBestEffort(
            driverId,
            retriesLeft: retriesLeft - 1,
          );
        });
      }
    }
  }

  Future<void> _handleDriverAssignedFromProps(OrderResponse order) async {
    if (order.driverId == null || order.driverId!.isEmpty) return;

    print(
      '[BookingSheet] Loading driver details for driverId: ${order.driverId}',
    );

    _startLocationPolling(order.driverId!);
    _startDeliveryWatch(order.id);

    await _fetchDriverProfileBestEffort(order.driverId!);

    if (mounted) {
      setState(() => _driverAssigned = true);
      _collapseSheetToBottom();
    }
  }

  // ── ORDER POLLING (driver search) ──
  void _startOrderPolling() {
    if (_orderPollTimer != null) return;
    if (widget.orderResponse?.driverId != null) {
      print('[BookingSheet] Driver already assigned, skipping order polling');
      return;
    }
    print('[BookingSheet] Starting order polling...');

    _orderPollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (widget.orderResponse == null) return;
      if (_driverAssigned) {
        _orderPollTimer?.cancel();
        return;
      }

      await _pollOrderStatus();
    });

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

      if (order.status.toUpperCase() == 'DELIVERED') {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderDelivered(order);
        return;
      }

      if ((order.status == 'DRIVER_ASSIGNED' || order.driverId != null) &&
          order.driverId != null) {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;

        _startLocationPolling(order.driverId!);
        _startDeliveryWatch(order.id);

        await _fetchDriverProfileBestEffort(order.driverId!);

        if (mounted) {
          setState(() => _driverAssigned = true);
          _collapseSheetToBottom();
        }

        widget.onOrderResponse(order);
      }
    } on BookingApiException catch (e) {
      if (e.statusCode == 404) {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderMissing('order not found (404) while polling');
        return;
      }
      if (e.statusCode == 403) {
        print(
          '[BookingSheet] Order poll - 403 Forbidden. Client may not have permission to read order after driver assignment. Relying on socket/fallback.',
        );
      } else {
        print('[BookingSheet] Order poll API error: ${e.userMessage}');
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('404') || msg.contains('not found')) {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderMissing('order not found while polling');
        return;
      }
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

    _pollDriverLocation(driverId);
  }

  Future<void> _pollDriverLocation(String driverId) async {
    try {
      final location = await BookingApiService.getDriverLocation(driverId);
      if (location != null && mounted) {
        setState(() => _driverLocation = location);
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
      0.12,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
  }

  void _goToStep(BookingStep step) {
    if (step != BookingStep.locations) {
      // Leaving the locations step → close keyboard + search mode.
      _pickupFocusNode.unfocus();
      _deliveryFocusNode.unfocus();
      _locationSearchMode = false;
    }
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
      _lastVerifiedOrderId = order.id;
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
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  LucideIcons.circle_alert,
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
              label: AppLocalizations.of(context).t('common.retry'),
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
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(LucideIcons.wifi, color: Colors.white, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l.t('booking.unexpectedError'),
                    style: const TextStyle(fontSize: 13, color: Colors.white),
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
              label: l.t('common.retry'),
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
        _goToStep(BookingStep.driver);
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
                  LucideIcons.circle_alert,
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
              label: AppLocalizations.of(context).t('common.retry'),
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
            content: Text(
              AppLocalizations.of(
                context,
              ).t('booking.confirmBookingError', {'error': '$e'}),
            ),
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
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Container(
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
                child: SafeArea(
                  top: false,
                  left: false,
                  right: false,
                  bottom: true,
                  minimum: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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

                                            // Step Indicator (hidden in search mode — max space
                      // for the fields + suggestions above the keyboard)
                      if (_uiStep != BookingStep.driver && !_locationSearchMode)
                        _buildStepIndicator(),

                      // Content
                      Expanded(
                        child: ListView(
                          controller: scrollController,
                          padding: EdgeInsets.only(
                            left: 20,
                            right: 20,
                            // Keep the last suggestion reachable above the
                            // keyboard while the search panel is open.
                            bottom:
                                _locationSearchMode
                                    ? MediaQuery.of(context).viewInsets.bottom +
                                          16
                                    : 16,
                          ),
                          children: [
                            const SizedBox(height: 4),
                            _buildStepContent(),
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStepIndicator() {
    final l = AppLocalizations.of(context);
    final steps = [
      l.t('booking.stepRoute'),
      l.t('booking.stepVehicle'),
      l.t('booking.stepFragility'),
      l.t('booking.stepPrice'),
    ];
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
        if (widget.orderResponse == null) return _buildOrderMissingStep();
        return _buildPricingStep();
      case BookingStep.driver:
        if (widget.orderResponse == null) return _buildOrderMissingStep();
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
                      LucideIcons.arrow_right,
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
  // LOCATIONS STEP — keyboard-aware search UX:
  //  tap a field → sheet expands into a near-fullscreen search panel,
  //  suggestions render INLINE under the field (above the keyboard),
  //  pickup selection auto-focuses the delivery field.
  // ═══════════════════════════════════════════════════════════
  Widget _buildLocationsStep() {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.t('booking.enterLocations'),
          style: AppTypography.bodySm.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),

        // ── PICKUP ──
        LocationAutocompleteField(
          labelKey: 'booking.pickup',
          hintKey: 'booking.pickupHint',
          icon: LucideIcons.map_pin,
          iconColor: AppColors.fleetGreen,
          selectedPlace: widget.pickup,
          focusNode: _pickupFocusNode,
          onFocusChanged: _onLocationFieldFocusChanged,
                    onPlaceSelected: (place) {
            // Forward to the PARENT (home_screen) — the sheet itself has no
            // _onPickupChanged; it receives the handler as a constructor
            // callback.
            widget.onPickupChanged(place);
            // Auto-advance to the delivery field after choosing a pickup.
            if (place != null && widget.delivery == null) {
              _deliveryFocusNode.requestFocus();
            }
          },
          onUseCurrentLocation: () async {
            HapticFeedback.lightImpact();
            widget.onUseCurrentLocation?.call();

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

              widget.onPickupChanged(
                LocationPlace(
                  id: 'current',
                  name: l.t('booking.gettingLocation'),
                  address: l.t('booking.gettingLocation'),
                  latLng: LatLng(0, 0),
                ),
              );

              final position = await Geolocator.getCurrentPosition(
                desiredAccuracy: LocationAccuracy.high,
              );

              final address = await reverseGeocode(
                position.latitude,
                position.longitude,
                widget.googleApiKey,
              );

              final displayName =
                  address != l.t('booking.currentLocation')
                      ? address
                      : l.t('booking.yourCurrentLocation');

              widget.onPickupChanged(
                LocationPlace(
                  id: 'current_${position.latitude}_${position.longitude}',
                  name: displayName,
                  address: address,
                  latLng: LatLng(position.latitude, position.longitude),
                ),
              );

              // Auto-advance once the GPS pickup is resolved.
              if (mounted && widget.delivery == null) {
                _deliveryFocusNode.requestFocus();
              }
            } catch (e) {
              widget.onPickupChanged(
                LocationPlace(
                  id: 'current',
                  name: l.t('booking.currentLocation'),
                  address: l.t('booking.currentLocation'),
                  latLng: LatLng(3.8480, 11.5021),
                ),
              );
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      l.t('booking.locationError', {'error': '$e'}),
                    ),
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

        const SizedBox(height: 12),

        // ── DELIVERY ──
        LocationAutocompleteField(
          labelKey: 'booking.delivery',
          hintKey: 'booking.deliveryHint',
          icon: LucideIcons.navigation,
          iconColor: AppColors.navOrange,
          selectedPlace: widget.delivery,
          focusNode: _deliveryFocusNode,
          onFocusChanged: _onLocationFieldFocusChanged,
                    onPlaceSelected: (place) {
            // Forward to the PARENT (home_screen) via the widget callback.
            widget.onDeliveryChanged(place);
            // Last field of the flow → close keyboard & collapse the panel.
            if (place != null) {
              _deliveryFocusNode.unfocus();
            }
          },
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
              LucideIcons.triangle_alert,
              size: 40,
              color: AppColors.navOrange,
            ),
            const SizedBox(height: 12),
            Text(
              l.t('booking.failedLoadVehicles'),
              style: AppTypography.bodyMd.copyWith(color: AppColors.error),
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _fetchCategoriesIfNeeded,
              child: Text(
                l.t('common.retry'),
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
                    l.t('booking.continueFragility'),
                    () => _goToStep(BookingStep.fragility),
                  )
                  : widget.selectedCategory != null
                  ? Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Center(
                      child: Text(
                        l.t('booking.selectVehicleHint'),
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
    final l = AppLocalizations.of(context);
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
                      l.t('booking.baseFare'),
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
              l.t('booking.availableVehicles'),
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
                                  l.t('booking.selected'),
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
                    LucideIcons.triangle_alert,
                    size: 14,
                    color: AppColors.navOrange,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l.t('booking.noVehiclesInCategory'),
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
                l.t('common.back'),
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
              l.t('booking.verySturdy'),
              style: AppTypography.bodySm.copyWith(
                color: AppColors.outline,
                fontSize: 11,
              ),
            ),
            Text(
              l.t('booking.extremelyFragile'),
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
              l.t('booking.continuePricing'),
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
    final l = AppLocalizations.of(context);
    if (level == 0) return l.t('booking.fragility0');
    if (level <= 2) return l.t('booking.fragility1');
    if (level <= 5) return l.t('booking.fragility2');
    if (level <= 8) return l.t('booking.fragility3');
    return l.t('booking.fragility4');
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
        // Header Section
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.t('booking.confirmBooking'),
                    style: AppTypography.headlineMd.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l.t('booking.reviewDetails'),
                    style: AppTypography.bodySm.copyWith(
                      color: AppColors.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _goToStep(BookingStep.fragility),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.chevron_left,
                    size: 18,
                    color: AppColors.fleetGreen,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    l.t('common.back'),
                    style: AppTypography.labelMd.copyWith(
                      color: AppColors.fleetGreen,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Main Price Card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.deepNavy,
                AppColors.deepNavy.withOpacity(0.85),
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: AppColors.deepNavy.withOpacity(0.3),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
              BoxShadow(
                color: AppColors.fleetGreen.withOpacity(0.1),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    LucideIcons.tag,
                    size: 16,
                    color: Colors.white.withOpacity(0.7),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l.t('booking.estimatedPrice'),
                    style: AppTypography.bodyMd.copyWith(
                      color: Colors.white.withOpacity(0.75),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: price),
                duration: const Duration(milliseconds: 1000),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) {
                  return Text(
                    CurrencyFormatter.formatFCFA(value),
                    style: AppTypography.headlineXl.copyWith(
                      color: Colors.white,
                      fontSize: 36,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),

              // Trip Details Badge
              // Container(
              //   padding: const EdgeInsets.symmetric(
              //     horizontal: 16,
              //     vertical: 8,
              //   ),
              //   decoration: BoxDecoration(
              //     color: Colors.white.withOpacity(0.1),
              //     borderRadius: BorderRadius.circular(20),
              //     border: Border.all(
              //       color: Colors.white.withOpacity(0.2),
              //       width: 1,
              //     ),
              //   ),
              //   // child: Row(
              //   //   mainAxisSize: MainAxisSize.min,
              //   //   children: [
              //   //     _buildTripDetailIcon(
              //   //       LucideIcons.map_pin,
              //   //       AppColors.fleetGreen,
              //   //     ),
              //   //     const SizedBox(width: 6),
              //   //     Text(
              //   //       '${distance.toStringAsFixed(1)} km',
              //   //       style: AppTypography.labelMd.copyWith(
              //   //         color: Colors.white,
              //   //         fontSize: 12,
              //   //         fontWeight: FontWeight.w600,
              //   //       ),
              //   //     ),
              //   //     Container(
              //   //       margin: const EdgeInsets.symmetric(horizontal: 8),
              //   //       width: 3,
              //   //       height: 3,
              //   //       decoration: BoxDecoration(
              //   //         color: Colors.white.withOpacity(0.5),
              //   //         shape: BoxShape.circle,
              //   //       ),
              //   //     ),
              //   //     _buildTripDetailIcon(
              //   //       LucideIcons.clock,
              //   //       AppColors.navOrange,
              //   //     ),
              //   //     const SizedBox(width: 6),
              //   //     Text(
              //   //       '${duration.toStringAsFixed(0)} min',
              //   //       style: AppTypography.labelMd.copyWith(
              //   //         color: Colors.white,
              //   //         fontSize: 12,
              //   //         fontWeight: FontWeight.w600,
              //   //       ),
              //   //     ),
              //   //     Container(
              //   //       margin: const EdgeInsets.symmetric(horizontal: 8),
              //   //       width: 3,
              //   //       height: 3,
              //   //       decoration: BoxDecoration(
              //   //         color: Colors.white.withOpacity(0.5),
              //   //         shape: BoxShape.circle,
              //   //       ),
              //   //     ),
              //   //     _buildTripDetailIcon(
              //   //       LucideIcons.truck,
              //   //       AppColors.secondary,
              //   //     ),
              //   //     const SizedBox(width: 6),
              //   //     Text(
              //   //       widget.selectedCategory?.nom ?? '',
              //   //       style: AppTypography.labelMd.copyWith(
              //   //         color: Colors.white,
              //   //         fontSize: 12,
              //   //         fontWeight: FontWeight.w600,
              //   //       ),
              //   //     ),
              //   //   ],
              //   // ),
              // ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Route Information Card
        _buildInfoCard(
          title: l.t('booking.route'),
          icon: LucideIcons.compass,
          iconColor: AppColors.fleetGreen,
          child: Column(
            children: [
              _buildRoutePoint(
                icon: LucideIcons.package,
                label: l.t('booking.pickup'),
                value: widget.pickup?.name ?? l.t('common.notSet'),
                color: AppColors.fleetGreen,
                isLast: false,
              ),
              const SizedBox(height: 12),
              _buildRoutePoint(
                icon: LucideIcons.map_pin,
                label: l.t('booking.delivery'),
                value: widget.delivery?.name ?? l.t('common.notSet'),
                color: AppColors.navOrange,
                isLast: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Vehicle Information Card
        if (widget.selectedCategory != null)
          _buildInfoCard(
            title: l.t('booking.vehicleCardTitle'),
            icon: LucideIcons.truck,
            iconColor: AppColors.deepNavy,
            child: Row(
              children: [
                _buildCategoryIcon(
                  widget.selectedCategory!,
                  size: 48,
                  iconSize: 24,
                  fallbackColor: AppColors.fleetGreen,
                  backgroundColor: AppColors.fleetGreen.withOpacity(0.12),
                  borderRadius: 12,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.selectedCategory!.displayName,
                        style: AppTypography.labelLg.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.selectedCategory!.code} • ${widget.selectedCategory!.capacityDisplay}',
                        style: AppTypography.bodySm.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (widget.selectedApiVehicle != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.fleetGreen.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: AppColors.fleetGreen.withOpacity(0.3),
                      ),
                    ),
                    child: Text(
                      widget.selectedApiVehicle!.immatriculation,
                      style: AppTypography.labelMd.copyWith(
                        color: AppColors.fleetGreen,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),

        // Fragility Level Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _fragilityColor(
              widget.fragilityLevel ?? 0,
            ).withOpacity(0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _fragilityColor(
                widget.fragilityLevel ?? 0,
              ).withOpacity(0.3),
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _fragilityColor(
                    widget.fragilityLevel ?? 0,
                  ).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  LucideIcons.triangle_alert,
                  size: 22,
                  color: _fragilityColor(widget.fragilityLevel ?? 0),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.t('booking.fragilityLevel'),
                      style: AppTypography.labelMd.copyWith(
                        color: AppColors.onSurfaceVariant,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          '${widget.fragilityLevel ?? 0}/10',
                          style: AppTypography.labelLg.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: _fragilityColor(widget.fragilityLevel ?? 0),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: _fragilityColor(widget.fragilityLevel ?? 0),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _getFragilityLabel(widget.fragilityLevel ?? 0),
                            style: AppTypography.labelMd.copyWith(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Terms and Confirmation Section
        if (_acceptPriceLoading)
          Container(
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const CircularProgressIndicator(
              color: AppColors.fleetGreen,
              strokeWidth: 3,
            ),
          )
        else
          Column(
            children: [
              // Terms Checkbox
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  setState(() => _termsAccepted = !_termsAccepted);
                },
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color:
                        _termsAccepted
                            ? AppColors.fleetGreen.withOpacity(0.06)
                            : AppColors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color:
                          _termsAccepted
                              ? AppColors.fleetGreen.withOpacity(0.4)
                              : AppColors.outlineVariant.withOpacity(0.4),
                      width: 1.5,
                    ),
                  ),
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color:
                              _termsAccepted
                                  ? AppColors.fleetGreen
                                  : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color:
                                _termsAccepted
                                    ? AppColors.fleetGreen
                                    : AppColors.outline,
                            width: 2,
                          ),
                        ),
                        child:
                            _termsAccepted
                                ? const Icon(
                                  LucideIcons.check,
                                  color: Colors.white,
                                  size: 16,
                                )
                                : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l.t('booking.termsLabel'),
                          style: AppTypography.bodySm.copyWith(
                            fontSize: 13,
                            fontWeight:
                                _termsAccepted
                                    ? FontWeight.w600
                                    : FontWeight.w500,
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
              const SizedBox(height: 16),

              // Confirm Button
              GestureDetector(
                onTap: _termsAccepted ? _acceptPriceAndProceed : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  height: 56,
                  decoration: BoxDecoration(
                    gradient:
                        _termsAccepted
                            ? const LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                AppColors.fleetGreen,
                                AppColors.secondary,
                              ],
                            )
                            : null,
                    color: _termsAccepted ? null : AppColors.outlineVariant,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow:
                        _termsAccepted
                            ? [
                              BoxShadow(
                                color: AppColors.fleetGreen.withOpacity(0.35),
                                blurRadius: 16,
                                offset: const Offset(0, 8),
                              ),
                            ]
                            : [],
                  ),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.check,
                          color:
                              _termsAccepted ? Colors.white : AppColors.outline,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _termsAccepted
                              ? l.t(
                                'booking.confirmWithPrice',
                                {'price': CurrencyFormatter.formatFCFA(price)},
                              )
                              : l.t('booking.approveToConfirm'),
                          style: AppTypography.labelLg.copyWith(
                            color:
                                _termsAccepted
                                    ? Colors.white
                                    : AppColors.outline,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // Security badge
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    LucideIcons.shield_check,
                    size: 14,
                    color: AppColors.fleetGreen,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l.t('booking.securePaymentNote'),
                    style: AppTypography.bodySm.copyWith(
                      fontSize: 11,
                      color: AppColors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildTripDetailIcon(IconData icon, Color color) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color.withOpacity(0.2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(icon, size: 12, color: color),
    );
  }

  Widget _buildInfoCard({
    required String title,
    required IconData icon,
    required Color iconColor,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.outlineVariant.withOpacity(0.3),
          width: 1,
        ),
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
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _buildRoutePoint({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
    required bool isLast,
  }) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: color),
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
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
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

  String _getFragilityLabel(int level) {
    final l = AppLocalizations.of(context);
    if (level == 0) return l.t('booking.fragilityTag0');
    if (level <= 2) return l.t('booking.fragilityTag1');
    if (level <= 5) return l.t('booking.fragilityTag2');
    if (level <= 8) return l.t('booking.fragilityTag3');
    return l.t('booking.fragilityTag4');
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
    final l = AppLocalizations.of(context);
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
                LucideIcons.check,
                color: isDisabled ? AppColors.outline : Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                isDisabled
                    ? l.t('booking.approveToConfirm')
                    : l.t(
                      'booking.confirmWithPrice',
                      {'price': CurrencyFormatter.formatFCFA(total)},
                    ),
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
  // DRIVER SEARCHING STEP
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
                icon: LucideIcons.map_pin,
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
                icon: LucideIcons.triangle_alert,
                label: l.t('booking.fragilityLevel'),
                value: '${widget.fragilityLevel ?? 0}/10',
                iconColor: _fragilityColor(widget.fragilityLevel ?? 0),
              ),
              const SizedBox(height: 10),
              _buildDetailRow(
                icon: LucideIcons.credit_card,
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
                    icon: LucideIcons.map_pin,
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
        const SizedBox(height: 20),
        _buildCancelOrderButton(),
        const SizedBox(height: 8),
      ],
    );
  }

  // ── ORDER MISSING RECOVERY STEP ──
  Widget _buildOrderMissingStep() {
    final l = AppLocalizations.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stillMissing =
          widget.orderResponse == null &&
          (_uiStep == BookingStep.driver || _uiStep == BookingStep.pricing);
      if (stillMissing) {
        _handleOrderMissing('order missing while on driver/pricing step');
      }
    });

    return Column(
      children: [
        const SizedBox(height: 48),
        const Center(
          child: CircularProgressIndicator(color: AppColors.fleetGreen),
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            l.t('booking.orderMissingRestarting'),
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // DRIVER DETAIL STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverDetailStep() {
    final l = AppLocalizations.of(context);
    final order = widget.orderResponse;
    final profile = _driverProfile;
    final location = _driverLocation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Status badge — Driver assigned / Order delivered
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
                  _orderDelivered
                      ? l.t('booking.orderDeliveredBadge')
                      : l.t('booking.driverAssignedBadge'),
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

        // DELIVERED section
        if (_orderDelivered) ...[
          _buildDeliveredSection(),
          const SizedBox(height: 16),
        ],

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
                          profile?.displayName ?? l.t('booking.yourDriver'),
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
                    (profile?.phone != null &&
                            profile!.phone!.trim().isNotEmpty)
                        ? () => _makePhoneCall(profile.phone!)
                        : null,
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color:
                        (profile?.phone != null &&
                                profile!.phone!.trim().isNotEmpty)
                            ? AppColors.fleetGreen
                            : AppColors.outlineVariant.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow:
                        (profile?.phone != null &&
                                profile!.phone!.trim().isNotEmpty)
                            ? [
                              BoxShadow(
                                color: AppColors.fleetGreen.withOpacity(0.25),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ]
                            : null,
                  ),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.phone,
                          color:
                              (profile?.phone != null &&
                                      profile!.phone!.trim().isNotEmpty)
                                  ? Colors.white
                                  : AppColors.onSurfaceVariant,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          (profile?.phone != null &&
                                  profile!.phone!.trim().isNotEmpty)
                              ? l.t('booking.callDriver')
                              : l.t('booking.phoneUnavailable'),
                          style: AppTypography.labelLg.copyWith(
                            color:
                                (profile?.phone != null &&
                                        profile!.phone!.trim().isNotEmpty)
                                    ? Colors.white
                                    : AppColors.onSurfaceVariant,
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

        // Live location status — hidden once delivered
        if (location != null && !_orderDelivered)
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
                        l.t('booking.driverLocationLive'),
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
                l.t('booking.tripDetails'),
                style: AppTypography.labelLg.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              _buildDetailRow(
                icon: LucideIcons.map_pin,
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
                icon: LucideIcons.credit_card,
                label: l.t('booking.offeredPrice'),
                value: CurrencyFormatter.formatFCFA(order?.price ?? 0),
                iconColor: AppColors.deepNavy,
                isPrice: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // delivered → Complete Order replaces Cancel Order
        _orderDelivered
            ? _buildCompleteOrderButton()
            : _buildCancelOrderButton(),
      ],
    );
  }

  // ── DELIVERED SECTION ──
  Widget _buildDeliveredSection() {
    final l = AppLocalizations.of(context);
    final order = widget.orderResponse;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.fleetGreen, AppColors.secondary],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.fleetGreen.withOpacity(0.35),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withOpacity(0.4),
                width: 2,
              ),
            ),
            child: const Icon(
              LucideIcons.package_check,
              color: Colors.white,
              size: 30,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l.t('booking.orderDeliveredTitle'),
            style: AppTypography.headlineMd.copyWith(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            l.t('booking.orderDeliveredSubtitle'),
            style: AppTypography.bodySm.copyWith(
              color: Colors.white.withOpacity(0.85),
              fontSize: 12,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(0.25)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.credit_card,
                  size: 14,
                  color: Colors.white.withOpacity(0.8),
                ),
                const SizedBox(width: 6),
                Text(
                  '${l.t('common.total')}: ${CurrencyFormatter.formatFCFA(order?.price ?? 0)}',
                  style: AppTypography.labelMd.copyWith(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (widget.pickup != null && widget.delivery != null) ...[
            const SizedBox(height: 10),
            Text(
              '${widget.pickup!.name}  →  ${widget.delivery!.name}',
              style: AppTypography.bodySm.copyWith(
                color: Colors.white.withOpacity(0.7),
                fontSize: 11,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // COMPLETE ORDER (CLIENT) → then DRIVER RATING modal
  // PATCH /api/orders/{orderId}/complete, then rate the driver.
  // ═══════════════════════════════════════════════════════════
  Future<void> _completeOrder() async {
    final order = widget.orderResponse;
    if (order == null || _completingOrder) return;

    HapticFeedback.mediumImpact();
    setState(() => _completingOrder = true);

    try {
      await BookingApiService.completeOrder(order.id);
      print('[BookingSheet] Order completed — opening driver rating');
      if (!mounted) return;

      // ── NEW: rating modal replaces the immediate reset. The flow resets
      // when the modal closes (rated / skipped / back button) — see
      // _showRateDriverSheet's whenComplete. ──
      _showRateDriverSheet(
        orderId: order.id, // ← body trip_id = ORDER id
        driverId: order.driverId, // ← path id = DRIVER id
        driverName: _driverProfile?.displayName,
      );
    } on BookingApiException catch (e) {
      print('[BookingSheet] Complete order rejected: ${e.userMessage}');
      if (!mounted) return;
      setState(() => _completingOrder = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                LucideIcons.circle_alert,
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
            label: AppLocalizations.of(context).t('common.retry'),
            textColor: Colors.white,
            onPressed: _completeOrder,
          ),
        ),
      );
    } catch (e) {
      print('[BookingSheet] Complete order error: $e');
      if (!mounted) return;
      setState(() => _completingOrder = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(
              context,
            ).t('booking.completeOrderError', {'error': '$e'}),
          ),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // NEW — RATE DRIVER MODAL LAUNCHER
  // The modal-future completes when the sheet closes by ANY means
  // (Close button, successful submit, or system back) → the booking
  // flow is reset exactly once, after the rating experience.
  // ═══════════════════════════════════════════════════════════
  void _showRateDriverSheet({
    required String orderId,
    required String? driverId,
    String? driverName,
  }) {
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      isDismissible: false, // explicit choice: rate now or tap Close
      enableDrag: false,
      builder:
          (_) => _RateDriverSheet(
            orderId: orderId,
            driverId: driverId,
            driverName: driverName,
          ),
    ).then((bool? submitted) {
      if (!mounted) return;
      final l = AppLocalizations.of(context);
      _handleOrderCompleted(
        message:
            submitted == true ? l.t('booking.ratingSubmitted') : null,
      );
    });
  }

  /// Backend confirmed completion (or order already completed) →
  /// reset the flow + success feedback.
  void _handleOrderCompleted({String? message}) {
    if (!mounted) return;
    final l = AppLocalizations.of(context);

    _stopAllTimers();
    _driverAssigned = false;
    _driverProfile = null;
    _driverLocation = null;
    _orderDelivered = false;
    _completingOrder = false;
    _lastVerifiedOrderId = null;

    // Same contract as cancel: parent clears order + route + selections.
    widget.onReset();
    _goToStep(BookingStep.welcome);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              LucideIcons.circle_check,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message ?? l.t('booking.orderCompletedMessage'),
                style: const TextStyle(fontSize: 13, color: Colors.white),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _handleOrderAlreadyCompleted() {
    if (!mounted) return;
    print('[BookingSheet] Order already COMPLETED — resetting flow');
    _handleOrderCompleted(
      message: AppLocalizations.of(context).t('booking.orderAlreadyCompleted'),
    );
  }

  // Green "Complete Order" button (replaces Cancel when delivered).
  Widget _buildCompleteOrderButton() {
    final l = AppLocalizations.of(context);
    return GestureDetector(
      onTap: _completingOrder ? null : _completeOrder,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: double.infinity,
        height: 52,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [AppColors.fleetGreen, AppColors.secondary],
          ),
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
          child:
              _completingOrder
                  ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                  : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        LucideIcons.check,
                        color: Colors.white,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        l.t('booking.completeOrder'),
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

  // ═══════════════════════════════════════════════════════════
  // PHONE CALL — opens the system dialer with the number PRE-FILLED
  // ═══════════════════════════════════════════════════════════
  Future<void> _makePhoneCall(String phoneNumber) async {
    HapticFeedback.mediumImpact();
    final l = AppLocalizations.of(context);

    final String cleaned = phoneNumber.replaceAll(RegExp(r'[^\d+]'), '');
    print(
      '[BookingSheet] _makePhoneCall raw="$phoneNumber" cleaned="$cleaned"',
    );

    if (cleaned.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l.t('booking.noValidPhone')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
      return;
    }

    final Uri launchUri = Uri.parse('tel:$cleaned');
    print('[BookingSheet] Launching dialer: $launchUri');

    try {
      bool launched = await launchUrl(
        launchUri,
        mode: LaunchMode.externalApplication,
      );

      if (!launched) {
        print(
          '[BookingSheet] externalApplication failed — retrying default mode',
        );
        launched = await launchUrl(launchUri);
      }

      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l.t('booking.couldNotOpenPhoneApp')),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
    } catch (e) {
      print('[BookingSheet] launchUrl error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l.t('booking.couldNotOpenPhoneAppError', {'error': '$e'}),
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // CANCEL ORDER (CLIENT) — opens the reason-selection sheet
  // ═══════════════════════════════════════════════════════════
  void _showCancelOrderSheet() {
    final order = widget.orderResponse;
    if (order == null) {
      print('[BookingSheet] Cancel tapped but no active order — ignored');
      return;
    }
    print('[BookingSheet] Opening cancel sheet for order: ${order.id}');
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      isDismissible: false,
      builder:
          (_) => _CancelOrderSheet(
            orderId: order.id,
            onCancelled: _handleOrderCancelled,
          ),
    );
  }

  void _handleOrderCancelled() {
    print('[BookingSheet] Order cancelled — resetting booking flow');
    widget.onReset();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.check, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                AppLocalizations.of(context).t('booking.orderCancelledSuccess'),
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Widget _buildCancelOrderButton() {
    final l = AppLocalizations.of(context);
    return GestureDetector(
      onTap: _showCancelOrderSheet,
      child: Container(
        width: double.infinity,
        height: 52,
        decoration: BoxDecoration(
          color: AppColors.error.withOpacity(0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: AppColors.error.withOpacity(0.35),
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(LucideIcons.x, color: AppColors.error, size: 18),
            const SizedBox(width: 8),
            Text(
              l.t('booking.cancelOrder'),
              style: AppTypography.labelLg.copyWith(
                color: AppColors.error,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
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
                LucideIcons.arrow_right,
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

// ═══════════════════════════════════════════════════════════
// NEW — RATE DRIVER SHEET
// Opens right after the client completes a DELIVERED order.
// POST {TDS}/api/drivers/{driverId}/ratings — path id = DRIVER id,
// body trip_id = ORDER id. Pops with `true` when the rating was
// submitted, `false` when closed without rating.
// ═══════════════════════════════════════════════════════════
class _RateDriverSheet extends StatefulWidget {
  final String orderId; // ← sent as trip_id (ORDER id!)
  final String? driverId; // ← path id (DRIVER id!)
  final String? driverName; // display only

  const _RateDriverSheet({
    required this.orderId,
    required this.driverId,
    this.driverName,
  });

  @override
  State<_RateDriverSheet> createState() => _RateDriverSheetState();
}

class _RateDriverSheetState extends State<_RateDriverSheet> {
  int _rating = 0;
  final TextEditingController _commentController = TextEditingController();
  bool _isSubmitting = false;

  static const Color _kStarColor = Color(0xFFF59E0B); // amber

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submitRating() async {
    if (_rating < 1 || _isSubmitting) return;

    final driverId = widget.driverId?.trim();
    final l = AppLocalizations.of(context);

    if (driverId == null || driverId.isEmpty) {
      _showError(l.t('booking.ratingMissingDriver'));
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _isSubmitting = true);

    try {
      // Customer identity: decoded from the client's own JWT (user_id claim).
      final token = await BookingApiService.getToken();
      final customerId = BookingApiService.getClientIdFromToken(token);
      // OPTIONAL: if your TDS /ratings endpoint requires customer_name,
      // plug the signed-in client's name here (e.g. from your UserService
      // or the /auth/me profile) — it is currently omitted.

      await BookingApiService.rateDriver(
        driverId: driverId, // ← PATH id = DRIVER id
        tripId: widget.orderId, // ← body trip_id = ORDER id
        rating: _rating,
        customerId: customerId,
        customerName: null,
        comment: _commentController.text.trim(),
      );

      print('[RateDriverSheet] Rating submitted ($_rating/5)');
      if (!mounted) return;
      Navigator.of(context).pop(true); // submitted
    } on BookingApiException catch (e) {
      print('[RateDriverSheet] Rating rejected: ${e.userMessage}');
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showError(e.userMessage);
    } catch (e) {
      print('[RateDriverSheet] Rating error: $e');
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showError(
        AppLocalizations.of(
          context,
        ).t('booking.ratingSubmitError', {'error': '$e'}),
      );
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.circle_alert, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final driverName = widget.driverName?.trim();
    final displayName =
        (driverName != null && driverName.isNotEmpty)
            ? driverName
            : l.t('booking.yourDriver');

    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        top: 16,
        left: 20,
        right: 20,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Header + CLOSE (✕) button
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.t('booking.rateDriverTitle'),
                    style: AppTypography.headlineMd.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap:
                      _isSubmitting
                          ? null
                          : () => Navigator.of(context).pop(false),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      LucideIcons.x,
                      size: 20,
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Driver chip
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.fleetGreen.withOpacity(0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.fleetGreen.withOpacity(0.3),
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      displayName.substring(0, 1).toUpperCase(),
                      style: AppTypography.headlineMd.copyWith(
                        color: AppColors.fleetGreen,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: AppTypography.headlineMd.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l.t(
                          'booking.rateDriverSubtitle',
                          {'name': displayName},
                        ),
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Stars
            Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (index) {
                  final starValue = index + 1;
                  final isFilled = starValue <= _rating;
                  return GestureDetector(
                    onTap:
                        _isSubmitting
                            ? null
                            : () {
                              HapticFeedback.lightImpact();
                              setState(() => _rating = starValue);
                            },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        isFilled ? Icons.star : Icons.star_border,
                        size: 42,
                        color: isFilled ? _kStarColor : AppColors.outline,
                      ),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                _rating == 0 ? l.t('booking.ratingSelectFirst') : '$_rating / 5',
                style: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                l.t('booking.ratingHint'),
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.outline,
                  fontSize: 12,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),

            // Comment
            TextField(
              controller: _commentController,
              maxLines: 3,
              enabled: !_isSubmitting,
              decoration: InputDecoration(
                labelText: l.t('booking.ratingCommentLabel'),
                hintText: l.t('booking.ratingCommentHint'),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Submit
            GestureDetector(
              onTap: (_rating > 0 && !_isSubmitting) ? _submitRating : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: double.infinity,
                height: 52,
                decoration: BoxDecoration(
                  color:
                      _rating > 0
                          ? AppColors.fleetGreen
                          : AppColors.outlineVariant.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow:
                      _rating > 0
                          ? [
                            BoxShadow(
                              color: AppColors.fleetGreen.withOpacity(0.35),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ]
                          : [],
                ),
                child: Center(
                  child:
                      _isSubmitting
                          ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                          : Text(
                            l.t('booking.submitRating'),
                            style: AppTypography.labelLg.copyWith(
                              color:
                                  _rating > 0
                                      ? Colors.white
                                      : AppColors.outline,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Close (skip rating)
            GestureDetector(
              onTap:
                  _isSubmitting ? null : () => Navigator.of(context).pop(false),
              child: Container(
                width: double.infinity,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.outlineVariant.withOpacity(0.5),
                  ),
                ),
                child: Center(
                  child: Text(
                    l.t('common.close'),
                    style: AppTypography.labelLg.copyWith(
                      color: AppColors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
// CANCEL ORDER SHEET (CLIENT)
// ═══════════════════════════════════════════════════════════
class _CancelOrderSheet extends StatefulWidget {
  final String orderId;
  final VoidCallback onCancelled;

  const _CancelOrderSheet({required this.orderId, required this.onCancelled});

  @override
  State<_CancelOrderSheet> createState() => _CancelOrderSheetState();
}

class _CancelOrderSheetState extends State<_CancelOrderSheet> {
  List<CancellationReason> _reasons = [];
  CancellationReason? _selectedReason;
  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadReasons();
  }

  Future<void> _loadReasons() async {
    print('[CancelSheet] Fetching cancellation reasons (CLIENT)...');
    try {
      final reasons = await BookingApiService.getCancellationReasons();
      if (!mounted) return;
      setState(() {
        _reasons = reasons.where((r) => r.isActive).toList();
        _isLoading = false;
        _loadError = null;
      });
      print('[CancelSheet] Loaded ${_reasons.length} active reasons');
    } catch (e) {
      print('[CancelSheet] Failed to load reasons: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.toString();
      });
    }
  }

  Future<void> _submitCancellation() async {
    if (_selectedReason == null || _isSubmitting) return;

    print(
      '[CancelSheet] Cancelling order ${widget.orderId} | '
      'reasonId=${_selectedReason!.id} | comment=${_selectedReason!.label}',
    );

    setState(() => _isSubmitting = true);
    try {
      await BookingApiService.cancelOrder(
        orderId: widget.orderId,
        reasonId: _selectedReason!.id,
        comment: _selectedReason!.label,
      );
      print('[CancelSheet] Backend confirmed cancellation');
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onCancelled();
    } on BookingApiException catch (e) {
      print('[CancelSheet] Cancel rejected: ${e.userMessage}');
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showError(e.userMessage);
    } catch (e) {
      print('[CancelSheet] Cancel error: $e');
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showError('Could not cancel the order. Please try again.');
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.circle_alert, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        top: 16,
        left: 20,
        right: 20,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              l.t('booking.cancelOrder'),
              style: AppTypography.headlineMd.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 4),
            Text(
              l.t('booking.cancelOrderSubtitle'),
              style: AppTypography.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.fleetGreen),
                ),
              )
            else if (_loadError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    const Icon(
                      LucideIcons.triangle_alert,
                      size: 36,
                      color: AppColors.navOrange,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      l.t('booking.cancelReasonsLoadError'),
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isLoading = true;
                          _loadError = null;
                        });
                        _loadReasons();
                      },
                      child: Text(
                        l.t('common.retry'),
                        style: AppTypography.labelMd.copyWith(
                          color: AppColors.fleetGreen,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              ..._reasons.map(
                (reason) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildReasonTile(reason),
                ),
              ),
              const SizedBox(height: 10),

              GestureDetector(
                onTap:
                    (_selectedReason != null && !_isSubmitting)
                        ? _submitCancellation
                        : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: double.infinity,
                  height: 52,
                  decoration: BoxDecoration(
                    color:
                        _selectedReason != null
                            ? AppColors.error
                            : AppColors.outlineVariant.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child:
                        _isSubmitting
                            ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                            : Text(
                              l.t('booking.confirmCancellation'),
                              style: AppTypography.labelLg.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 10),

            GestureDetector(
              onTap: _isSubmitting ? null : () => Navigator.of(context).pop(),
              child: Container(
                width: double.infinity,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.outlineVariant.withOpacity(0.5),
                  ),
                ),
                child: Center(
                  child: Text(
                    l.t('common.back'),
                    style: AppTypography.labelLg.copyWith(
                      color: AppColors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReasonTile(CancellationReason reason) {
    final isSelected = _selectedReason?.id == reason.id;

    return GestureDetector(
      onTap:
          _isSubmitting
              ? null
              : () {
                print('[CancelSheet] Selected reason: ${reason.label}');
                setState(() => _selectedReason = reason);
              },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color:
              isSelected
                  ? AppColors.error.withOpacity(0.06)
                  : AppColors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color:
                isSelected
                    ? AppColors.error
                    : AppColors.outlineVariant.withOpacity(0.4),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                reason.label,
                style: AppTypography.bodyMd.copyWith(
                  color: AppColors.onSurface,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 12),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? AppColors.error : AppColors.outline,
                  width: 2,
                ),
                color: isSelected ? AppColors.error : Colors.transparent,
              ),
              child:
                  isSelected
                      ? const Icon(
                        LucideIcons.check,
                        size: 13,
                        color: Colors.white,
                      )
                      : null,
            ),
          ],
        ),
      ),
    );
  }
}