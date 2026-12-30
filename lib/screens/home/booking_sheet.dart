import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import '../../core/localization/app_localizations.dart';
import '../../core/services/booking_api_service.dart';
import '../../core/services/notification_socket_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/services/location_service.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/location_utils.dart';
import '../../core/utils/frame_safe_mixin.dart';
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

  /// NEW: true when a persisted order is restored AFTER the client already
  /// confirmed the price but no driver accepted yet → the sheet resumes
  /// directly at the "Searching for driver" step (not back at pricing).
  final bool resumeDriverSearch;

  /// Pre-order step restored from the persisted draft (no order yet).
  final BookingStep? resumeStep;

  /// Reports every step change so HomeScreen can persist the draft.
  final ValueChanged<BookingStep>? onStepChanged;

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
    this.resumeDriverSearch = false, // ← NEW
    this.resumeStep,
    this.onStepChanged,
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

class _BookingSheetState extends State<BookingSheet>
    with FrameSafeMixin<BookingSheet> {
  /// NEW — prevents the "order missing" recovery from being re-scheduled
  /// on every rebuild of the recovery placeholder.
  bool _missingRecoveryScheduled = false;

  BookingStep _uiStep = BookingStep.welcome;
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  // API state
  List<VehicleCategory> _categories = [];
  bool _categoriesLoading = false;
  String? _categoriesError;
  // ── CATEGORY CAROUSEL (horizontal + dot indicators) ──
  final ScrollController _categoryScrollController = ScrollController();
  int _categoryActiveIndex = 0;
  bool _categoryCanScrollLeft = false;
  bool _categoryCanScrollRight = false;
  static const double _kCategoryCardWidth = 118;
  static const double _kCategoryCardSpacing = 10;
  static const double _kCategoryStride =
      _kCategoryCardWidth + _kCategoryCardSpacing;
  static const double _kCategoryCarouselHeight = 132;
  String? _authToken;
  bool _orderLoading = false;

  /// Guards the accept-price round-trip against double taps.
  bool _confirmingPrice = false;
  bool _acceptPriceLoading = false;
  bool _termsAccepted = false;

  // Driver tracking state
  Timer? _orderPollTimer;
  Timer? _locationPollTimer;
  DriverLocation? _driverLocation;
  DriverProfile? _driverProfile;
  bool _driverAssigned = false;
  bool _pollingOrder = false;

  // ═════════════════════════════════════════════════════════════════
  // LIVE DRIVER STAGE — combined from multiple signals so the
  // 5-step progress indicator advances automatically as the
  // driver moves through the trip:
  //
  //   Signals used (reusing existing endpoints — no new API):
  //   1. Order `status` field (from _deliveryWatchTimer polling
  //      BookingApiService.getOrderById every 5 s).
  //   2. Driver GPS location (from _locationPollTimer polling
  //      BookingApiService.getDriverLocation every 5 s).
  //   3. Geofencing: distance from driver to pickup / dropoff
  //      using the existing calculateDistanceKm() helper.
  //   4. Movement detection: current vs previous driver position
  //      (to detect "picked up" = driver left pickup after arriving).
  //
  // Sticky flags guarantee the indicator NEVER goes backward —
  // once a stage is reached, it stays reached until the booking
  // flow resets. This is critical because GPS noise could
  // otherwise yank the indicator backward.
  //
  // ⚙️  TUNING KNOBS — adjust these if the indicator advances
  //     too eagerly or too lazily:
  //       _kPickupGeofenceM    — "driver at pickup" radius (m)
  //       _kDropoffGeofenceM   — "driver at dropoff" radius (m)
  //       _kMovementThresholdM — min movement to count as "moving"
  // ═════════════════════════════════════════════════════════════════

  /// ⚙️ TUNE: distance (meters) under which the driver is
  /// considered "at pickup". 100 m ≈ city-block scale — tight
  /// enough to be meaningful, loose enough to absorb GPS noise.
  /// Smaller = more precise but more brittle to GPS jitter.
  static const double _kPickupGeofenceM = 100.0;

  /// ⚙️ TUNE: distance (meters) under which the driver is
  /// considered "at dropoff". Same rationale as pickup.
  static const double _kDropoffGeofenceM = 100.0;

  /// ⚙️ TUNE: distance (meters) the driver must move between two
  /// polls to count as "moving". 30 m filters out GPS noise but
  /// still catches a vehicle moving at walking pace.
  static const double _kMovementThresholdM = 30.0;

  /// Highest confirmed stage — never goes backward. Reset only
  /// when the booking flow resets (see _resetDriverStageState).
  int _cachedDriverStage = 0;

  /// Previous driver position — used for movement detection.
  LatLng? _lastDriverPos;

  /// Sticky: true once the driver has ever been within
  /// _kPickupGeofenceM of the pickup location.
  bool _driverReachedPickup = false;

  /// Sticky: true once the driver was at pickup AND has now
  /// started moving toward dropoff (i.e. cargo loaded).
  /// Set either by geofencing logic OR by an explicit
  /// PICKED_UP-style status from the backend.
  bool _driverPickedUp = false;

  /// Sticky: true once the driver has ever been within
  /// _kDropoffGeofenceM of the dropoff location.
  bool _driverReachedDropoff = false;

  /// Timestamp of the very first driver GPS fix — used as a
  /// sanity check (don't claim stage 1 if we have no GPS data
  /// yet, even if the status string says "EN_ROUTE_PICKUP").
  DateTime? _driverFirstSeenAt;

  // ── NOTIFICATION-DRIVEN STAGE DETECTION ──
  // The client receives a push notification at each stage
  // transition (accepted, picked up, heading to dropoff,
  // delivered). We subscribe to the socket notification
  // stream and advance the indicator from the notification
  // content — this is MORE reliable than polling the order
  // status because:
  //   1. Notifications are pushed in real-time (no 5 s delay)
  //   2. The backend may not update the order status field
  //      for intermediate stages (it stays DRIVER_ASSIGNED)
  //   3. Notifications carry semantic info in their title /
  //      message text (e.g. "Your package has been picked up")
  StreamSubscription<Map<String, dynamic>>? _notifStageSub;

  /// Subscription to the NotificationService history stream — catches
  /// FCM push notifications that bypass the socket stream (e.g.
  /// "Your package has been picked up" delivered via Firebase).
  StreamSubscription<List<Map<String, dynamic>>>? _historyStageSub;

  /// Tracks the ID of the last notification we processed so we
  /// don't re-advance the stage for notifications we've already
  /// seen (e.g. when the history list is re-broadcast).
  dynamic _lastProcessedNotifId;
  // ═════════════════════════════════════════════════════════════════

  // ═════════════════════════════════════════════════════════════════
  // RESEND REQUEST — hidden button revealed after a wait
  // ─────────────────────────────────────────────────────────────────
  // When no driver has accepted the order for a while, a hidden
  // "Resend request" button is revealed so the client can re-broadcast
  // the SAME order to nearby drivers (re-creates the order via the
  // same data: pickup / delivery / vehicleTypeId / fragility).
  //
  // ⚙️  ┌─────────────────────────────────────────────────────────┐
  //     │  CHANGE THIS DELAY ANY TIME — minutes OR seconds.       │
  //     │  Examples:                                             │
  //     │     Duration(minutes: 5)   → 5 minutes  (production)   │
  //     │     Duration(seconds: 30)  → 30 seconds (testing)       │
  //     │  The countdown text shown to the user is derived from   │
  //     │  this value, so no other code needs to change.          │
  //     └─────────────────────────────────────────────────────────┘
  static const Duration _kResendRevealDelay = Duration(minutes: 5);

  Timer? _resendRevealTimer; // one-shot: fires when the button should appear
  Timer?
  _resendCountdownTimer; // periodic (1s): drives the mm:ss countdown text
  DateTime? _driverSearchStartTime; // when the broadcast to drivers began
  bool _showResendButton = false; // controls the button visibility
  int _resendCountdownSeconds = 0; // seconds left before the button appears
  bool _isResendingOrder = false; // controls the resend in-progress spinner
  // ═════════════════════════════════════════════════════════════════

  // DELIVERY WATCH (ping GET /api/orders/{id} until DELIVERED)
  Timer? _deliveryWatchTimer;
  bool _pollingDelivery = false;
  bool _orderDelivered = false; // driver marked the order DELIVERED
  bool _completingOrder = false; // client tapped "Complete Order"

  // Order validity (server-side) guard
  bool _isVerifyingOrder = false;
  String? _lastVerifiedOrderId;
  bool _restartAtLocationsPending = false;
  bool _noDriversAvailable = false;

  // Prevent infinite didUpdateWidget loops
  bool _isUpdatingFromProps = false;
  int _propsHash = 0;

  bool _locationSearchMode = false;
  bool _resolvingCurrentLocation = false;
  double? _lastSheetSize;
  final FocusNode _pickupFocusNode = FocusNode();
  final FocusNode _deliveryFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _syncStepFromProps();
    // Draft restore (synchronous path): resume the exact pre-order step.
    if (widget.orderResponse == null && widget.resumeStep != null) {
      _uiStep = widget.resumeStep!;
    }
    _loadAuthToken();
    _sheetController.addListener(_onSheetPositionChanged);
    _categoryScrollController.addListener(_onCategoryScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _animateSheetTo(_getMinChildSize());
      _verifyOrderExists();
      if (_uiStep == BookingStep.vehicle) {
        _fetchCategoriesIfNeeded();
      }
    });
  }

  @override
  void dispose() {
    _orderPollTimer?.cancel();
    _locationPollTimer?.cancel();
    _deliveryWatchTimer?.cancel();
    // Cancel the resend reveal + countdown timers too so they don't
    // fire after the widget is gone.
    _resendRevealTimer?.cancel();
    _resendCountdownTimer?.cancel();
    // Cancel the notification stage listener too.
    _notifStageSub?.cancel();
    _notifStageSub = null;
    _historyStageSub?.cancel();
    _historyStageSub = null;
    _sheetController.removeListener(_onSheetPositionChanged);
    _pickupFocusNode.dispose();
    _categoryScrollController.removeListener(_onCategoryScroll);
    _categoryScrollController.dispose();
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

    // Draft restored asynchronously AFTER mount → jump to it exactly once.
    if (widget.resumeStep != null &&
        oldWidget.resumeStep == null &&
        widget.orderResponse == null &&
        _uiStep == BookingStep.welcome) {
      final step = widget.resumeStep!;
      frameSafe(() {
        if (!mounted) return;
        _goToStep(step);
      });
    }

    if (_isUpdatingFromProps) return;

    final newHash = _computePropsHash();
    if (newHash == _propsHash) return;
    _propsHash = newHash;

    // ⚠️ didUpdateWidget runs INSIDE the build phase.
    //  • plain field assignments are fine (a rebuild is already scheduled)
    //  • setState / SnackBar / parent callbacks / sheet animations are NOT
    //    → they all go through frameSafe() / safeSetState() below.

    // ── Order created or restored (null → non-null) ──
    if (widget.orderResponse != null && oldWidget.orderResponse == null) {
      final order = widget.orderResponse!;
      final hasDriver = order.driverId != null && order.driverId!.isNotEmpty;
      final isAssigned = order.status.toUpperCase() == 'DRIVER_ASSIGNED';
      final isDelivered = order.status.toUpperCase() == 'DELIVERED';

      if (hasDriver || isAssigned || isDelivered) {
        _uiStep = BookingStep.driver;
      } else if (widget.resumeDriverSearch) {
        _uiStep = BookingStep.driver;
      } else {
        _uiStep = BookingStep.pricing;
      }

      frameSafe(() {
        if (!mounted) return;
        _animateSheetTo(_getMinChildSize());
        _verifyOrderExists();
      });
    }

    // ── Order ID changed → wipe the previous trip's driver-stage state ──
    final newOrderId = widget.orderResponse?.id;
    final oldOrderId = oldWidget.orderResponse?.id;
    if (newOrderId != null && oldOrderId != null && newOrderId != oldOrderId) {
      print(
        '[BookingSheet] Order ID changed: $oldOrderId → $newOrderId — resetting driver stage',
      );
      _resetDriverStageState();
      _driverAssigned = false;
      _driverProfile = null;
      _driverLocation = null;
      _orderDelivered = false;
      _completingOrder = false;
      _stopAllTimers();
    }

    // ── Driver assignment detected via props ──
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
        final order = widget.orderResponse!;
        // DEFERRED: loads the profile, starts timers and REPLAYS the
        // notification history (which can show a SnackBar).
        frameSafe(() => _handleDriverAssignedFromProps(order));
      }
    }

    // ── DELIVERED pushed by the parent (socket / fallback poll / restore) ──
    if (widget.orderResponse != null &&
        widget.orderResponse!.status.toUpperCase() == 'DELIVERED' &&
        !_orderDelivered) {
      final delivered = widget.orderResponse!;
      frameSafe(() => _handleOrderDelivered(delivered)); // ← was a direct call
    }

    // ── Flow reset (parent cleared everything) ──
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

      frameSafe(() {
        if (!mounted) return;
        _pickupFocusNode.unfocus();
        _deliveryFocusNode.unfocus();
      });

      _uiStep =
          restartToLocations ? BookingStep.locations : BookingStep.welcome;
      _driverAssigned = false;
      _driverProfile = null;
      _driverLocation = null;
      _orderDelivered = false;
      _completingOrder = false;
      _stopAllTimers();
      _locationSearchMode = false;
      _noDriversAvailable = false;
      _missingRecoveryScheduled = false;
      _resetDriverStageState();
    }

    // ── Keep / resume driver-search polling (starts timers + countdown) ──
    if (_uiStep == BookingStep.driver &&
        widget.orderResponse != null &&
        widget.orderResponse?.driverId == null) {
      frameSafe(_startOrderPolling);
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
      } else if (widget.resumeDriverSearch) {
        // FIX: restored order whose price was already confirmed →
        // resume at "Searching for driver", not back at pricing.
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
      } else if (mounted) {
        // ── FIX (the reported bug): previously the fresh server order was
        // THROWN AWAY when no driver was assigned — a restored/partial
        // order kept price 0 / 0 km / 0 min forever. Re-hydrate the
        // searching step with authoritative data instead.
        final merged = _mergeOrderData(order, fresh);
        if (_orderDisplayDataChanged(order, merged)) {
          widget.onOrderResponse(merged);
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

  // ═══════════════════════════════════════════════════════════
  // ORDER DATA MERGE — server values win, but a zero/empty server
  // field never wipes a good local value (defensive against
  // partial backend responses).
  // ═══════════════════════════════════════════════════════════
  OrderResponse _mergeOrderData(OrderResponse current, OrderResponse fresh) {
    return fresh.copyWith(
      price: fresh.price > 0 ? fresh.price : current.price,
      distanceKm: fresh.distanceKm > 0 ? fresh.distanceKm : current.distanceKm,
      durationMinutes:
          fresh.durationMinutes > 0
              ? fresh.durationMinutes
              : current.durationMinutes,
      driverId: fresh.driverId ?? current.driverId,
      clientId: fresh.clientId.isNotEmpty ? fresh.clientId : current.clientId,
      createdAt:
          fresh.createdAt.isNotEmpty ? fresh.createdAt : current.createdAt,
      updatedAt:
          fresh.updatedAt.isNotEmpty ? fresh.updatedAt : current.updatedAt,
    );
  }

  /// True when any field the searching/pricing UI displays changed.
  /// Used to push updates to the parent ONLY when needed (no 5 s spam).
  bool _orderDisplayDataChanged(OrderResponse a, OrderResponse b) {
    return a.price != b.price ||
        a.distanceKm != b.distanceKm ||
        a.durationMinutes != b.durationMinutes ||
        a.status != b.status ||
        a.driverId != b.driverId;
  }

  void _stopAllTimers() {
    _orderPollTimer?.cancel();
    _orderPollTimer = null;
    _locationPollTimer?.cancel();
    _locationPollTimer = null;
    _deliveryWatchTimer?.cancel();
    _deliveryWatchTimer = null;
    // Also stop the resend reveal/countdown so the hidden button
    // doesn't fire after the user has moved on (driver assigned,
    // delivered, cancelled, etc.).
    _resendRevealTimer?.cancel();
    _resendRevealTimer = null;
    _resendCountdownTimer?.cancel();
    _resendCountdownTimer = null;
    // Cancel the notification stage listener too.
    _notifStageSub?.cancel();
    _notifStageSub = null;
    _historyStageSub?.cancel();
    _historyStageSub = null;
  }

  void _startResendCountdown() {
    if (_driverAssigned || _orderDelivered) return;

    _cancelResendCountdown();

    final order = widget.orderResponse;
    DateTime? start;
    if (order != null) {
      start = DateTime.tryParse(order.createdAt);
    }
    _driverSearchStartTime = start ?? DateTime.now();

    final elapsed = DateTime.now().difference(_driverSearchStartTime!);
    final remaining = _kResendRevealDelay - elapsed;

    if (remaining.isNegative || remaining.inSeconds <= 0) {
      safeSetState(() {
        _showResendButton = true;
        _resendCountdownSeconds = 0;
      });
      return;
    }

    safeSetState(() {
      _showResendButton = false;
      _resendCountdownSeconds = remaining.inSeconds;
    });

    _resendRevealTimer = Timer(remaining, () {
      if (!mounted) return;
      if (_driverAssigned || _orderDelivered) return;
      _resendCountdownTimer?.cancel();
      _resendCountdownTimer = null;
      safeSetState(() {
        _showResendButton = true;
        _resendCountdownSeconds = 0;
      });
    });

    _resendCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _showResendButton) return;
      final elapsedNow = DateTime.now().difference(_driverSearchStartTime!);
      final left = _kResendRevealDelay - elapsedNow;
      safeSetState(() {
        _resendCountdownSeconds = left.isNegative ? 0 : left.inSeconds;
      });
    });
  }

  void _cancelResendCountdown() {
    _resendRevealTimer?.cancel();
    _resendRevealTimer = null;
    _resendCountdownTimer?.cancel();
    _resendCountdownTimer = null;
    _showResendButton = false;
    _resendCountdownSeconds = 0;
    _driverSearchStartTime = null;
  }

  // ── RESEND ORDER (re-create + re-broadcast) ──
  // Re-uses the SAME pickup / delivery / vehicle / fragility data the
  // client already entered: no need to walk back through the flow.
  //  1. createOrder(...)   → new order id
  //  2. acceptPrice(...)   → re-broadcast to nearby drivers
  //  3. restart polling + resend countdown for the new order id
  Future<void> _resendOrderRequest() async {
    if (_isResendingOrder) return;

    // Sanity: can't resend without the booking data.
    if (widget.pickup == null ||
        widget.delivery == null ||
        widget.selectedCategory == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).t('booking.unexpectedError'),
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _isResendingOrder = true);

    try {
      // Cancel any timers tied to the OLD order before starting fresh
      // ones for the new order id.
      _orderPollTimer?.cancel();
      _orderPollTimer = null;
      _locationPollTimer?.cancel();
      _locationPollTimer = null;
      _deliveryWatchTimer?.cancel();
      _deliveryWatchTimer = null;
      _cancelResendCountdown();

      print('[BookingSheet] resend vehicleTypeId(category)='
        '${widget.selectedCategory!.id}');

      // STEP 1 — re-create the order with the SAME data the client
      // already entered (pickup / delivery / vehicleTypeId / fragility).
      final newOrder = await BookingApiService.createOrder(
        pickupLat: widget.pickup!.latLng.latitude,
        pickupLng: widget.pickup!.latLng.longitude,
        dropoffLat: widget.delivery!.latLng.latitude,
        dropoffLng: widget.delivery!.latLng.longitude,
        vehicleTypeId: widget.selectedCategory!.id,
        fragility: widget.fragilityLevel ?? 0,
      );

      // Push the new order up to the parent so the rest of the app
      // (map, polling, etc.) sees the new id.
      widget.onOrderResponse(newOrder);
      _lastVerifiedOrderId = newOrder.id;

      // STEP 2 — re-accept the price so the new order is broadcast
      // to nearby drivers again.
      final accepted = await BookingApiService.acceptPrice(newOrder.id);
      widget.onOrderResponse(accepted);

      if (!mounted) return;

      // Restart polling for the new order id. _startOrderPolling
      // also re-arms _startResendCountdown internally so the user
      // gets a fresh wait window before the button can be tapped
      // again (prevents spamming).
      _startOrderPolling();

      setState(() => _isResendingOrder = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(LucideIcons.send, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  AppLocalizations.of(
                    context,
                  ).t('booking.requestSentToDrivers'),
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.fleetGreen,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          margin: const EdgeInsets.all(16),
          duration: const Duration(seconds: 3),
        ),
      );
    } on BookingApiException catch (e) {
      print('[BookingSheet] Resend failed (API): ${e.userMessage}');
      if (mounted) {
        setState(() => _isResendingOrder = false);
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
              label: AppLocalizations.of(context).t('common.retry'),
              textColor: Colors.white,
              onPressed: _resendOrderRequest,
            ),
          ),
        );
      }
    } catch (e) {
      print('[BookingSheet] Resend failed (unexpected): $e');
      if (mounted) {
        setState(() => _isResendingOrder = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).t('booking.unexpectedError'),
            ),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  void _onLocationFieldFocusChanged(bool focused) {
    // Re-evaluate AFTER the focus transition settles: chaining
    // pickup → delivery fires blur + focus within the same frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anyFocused =
          _pickupFocusNode.hasFocus || _deliveryFocusNode.hasFocus;
      // Keep the panel open while the GPS / permission flow is running.
      _setLocationSearchMode(anyFocused || _resolvingCurrentLocation);
    });
  }

  void _setLocationSearchMode(bool active) {
    if (_uiStep != BookingStep.locations) active = false;
    // Never collapse the panel mid-resolution — the permission dialog
    // temporarily steals focus and would otherwise close everything.
    if (!active && _resolvingCurrentLocation) return;
    if (_locationSearchMode == active) return;
    _locationSearchMode = active;
    _lastSheetSize = null; // re-arm the drag-to-collapse detector
    safeSetState(() {});
    frameSafe(() {
      if (!mounted || !_sheetController.isAttached) return;
      _sheetController.animateTo(
        active ? 0.92 : _getMinChildSize(),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    });
  }

  /// Dragging the sheet DOWN while searching (keyboard open) → leave
  /// search mode (unfocus → keyboard closes → sheet collapses).
  void _onSheetPositionChanged() {
    if (!_locationSearchMode || !_sheetController.isAttached) return;
    final size = _sheetController.size;
    final shrinking = _lastSheetSize != null && size < _lastSheetSize! - 0.002;
    _lastSheetSize = size;
    if (shrinking && size < 0.90) {
      _pickupFocusNode.unfocus();
      _deliveryFocusNode.unfocus();
    }
  }

  void _handleOrderMissing(String reason) {
    // ── BUILD-PHASE GUARD ──
    if (isBuildPhase) {
      frameSafe(() => _handleOrderMissing(reason));
      return;
    }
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

    _isResendingOrder = false;
    _showResendButton = false;
    _resendCountdownSeconds = 0;
    _driverSearchStartTime = null;

    _noDriversAvailable = false;
    _missingRecoveryScheduled = false;

    _resetDriverStageState();

    _restartAtLocationsPending = true;
    widget.onReset();
    _goToStep(BookingStep.locations);

    safeSnackBar(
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

      final current = widget.orderResponse!;
      final merged = _mergeOrderData(current, order);
      final stageBefore = _cachedDriverStage;
      _applyOrderStatusToStage(status);

      if (_orderDisplayDataChanged(current, merged)) {
        // Parent setState is frame-safe (HomeScreen._onOrderResponse)
        // and re-persists the snapshot with the fresh status.
        widget.onOrderResponse(merged);
      } else if (_cachedDriverStage != stageBefore && mounted) {
        setState(() {}); // flags advanced even if the status string is equal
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

    // ── BUILD-PHASE GUARD ──
    // Reached from didUpdateWidget (build) AND from timers/streams.
    if (isBuildPhase) {
      frameSafe(() => _handleOrderDelivered(fresh));
      return;
    }
    if (!mounted || _orderDelivered) return;

    print('[BookingSheet] Order DELIVERED — showing delivered section');

    _orderDelivered = true;
    _stopAllTimers();
    _driverAssigned = true;

    // Lock the indicator to the final stage (4 = Delivered).
    _driverReachedPickup = true;
    _driverPickedUp = true;
    _driverReachedDropoff = true;
    _cachedDriverStage = 4;

    final current = widget.orderResponse;
    if (current == null ||
        current.id != fresh.id ||
        current.status != fresh.status) {
      widget.onOrderResponse(fresh); // parent setState — now outside build
    }

    final driverId = fresh.driverId;
    if (_driverProfile == null && driverId != null && driverId.isNotEmpty) {
      _fetchDriverProfileBestEffort(driverId);
    }

    setState(() {
      if (_uiStep != BookingStep.driver) _uiStep = BookingStep.driver;
    });

    _animateSheetTo(0.55);
    HapticFeedback.mediumImpact();

    // ← THE FIX: was ScaffoldMessenger.of(context).showSnackBar(...)
    safeSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.circle_check, color: Colors.white, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                AppLocalizations.of(
                  context,
                ).t('booking.orderDeliveredSnackbar'),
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
          _fetchDriverProfileBestEffort(driverId, retriesLeft: retriesLeft - 1);
        });
      }
    }
  }

  Future<void> _handleDriverAssignedFromProps(OrderResponse order) async {
    if (order.driverId == null || order.driverId!.isEmpty) return;

    // ── BUILD-PHASE GUARD ──
    // Starts timers, replays the notification history (SnackBar!) and
    // calls setState → must never run synchronously inside build.
    if (isBuildPhase) {
      frameSafe(() => _handleDriverAssignedFromProps(order));
      return;
    }
    if (!mounted) return;

    print(
      '[BookingSheet] Loading driver details for driverId: ${order.driverId}',
    );

    // Driver accepted → hide the resend button + cancel its timers.
    _cancelResendCountdown();

    _startLocationPolling(order.driverId!);
    _startDeliveryWatch(order.id);

    // Notification-driven stage detection (replays history first).
    _startNotificationStageListener();

    await _fetchDriverProfileBestEffort(order.driverId!);

    if (mounted) {
      setState(() => _driverAssigned = true);
      _collapseSheetToBottom();
    }
  }

  // ── ORDER POLLING (driver search) ──
  void _startOrderPolling() {
    // ── BUILD-PHASE GUARD ── (starts the resend countdown → setState)
    if (isBuildPhase) {
      frameSafe(_startOrderPolling);
      return;
    }
    if (!mounted) return;
    if (_orderPollTimer != null) return;
    if (widget.orderResponse?.driverId != null) {
      print('[BookingSheet] Driver already assigned, skipping order polling');
      return;
    }

    print('[BookingSheet] Starting order polling...');
    _startResendCountdown();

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
      final status = order.status.toUpperCase();

      if (status == 'DELIVERED') {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderDelivered(order);
        return;
      }
      // FIX: terminal statuses were previously ignored here → the sheet
      // polled a dead order forever.
      if (status == 'COMPLETED') {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderAlreadyCompleted();
        return;
      }
      if (_isTerminalOrderStatus(status)) {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _handleOrderMissing('order status is ${order.status} while polling');
        return;
      }

      if ((order.status == 'DRIVER_ASSIGNED' || order.driverId != null) &&
          order.driverId != null) {
        _orderPollTimer?.cancel();
        _orderPollTimer = null;
        _cancelResendCountdown();
        _startLocationPolling(order.driverId!);
        _startDeliveryWatch(order.id);
        // ★ FIX (D4): parity with _handleDriverAssignedFromProps — the
        // polling-detected assignment must ALSO listen for stage notifications.
        _startNotificationStageListener();
        await _fetchDriverProfileBestEffort(order.driverId!);
        if (mounted) {
          setState(() => _driverAssigned = true);
          _collapseSheetToBottom();
        }
        widget.onOrderResponse(order);
      } else {
        // ── FIX: still searching — keep the displayed data in sync with
        // the server (repairs restored/partial orders and any field the
        // acceptPrice response didn't include). Push only when something
        // actually changed, to avoid redundant rebuilds every 5 s.
        final current = widget.orderResponse;
        if (current != null && mounted) {
          final merged = _mergeOrderData(current, order);
          if (_orderDisplayDataChanged(current, merged)) {
            widget.onOrderResponse(merged);
          }
        }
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

        // ── LIVE DRIVER STAGE — feed the new GPS fix into the
        // geofencing + movement-detection logic so the 5-step
        // progress indicator advances automatically as the driver
        // moves through the trip. See _updateDriverStageFromLocation
        // for the full algorithm.
        _updateDriverStageFromLocation(location.latLng);

        print(
          '[BookingSheet] Driver location updated: ${location.latitude}, ${location.longitude}',
        );
      }
    } catch (e) {
      print('[BookingSheet] Location poll error: $e');
    }
  }

  void _collapseSheetToBottom() {
    frameSafe(() {
      if (!mounted || !_sheetController.isAttached) return;
      _sheetController.animateTo(
        0.12,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _goToStep(BookingStep step) {
    if (step != BookingStep.locations) {
      frameSafe(() {
        if (!mounted) return;
        _pickupFocusNode.unfocus();
        _deliveryFocusNode.unfocus();
      });
      _locationSearchMode = false;
    }
    safeSetState(() => _uiStep = step);
    // Persist the pre-order draft step (no-op once an order exists).
    frameSafe(() {
      if (!mounted) return;
      widget.onStepChanged?.call(step);
    });
    switch (step) {
      case BookingStep.welcome:
        _animateSheetTo(0.50);
        break;
      case BookingStep.locations:
        _animateSheetTo(0.50);
        break;
      case BookingStep.vehicle:
        _animateSheetTo(0.55);
        frameSafe(_fetchCategoriesIfNeeded);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _syncCategoryScrollMeta(scrollToSelected: true),
        );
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
    frameSafe(() {
      if (!mounted || !_sheetController.isAttached) return;
      _sheetController.animateTo(
        size,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    });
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
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _syncCategoryScrollMeta(scrollToSelected: true),
        );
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

    _resetDriverStageState();

    setState(() => _orderLoading = true);
    try {
      final categoryId = widget.selectedCategory!.id;
      assert(
        !widget.selectedCategory!.vehicules.any((v) => v.id == categoryId),
        'vehicleTypeId equals a VEHICLE id — wrong identifier class',
      );
      print(
        '[BookingSheet] createOrder vehicleTypeId(category)=$categoryId '
        'familleId=${widget.selectedCategory!.familleId} '
        'code=${widget.selectedCategory!.code}',
      );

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
      if (!mounted) return;

      setState(() => _orderLoading = false);

      // ── NEW: dedicated "no drivers available" flow ──
      // Instead of showing the generic red snackbar (which says
      // "Something went wrong on our end" — confusing because the
      // backend is actually working fine, there are just no drivers),
      // we replace the fragility step's body with a clear, localized
      // panel telling the client to come back later.
      if (e.isNoDriversAvailable) {
        setState(() => _noDriversAvailable = true);
        // Collapse the sheet a bit so the panel reads well.
        _animateSheetTo(0.55);
        HapticFeedback.mediumImpact();
        return;
      }

      // ── Every other BookingApiException → keep the original snackbar ──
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
                      // Also hidden while the "no drivers" panel is shown
                      // so the panel is the clear focal point.
                      if (_uiStep != BookingStep.driver &&
                          !_locationSearchMode &&
                          !_noDriversAvailable)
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
        // ── NEW: if createOrder failed because no drivers were
        //    available, replace the fragility body with the
        //    dedicated "no drivers" panel. The fragility selection
        //    itself is preserved (widget.fragilityLevel still set),
        //    so if the client taps "Back to Booking" they return to
        //    the vehicle step and the fragility slider is still
        //    where they left it.
        if (_noDriversAvailable) return _buildNoDriversStep();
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
  // CURRENT LOCATION — shared GPS flow for pickup AND drop-off.
  // ═══════════════════════════════════════════════════════════

  /// TRUE when the pickup place was produced by the "Use current location"
  /// button: id 'current' (placeholder / fallback) or 'current_<lat>_<lng>'.
  /// These ids are persisted by ActiveOrderStorage, so the rule also holds
  /// after an app restart. Search selections never carry these ids.
  bool get _pickupUsedCurrentLocation {
    final p = widget.pickup;
    if (p == null) return false;
    return p.id == 'current' || p.id.startsWith('current_');
  }

  // ═══════════════════════════════════════════════════════════
  // CURRENT LOCATION — shared GPS flow for pickup AND drop-off.
  // FIXED: the permission dialog / GPS fix no longer kills the search
  // panel. ONE serialized permission request (shared with the map),
  // the panel stays open while resolving, and focus is settled at the
  // end (chain to drop-off, close, or hand focus BACK on failure) —
  // the client never has to tap the field a second time.
  // ═══════════════════════════════════════════════════════════
  Future<void> _resolveCurrentLocation({required bool isPickup}) async {
    if (_resolvingCurrentLocation) return; // one GPS flow at a time
    _resolvingCurrentLocation = true;

    final l = AppLocalizations.of(context);
    final previous = isPickup ? widget.pickup : widget.delivery;
    bool placeholderEmitted = false;
    bool failed = false;
    String? errorMessage;

    HapticFeedback.lightImpact();
    widget.onUseCurrentLocation?.call(); // blue dot (map shares the gate)

    void emit(LocationPlace? place) {
      if (!mounted) return;
      if (isPickup) {
        widget.onPickupChanged(place);
      } else {
        widget.onDeliveryChanged(place);
      }
    }

    try {
      // ONE serialized permission request — the map overlay's blue-dot
      // init awaits the SAME future, so Android shows a single dialog.
      final granted = await LocationService.handlePermission();
      if (!mounted) return;
      if (!granted) {
        failed = true;
        errorMessage = l.t('booking.locationPermissionDenied');
        return;
      }

      // Placeholder while the GPS fix + reverse geocode resolve.
      emit(
        LocationPlace(
          id: 'current',
          name: l.t('booking.gettingLocation'),
          address: l.t('booking.gettingLocation'),
          latLng: const LatLng(0, 0),
        ),
      );
      placeholderEmitted = true;

      final position = await LocationService.getCurrentPosition();
      if (!mounted) return;
      if (position == null) {
        failed = true;
        errorMessage = l.t('booking.locationUnavailable');
        return;
      }

      // ── Cameroon-only service area ──
      if (!isWithinCameroon(position.latitude, position.longitude)) {
        failed = true;
        errorMessage = l.t('booking.locationOutsideCameroon');
        return;
      }

      final address = await reverseGeocode(
        position.latitude,
        position.longitude,
      );
      if (!mounted) return;
      final displayName =
          address != 'Current Location'
              ? address
              : l.t('booking.yourCurrentLocation');
      emit(
        LocationPlace(
          id: 'current_${position.latitude}_${position.longitude}',
          name: displayName,
          address: address,
          latLng: LatLng(position.latitude, position.longitude),
        ),
      );
    } catch (e) {
      failed = true;
      errorMessage = l.t('booking.locationError', {'error': '$e'});
    } finally {
      _resolvingCurrentLocation = false;
      if (mounted) {
        // Never leave the fake "Getting your location…" placeholder (or a
        // bogus fallback point) in the field — restore what was there.
        if (failed && placeholderEmitted) emit(previous);
        _settleLocationFocus(isPickup: isPickup, failed: failed);
        if (errorMessage != null) {
          safeSnackBar(
            SnackBar(
              content: Text(errorMessage),
              backgroundColor: AppColors.error,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              margin: const EdgeInsets.all(16),
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    }
  }

  /// Focus hand-off after the GPS flow — the client never re-taps the field.
  ///  • failure            → focus BACK on the same field (type or retry)
  ///  • pickup + no drop-off → chain focus to the drop-off field
  ///  • otherwise          → close the keyboard & collapse the panel
  void _settleLocationFocus({required bool isPickup, required bool failed}) {
    if (failed) {
      (isPickup ? _pickupFocusNode : _deliveryFocusNode).requestFocus();
    } else if (isPickup && widget.delivery == null) {
      _deliveryFocusNode.requestFocus();
    } else {
      _pickupFocusNode.unfocus();
      _deliveryFocusNode.unfocus();
    }
    // Re-evaluate the panel size after the focus transition settles.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anyFocused =
          _pickupFocusNode.hasFocus || _deliveryFocusNode.hasFocus;
      _setLocationSearchMode(anyFocused);
    });
  }

  // ═══════════════════════════════════════════════════════════
  // LOCATIONS STEP — keyboard-aware search UX:
  //  tap a field → sheet expands into a near-fullscreen search panel,
  //  suggestions render INLINE under the field (above the keyboard),
  //  pickup selection auto-focuses the delivery field.
  //  "Use current location" is offered on BOTH fields — but on the
  //  drop-off ONLY when the pickup did NOT use its own current-location
  //  button (otherwise both points would be the same GPS fix).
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
          onUseCurrentLocation: () => _resolveCurrentLocation(isPickup: true),
          googleApiKey: widget.googleApiKey,
        ),
        const SizedBox(height: 12),

        // ── DELIVERY ──
        // The current-location tile appears ONLY when the pickup was not
        // set via its own current-location button. Passing null makes
        // LocationAutocompleteField hide the tile automatically; when the
        // pickup is cleared or replaced by a search result, the tile
        // returns on the next rebuild.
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
          onUseCurrentLocation:
              _pickupUsedCurrentLocation
                  ? null
                  : () => _resolveCurrentLocation(isPickup: false),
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
  // VEHICLE STEP — CATEGORY-ONLY SELECTION
  // UPDATED:
  //  • The "Available vehicles" list is GONE — the client picks a
  //    vehicle TYPE and continues; the backend assigns the actual
  //    vehicle/driver (createOrder already sends only the type id).
  //  • The horizontal carousel is replaced by a 2-column GRID so
  //    every category is visible at once (no hidden swipe), with a
  //    "{count} types" header making the scope explicit.
  //  • Continue logic, order creation, restore & persistence are
  //    unchanged (selectedApiVehicle plumbing stays, simply null).
  // ═══════════════════════════════════════════════════════════
  Widget _buildVehicleStep() {
    final l = AppLocalizations.of(context);
    final categories = _categories;
    final selected = widget.selectedCategory;
    // Restored snapshots carry a lightweight category whose vehicules
    // list is re-hydrated later — the restored apiVehicle keeps that
    // selection valid (same availability rule as the previous flow).
    final bool canContinue =
        selected != null &&
        (selected.vehicules.isNotEmpty || widget.selectedApiVehicle != null);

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
              selected != null
                  ? _buildCompactExpandedDetails(selected)
                  : const SizedBox.shrink(),
        ),
        const SizedBox(height: 12),
        // ── Types header: the count chip tells the client exactly how
        //    many categories exist — nothing hides behind a swipe.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l.t('booking.vehicleTypes'),
              style: AppTypography.labelLg.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.deepNavy.withOpacity(0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                l.t('booking.vehicleTypesCount', {
                  'count': '${categories.length}',
                }),
                style: AppTypography.labelMd.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppColors.deepNavy,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildCategoryCarousel(categories),
        const SizedBox(height: 8),
        _buildCategoryDots(categories.length),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child:
              _categoryCanScrollRight
                  ? Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Center(
                      child: Text(
                        l.t('booking.swipeForMore'),
                        style: AppTypography.labelMd.copyWith(
                          fontSize: 10,
                          color: AppColors.outline,
                        ),
                      ),
                    ),
                  )
                  : const SizedBox.shrink(),
        ),
        const SizedBox(height: 10),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child:
              canContinue
                  ? _buildContinueButton(
                    l.t('booking.continueFragility'),
                    () => _goToStep(BookingStep.fragility),
                  )
                  : selected == null
                  ? Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    child: Center(
                      child: Text(
                        l.t('booking.selectCategoryHint'),
                        textAlign: TextAlign.center,
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.outline,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                  : const SizedBox.shrink(),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // CATEGORY CAROUSEL — horizontal scroll KEPT (scales to 20+
  // types without pushing the rest of the step off-screen), now
  // with live DOT INDICATORS (tappable → scroll to that type),
  // edge fades + a swipe hint so hidden cards are discoverable.
  // ═══════════════════════════════════════════════════════════
  void _onCategoryScroll() {
    final c = _categoryScrollController;
    if (!c.hasClients || _categories.isEmpty) return;
    final pos = c.position;
    final max = pos.maxScrollExtent;
    final offset = pos.pixels;
    final last = _categories.length - 1;
    var index = max <= 0 ? 0 : (offset / _kCategoryStride).round();
    if (index < 0) index = 0;
    if (index > last) index = last;
    final canLeft = offset > 4;
    final canRight = offset < max - 4;
    if (index == _categoryActiveIndex &&
        canLeft == _categoryCanScrollLeft &&
        canRight == _categoryCanScrollRight) {
      return;
    }
    safeSetState(() {
      _categoryActiveIndex = index;
      _categoryCanScrollLeft = canLeft;
      _categoryCanScrollRight = canRight;
    });
  }

  void _syncCategoryScrollMeta({bool scrollToSelected = false}) {
    if (!mounted) return;
    final c = _categoryScrollController;
    if (!c.hasClients || _categories.isEmpty) return;
    final max = c.position.maxScrollExtent;
    if (scrollToSelected && widget.selectedCategory != null) {
      final i = _categories.indexWhere(
        (x) => x.id == widget.selectedCategory!.id,
      );
      if (i > 0) {
        var target = i * _kCategoryStride;
        if (target > max) target = max;
        c.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    }
    final offset = c.position.pixels;
    final last = _categories.length - 1;
    var index = max <= 0 ? 0 : (offset / _kCategoryStride).round();
    if (index < 0) index = 0;
    if (index > last) index = last;
    safeSetState(() {
      _categoryActiveIndex = index;
      _categoryCanScrollLeft = offset > 4;
      _categoryCanScrollRight = offset < max - 4;
    });
  }

  void _scrollToCategory(int index) {
    final c = _categoryScrollController;
    if (!c.hasClients) return;
    HapticFeedback.selectionClick();
    var target = index * _kCategoryStride;
    final max = c.position.maxScrollExtent;
    if (target > max) target = max;
    if (target < 0) target = 0;
    c.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildCategoryCarousel(List<VehicleCategory> categories) {
    return SizedBox(
      height: _kCategoryCarouselHeight,
      child: Stack(
        children: [
          ListView.builder(
            controller: _categoryScrollController,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 2),
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];
              final isSelected = widget.selectedCategory?.id == category.id;
              return _buildCategoryCard(
                category: category,
                isSelected: isSelected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  widget.onCategorySelected(isSelected ? null : category);
                  // Keep the parent contract intact (clears the plate
                  // badge upstream, exactly like the previous flow).
                  if (!isSelected) {
                    widget.onApiVehicleSelected(null);
                  }
                },
              );
            },
          ),
          if (_categoryCanScrollLeft)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: _categoryEdgeFade(left: true),
            ),
          if (_categoryCanScrollRight)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: _categoryEdgeFade(left: false),
            ),
        ],
      ),
    );
  }

  Widget _categoryEdgeFade({required bool left}) {
    return IgnorePointer(
      child: Container(
        width: 26,
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: left ? Alignment.centerLeft : Alignment.centerRight,
            end: left ? Alignment.centerRight : Alignment.centerLeft,
            colors: [
              AppColors.surfaceContainerLowest,
              AppColors.surfaceContainerLowest.withOpacity(0.0),
            ],
          ),
        ),
        child: Icon(
          left ? LucideIcons.chevron_left : LucideIcons.chevron_right,
          size: 14,
          color: AppColors.outline,
        ),
      ),
    );
  }

  // ── One category card: icon, name (2 lines), code • capacity,
  // base fare, check badge. Zero-vehicle types keep the availability
  // rule: selectable, dimmed + "Busy", Continue stays hidden.
  Widget _buildCategoryCard({
    required VehicleCategory category,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final l = AppLocalizations.of(context);
    final bool unavailable = category.vehicules.isEmpty && !isSelected;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        width: _kCategoryCardWidth,
        margin: const EdgeInsets.only(right: _kCategoryCardSpacing),
        padding: const EdgeInsets.all(10),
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
        child: Opacity(
          opacity: unavailable ? 0.55 : 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _buildCategoryIcon(
                    category,
                    size: 38,
                    iconSize: 19,
                    fallbackColor: AppColors.deepNavy,
                    backgroundColor:
                        isSelected
                            ? AppColors.fleetGreen.withOpacity(0.12)
                            : AppColors.surfaceContainerHigh,
                    borderRadius: 10,
                  ),
                  const Spacer(),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: isSelected ? 18 : 0,
                    height: isSelected ? 18 : 0,
                    decoration: const BoxDecoration(
                      color: AppColors.fleetGreen,
                      shape: BoxShape.circle,
                    ),
                    child:
                        isSelected
                            ? const Icon(
                              LucideIcons.check,
                              color: Colors.white,
                              size: 11,
                            )
                            : null,
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                category.nom,
                style: AppTypography.labelLg.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                '${category.code} • ${category.capacityDisplay}',
                style: AppTypography.labelMd.copyWith(
                  fontSize: 9,
                  color: AppColors.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
             
              if (unavailable) ...[
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.navOrange.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    l.t('common.busy'),
                    style: AppTypography.labelMd.copyWith(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.navOrange,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ── DOT INDICATORS — one dot per type, active dot elongates.
  // Tappable: jumps the carousel straight to that type (no hunting
  // through 20 cards). Compacts automatically past 12 types.
  Widget _buildCategoryDots(int count) {
    if (count <= 1) return const SizedBox.shrink();
    final compact = count > 12;
    final dot = compact ? 4.0 : 6.0;
    final activeW = compact ? 12.0 : 18.0;
    final gap = compact ? 3.0 : 5.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(count, (i) {
        final active = i == _categoryActiveIndex;
        return GestureDetector(
          onTap: () => _scrollToCategory(i),
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: gap / 2, vertical: 6),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              width: active ? activeW : dot,
              height: dot,
              decoration: BoxDecoration(
                color:
                    active
                        ? AppColors.fleetGreen
                        : AppColors.outlineVariant.withOpacity(0.7),
                borderRadius: BorderRadius.circular(dot),
              ),
            ),
          ),
        );
      }),
    );
  }

  // ── Compact Expanded Details — category confirmation card.
  // UPDATED: the "Available vehicles" horizontal list is REMOVED.
  // The client selects the TYPE only; the backend assigns the actual
  // vehicle. The zero-vehicle warning (availability guard) is kept.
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

  // ── Compact Route Summary ──
  Widget _buildCompactRouteSummary() {
    final l = AppLocalizations.of(context);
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
                  widget.pickup?.name ?? l.t('booking.pickup'),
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
                  widget.delivery?.name ?? l.t('booking.delivery'),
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
  // FRAGILITY STEP — self-explanatory slider
  // The client is told, in plain words:
  //   1. the title asks the real question ("Can your goods break easily?")
  //   2. the subtitle says exactly what the slider does
  //   3. a card defines "fragile" vs "strong" with everyday examples
  //   4. a direction hint sits above the slider (left = strong, right = fragile)
  //   5. both slider ends are labeled with icons, and dragging shows
  //      the current value in a bubble
  // ═══════════════════════════════════════════════════════════
  Widget _buildFragilityStep() {
    final currentLevel = widget.fragilityLevel ?? 0;
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                l.t('booking.fragilityTitle'),
                style: AppTypography.headlineMd.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            GestureDetector(
              onTap: () => _goToStep(BookingStep.vehicle),
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l.t('common.back'),
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.fleetGreen,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          l.t('booking.fragilitySubtitle'),
          style: AppTypography.bodySm.copyWith(
            color: AppColors.onSurfaceVariant,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 14),

        // ── "What does fragile mean?" explainer card ──
        _buildFragilityExplainerCard(l),
        const SizedBox(height: 20),

        // ── Current level badge ──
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
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _fragilityLabel(currentLevel),
              textAlign: TextAlign.center,
              style: AppTypography.labelLg.copyWith(
                color: AppColors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        // ── Explicit direction hint above the slider ──
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                LucideIcons.chevron_left,
                size: 14,
                color: AppColors.fleetGreen,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  l.t('booking.fragilitySlideDirections'),
                  textAlign: TextAlign.center,
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                LucideIcons.chevron_right,
                size: 14,
                color: AppColors.navOrange,
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),

        // ── The slider (value bubble appears while dragging) ──
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: _fragilityColor(currentLevel),
            inactiveTrackColor: AppColors.outlineVariant.withOpacity(0.3),
            thumbColor: _fragilityColor(currentLevel),
            overlayColor: _fragilityColor(currentLevel).withOpacity(0.2),
            trackHeight: 6,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 13),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 26),
            valueIndicatorColor: _fragilityColor(currentLevel),
            valueIndicatorTextStyle: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          child: Slider(
            value: currentLevel.toDouble(),
            min: 0,
            max: 10,
            divisions: 10,
            label: '$currentLevel',
            onChanged: (value) {
              HapticFeedback.lightImpact();
              widget.onFragilitySelected(value.toInt());
            },
          ),
        ),

        // ── Labeled ends: Strong (left) / Fragile (right) ──
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _buildSliderEndLabel(
              icon: LucideIcons.shield_check,
              color: AppColors.fleetGreen,
              label: l.t('booking.verySturdy'),
              alignRight: false,
            ),
            _buildSliderEndLabel(
              icon: LucideIcons.triangle_alert,
              color: AppColors.navOrange,
              label: l.t('booking.extremelyFragile'),
              alignRight: true,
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

  // ── Explainer card: defines "fragile" with everyday examples ──
  Widget _buildFragilityExplainerCard(AppLocalizations l) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.deepNavy.withOpacity(0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.deepNavy.withOpacity(0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.info, size: 16, color: AppColors.deepNavy),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l.t('booking.fragilityExplainTitle'),
                  style: AppTypography.labelLg.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.deepNavy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildFragilityMeaningRow(
            icon: LucideIcons.shield_check,
            color: AppColors.fleetGreen,
            text: l.t('booking.fragilityExplainStrong'),
          ),
          const SizedBox(height: 8),
          _buildFragilityMeaningRow(
            icon: LucideIcons.triangle_alert,
            color: AppColors.navOrange,
            text: l.t('booking.fragilityExplainFragile'),
          ),
        ],
      ),
    );
  }

  Widget _buildFragilityMeaningRow({
    required IconData icon,
    required Color color,
    required String text,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              text,
              style: AppTypography.bodySm.copyWith(
                fontSize: 12,
                height: 1.4,
                color: AppColors.onSurface,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSliderEndLabel({
    required IconData icon,
    required Color color,
    required String label,
    required bool alignRight,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!alignRight) ...[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: AppTypography.labelMd.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
        if (alignRight) ...[
          const SizedBox(width: 5),
          Icon(icon, size: 14, color: color),
        ],
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // NO DRIVERS AVAILABLE STEP
  // ─────────────────────────────────────────────────────────
  // Shown when createOrder fails because no drivers are available
  // near the pickup location. Replaces the fragility step body
  // (the loading spinner is gone by now) with a clear, localized
  // message and two actions:
  //   • "Try Again Later"   → resets the flow so the client can
  //                          come back later with a fresh start
  //   • "Back to Booking"   → returns to the vehicle step so the
  //                          client can pick a different vehicle
  // Colors used:
  //   - navOrange   → warning icon (matches the existing "warning"
  //                   palette used elsewhere in the app)
  //   - error       → small "X" badge (signals "unavailable")
  //   - fleetGreen  → primary CTA (matches the rest of the flow)
  //   - deepNavy    → info hint box (matches the route summary style)
  // ═══════════════════════════════════════════════════════════
  Widget _buildNoDriversStep() {
    final l = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 24),

        // ── Icon: orange truck + red "X" badge ──
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppColors.navOrange.withOpacity(0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.truck,
                  size: 44,
                  color: AppColors.navOrange,
                ),
              ),
              Positioned(
                right: -4,
                bottom: -4,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.error,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                  ),
                  child: const Icon(
                    LucideIcons.x,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // ── Title ──
        Text(
          l.t('booking.noDriversAvailableTitle'),
          style: AppTypography.headlineMd.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: AppColors.onSurface,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),

        // ── Message ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            l.t('booking.noDriversAvailableMessage'),
            style: AppTypography.bodyMd.copyWith(
              color: AppColors.onSurfaceVariant,
              height: 1.5,
              fontSize: 14,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 16),

        // ── Info hint box (same style as the route summary box) ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.deepNavy.withOpacity(0.05),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.deepNavy.withOpacity(0.08)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  LucideIcons.info,
                  size: 16,
                  color: AppColors.deepNavy.withOpacity(0.7),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.t('booking.noDriversAvailableHint'),
                    style: AppTypography.bodySm.copyWith(
                      color: AppColors.onSurfaceVariant,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 28),

        // ── Primary CTA: "Try Again Later" (resets the flow) ──
        GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            // Clear the flag + reset the whole booking so the client
            // gets a fresh start when they come back later.
            setState(() => _noDriversAvailable = false);
            _restartAtLocationsPending = true;
            widget.onReset();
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
                  const Icon(
                    LucideIcons.rotate_cw,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    l.t('booking.tryAgainLater'),
                    style: AppTypography.labelLg.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // ── Secondary action: "Back to Booking" ──
        GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            // Just clear the flag — the client goes back to the
            // vehicle step to pick a different category/vehicle.
            // The fragility slider value is preserved by the parent
            // (widget.fragilityLevel) so they don't lose it.
            setState(() => _noDriversAvailable = false);
            _goToStep(BookingStep.vehicle);
          },
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.outlineVariant.withOpacity(0.5),
              ),
            ),
            child: Center(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    LucideIcons.chevron_left,
                    color: AppColors.onSurface,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l.t('booking.goBackToEdit'),
                    style: AppTypography.labelLg.copyWith(
                      color: AppColors.onSurface,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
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
                              ? l.t('booking.confirmWithPrice', {
                                'price': CurrencyFormatter.formatFCFA(price),
                              })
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

  // ═══════════════════════════════════════════════════════════
  // DRIVER SEARCHING STEP
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverSearchingStep() {
    final l = AppLocalizations.of(context);
    final order = widget.orderResponse;

    // ── HIDE the "Searching for driver" panel once the resend card is
    // shown (or a resend is in progress). Keeping "Searching" visible
    // at that point would be misleading — we're actually waiting for
    // the client to confirm a re-broadcast, not actively searching.
    // The panel reappears automatically once the resend succeeds:
    //   _resendOrderRequest → _startOrderPolling → _startResendCountdown
    //   re-arms with _showResendButton = false.
    final bool resendActive = _showResendButton || _isResendingOrder;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── SEARCHING PANEL (hidden while the resend card is visible) ──
        // Contains: "Searching for driver" badge + order details card
        // + "You'll be notified" hint. All three are hidden together
        // so the resend card becomes the clear focal point.
        if (!resendActive) ...[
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
        ] else ...[
          // Tiny top spacer so the resend card isn't glued to the
          // top of the sheet when the searching panel is hidden.
          const SizedBox(height: 24),
        ],

        // ──────────────────────────────────────────────────────────
        // RESEND REQUEST — centered, prominent call-to-action.
        // Two states, both rendered by _buildResendSection():
        //   1. While the wait is still active → a subtle one-line
        //      countdown hint ("Resend option in 04:59").
        //   2. Once the wait has elapsed AND no driver has accepted
        //      → a prominent CENTERED CARD with an alert icon, an
        //      explanatory title ("No driver has accepted your order
        //      yet"), a subtitle explaining what tapping does, and
        //      a solid orange "Resend Request" button below.
        // The card is the natural focal point of this state — it
        // tells the client exactly what happened and what they can
        // do about it.
        // ──────────────────────────────────────────────────────────
        _buildResendSection(),

        const SizedBox(height: 12),
        _buildCancelOrderButton(),
        const SizedBox(height: 8),
      ],
    );
  }

  // ── ORDER MISSING RECOVERY STEP ──
  Widget _buildOrderMissingStep() {
    final l = AppLocalizations.of(context);

    // Schedule the recovery ONCE (never call it directly from build).
    if (!_missingRecoveryScheduled) {
      _missingRecoveryScheduled = true;
      frameSafe(() {
        _missingRecoveryScheduled = false;
        if (!mounted) return;
        final stillMissing =
            widget.orderResponse == null &&
            (_uiStep == BookingStep.driver || _uiStep == BookingStep.pricing);
        if (stillMissing) {
          _handleOrderMissing('order missing while on driver/pricing step');
        }
      });
    }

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

  // ═════════════════════════════════════════════════════════════════
  // LIVE DRIVER STAGE DETECTION
  // ─────────────────────────────────────────────────────────────────
  /// Public entry point used by _buildDriverProgressIndicator.
  /// PURE READ during build: the cache commit is deferred to after the frame.
  int _getCurrentDriverStage() {
    final computed = _computeDriverStage();
    if (computed > _cachedDriverStage) {
      final pending = computed;
      frameSafe(() {
        if (!mounted) return;
        if (pending > _cachedDriverStage) _cachedDriverStage = pending;
      });
      return computed;
    }
    return _cachedDriverStage;
  }

  /// Recomputes the stage from all available signals.
  /// ⚠️ PURE READ — runs inside build(). No field writes here.
  /// ★ FIX: uses the SAME status vocabulary the driver app / TOS use
  /// (IN_PROGRESS, DRIVER_ARRIVED, ARRIVED_DESTINATION were missing).
  int _computeDriverStage() {
    if (_orderDelivered) return 4;
    final status = (widget.orderResponse?.status ?? '').toUpperCase().trim();
    final statusStage = _stageFromOrderStatus(status) ?? 0;
    final geoStage = _stageFromGeofence();
    return _maxInt(statusStage, geoStage);
  }

  /// Derives a stage purely from GPS + geofencing + sticky flags.
  /// Returns 0..4. Called as a fallback when the backend status
  /// is just "DRIVER_ASSIGNED" or doesn't tell us where the
  /// driver currently is.
  int _stageFromGeofence() {
    // Stage 4 — driver at dropoff after pickup
    if (_driverReachedDropoff && _driverPickedUp) return 4;

    // Stage 3 — driver picked up cargo and is heading to dropoff
    if (_driverPickedUp) return 3;

    // Stage 2 — driver at pickup but hasn't moved yet
    // (set when _driverReachedPickup becomes true AND the driver
    // hasn't started moving away from pickup)
    if (_driverReachedPickup) return 2;

    // Stage 1 — driver has been seen moving but hasn't reached
    // pickup yet. Only counts if we have a previous position (i.e.
    // we've actually observed the driver moving at least once).
    if (_lastDriverPos != null) return 1;

    // Stage 0 — driver just assigned, no GPS movement observed yet
    return 0;
  }

  /// Tiny max helper (dart:math import is heavy for one line).
  int _maxInt(int a, int b) => a > b ? a : b;

  /// ★ Authoritative TOS status → progress stage (0..4).
  /// Mirrors the DRIVER app's `_phaseFromApiStatus` vocabulary EXACTLY:
  ///   DRIVER_ASSIGNED / DRIVER_ARRIVING      → 1 (to pickup)
  ///   DRIVER_ARRIVED / AT_PICKUP             → 2 (at pickup / picking up)
  ///   PICKED_UP                              → 2 (picked up)
  ///   IN_PROGRESS / IN_TRANSIT               → 3 (to drop-off)  ← IN_PROGRESS
  ///     is what TOS actually sets on PATCH /pickup (was MISSING before)
  ///   ARRIVED_DESTINATION                    → 3 (handover pending)
  ///   DELIVERED / COMPLETED                  → 4
  /// Returns null for unknown statuses (geofence still applies).
  int? _stageFromOrderStatus(String rawStatus) {
    switch (rawStatus.toUpperCase().trim()) {
      case 'DRIVER_ASSIGNED':
      case 'DRIVER_ARRIVING':
      case 'EN_ROUTE_PICKUP':
      case 'TO_PICKUP':
      case 'PICKING_UP':
      case 'HEADING_TO_PICKUP':
      case 'GOING_TO_PICKUP':
        return 1;
      case 'DRIVER_ARRIVED':
      case 'AT_PICKUP':
      case 'ARRIVED_PICKUP':
      case 'PICKED_UP':
      case 'PICKEDUP':
      case 'CARGO_PICKED':
      case 'LOADED':
        return 2;
      case 'IN_PROGRESS': // ★ the real post-pickup status — was missing
      case 'IN_TRANSIT':
      case 'EN_ROUTE_DROPOFF':
      case 'TO_DROPOFF':
      case 'DELIVERING':
      case 'ON_THE_WAY':
      case 'EN_ROUTE':
      case 'ARRIVED_DESTINATION':
      case 'AT_DROPOFF':
      case 'ARRIVED_DROPOFF':
        return 3;
      case 'DELIVERED':
      case 'COMPLETED':
        return 4;
      default:
        return null;
    }
  }

  /// ★ Applies an AUTHORITATIVE status to the sticky stage flags + cache.
  /// ASYNC CONTEXTS ONLY (poll / notification handlers) — never build().
  /// Keeps the geofence flags consistent with the backend so GPS can
  /// legitimately push the stage further (e.g. arrived at drop-off),
  /// and the monotonic cache guarantees it can never regress.
  void _applyOrderStatusToStage(String rawStatus) {
    final stage = _stageFromOrderStatus(rawStatus);
    if (stage == null) return;
    if (stage >= 2) _driverReachedPickup = true;
    if (stage >= 3) _driverPickedUp = true;
    if (stage >= 4) _driverReachedDropoff = true;
    if (stage > _cachedDriverStage) _cachedDriverStage = stage;
  }

  void _updateDriverStageFromLocation(LatLng driverPos) {
    if (!mounted) return;
    if (widget.orderResponse == null) return;
    if (_orderDelivered) return; // already at final stage

    // Need both pickup and delivery coordinates to do geofencing.
    // Fall back to "movement only" detection if either is missing.
    final pickupLatLng = widget.pickup?.latLng;
    final deliveryLatLng = widget.delivery?.latLng;

    double distToPickupM = double.infinity;
    double distToDropoffM = double.infinity;

    if (pickupLatLng != null) {
      distToPickupM = calculateDistanceKm(driverPos, pickupLatLng) * 1000.0;
    }
    if (deliveryLatLng != null) {
      distToDropoffM = calculateDistanceKm(driverPos, deliveryLatLng) * 1000.0;
    }

    // ── Sticky geofence: driver reached pickup?
    if (!_driverReachedPickup &&
        pickupLatLng != null &&
        distToPickupM <= _kPickupGeofenceM) {
      print(
        '[BookingSheet] 🎯 Driver reached PICKUP '
        '(${distToPickupM.toStringAsFixed(0)}m away)',
      );
      _driverReachedPickup = true;
      HapticFeedback.lightImpact();
    }

    // ── Sticky geofence: driver reached dropoff?
    if (!_driverReachedDropoff &&
        deliveryLatLng != null &&
        distToDropoffM <= _kDropoffGeofenceM) {
      print(
        '[BookingSheet] 🎯 Driver reached DROPOFF '
        '(${distToDropoffM.toStringAsFixed(0)}m away)',
      );
      _driverReachedDropoff = true;
    }

    // ── Movement-based pickup detection: driver was at pickup,
    // has now moved away from it, and is heading toward dropoff.
    // This is the moment we transition stage 2 → 3.
    if (_driverReachedPickup && !_driverPickedUp) {
      final lastPos = _lastDriverPos;
      if (lastPos != null) {
        final movedM = calculateDistanceKm(lastPos, driverPos) * 1000.0;
        // Conditions for "picked up":
        //  • driver moved more than the movement threshold
        //  • driver is now OUTSIDE the pickup geofence
        //  • driver is closer to dropoff than to pickup
        //    (so we don't trigger if they're wandering near pickup)
        if (movedM > _kMovementThresholdM &&
            distToPickupM > _kPickupGeofenceM &&
            distToDropoffM < distToPickupM) {
          print(
            '[BookingSheet] 📦 Driver PICKED UP — moving toward '
            'dropoff (moved ${movedM.toStringAsFixed(0)}m, '
            '${distToPickupM.toStringAsFixed(0)}m from pickup, '
            '${distToDropoffM.toStringAsFixed(0)}m from dropoff)',
          );
          _driverPickedUp = true;
          HapticFeedback.lightImpact();
        }
      }
    }

    // ── Update the previous-position tracker for the next poll.
    _lastDriverPos = driverPos;
    if (_driverFirstSeenAt == null) {
      _driverFirstSeenAt = DateTime.now();
    }

    // ── Recompute the stage and bump the cache forward if it
    // advanced. setState so the indicator re-renders with the
    // new current step.
    final newStage = _computeDriverStage();
    if (newStage > _cachedDriverStage) {
      print(
        '[BookingSheet] 📍 Driver stage advanced: '
        '$_cachedDriverStage → $newStage',
      );
      _cachedDriverStage = newStage;
      if (mounted) setState(() {});
    }
  }

  /// Resets ALL driver-stage state. Called from:
  ///   • _handleOrderMissing (order became invalid)
  ///   • didUpdateWidget's "all cleared" branch (flow reset)
  ///   • _handleOrderDelivered (lock to final state — only the
  ///     cache is bumped, sticky flags stay set)
  void _resetDriverStageState() {
    _cachedDriverStage = 0;
    _lastDriverPos = null;
    _driverReachedPickup = false;
    _driverPickedUp = false;
    _driverReachedDropoff = false;
    _driverFirstSeenAt = null;
    _lastProcessedNotifId = null;
  }

  void _startNotificationStageListener() {
    _notifStageSub?.cancel();
    _notifStageSub = null;
    _historyStageSub?.cancel();
    _historyStageSub = null;

    // Replay notifications that arrived BEFORE the listener existed.
    // Deferred: the replay can advance the stage to "Delivered" and show
    // a SnackBar → illegal during build.
    frameSafe(_checkNotificationHistory);

    _notifStageSub = NotificationSocketService.instance.notificationStream
        .listen(
          (notification) => _handleStageNotification(notification),
          onError: (e) => print('[BookingSheet] Notif stream error: $e'),
        );

    _historyStageSub = NotificationService.instance.historyStream.listen((
      history,
    ) {
      if (history.isEmpty) return;
      _handleStageNotification(history.first);
    }, onError: (e) => print('[BookingSheet] History stream error: $e'));
  }

  /// Scans the notification history for stage-relevant notifications
  /// that may have arrived before the listener was started. Processes
  /// each one in order (oldest first) so the stage advances correctly.
  void _checkNotificationHistory() {
    final history = NotificationService.instance.notificationHistory;
    if (history.isEmpty) return;

    final currentOrderId = widget.orderResponse?.id;
    if (currentOrderId == null || currentOrderId.isEmpty) return;

    // Process ALL notifications for this order (oldest first so
    // the stage advances in the right order).
    for (int i = history.length - 1; i >= 0; i--) {
      final notif = history[i];
      _handleStageNotification(notif, skipOrderIdCheck: false);
    }
  }

  void _handleStageNotification(
    Map<String, dynamic> notification, {
    bool skipOrderIdCheck = false,
  }) {
    // ── BUILD-PHASE GUARD ── (history replay can be triggered from build)
    if (isBuildPhase) {
      frameSafe(
        () => _handleStageNotification(
          notification,
          skipOrderIdCheck: skipOrderIdCheck,
        ),
      );
      return;
    }
    if (!mounted) return;
    if (_orderDelivered) return;
    if (widget.orderResponse == null) return;

    // Deduplicate.
    final notifId = notification['id'];
    if (notifId != null && notifId == _lastProcessedNotifId) return;

    // Only notifications for the CURRENT order.
    if (!skipOrderIdCheck) {
      final currentOrderId = widget.orderResponse!.id;
      final notifOrderId = _extractOrderIdFromNotification(notification);
      if (notifOrderId != null &&
          notifOrderId.isNotEmpty &&
          notifOrderId != currentOrderId) {
        return;
      }
    }

    final stage = _stageFromNotification(notification);
    if (stage < 0) return;

    _lastProcessedNotifId = notifId;

    if (stage > _cachedDriverStage) {
      print(
        '[BookingSheet] 🔔 Notification advanced stage: '
        '$_cachedDriverStage → $stage '
        '(type=${notification['type']}, title=${notification['title']})',
      );
      _cachedDriverStage = stage;
      if (stage >= 2) {
        _driverReachedPickup = true;
        _driverPickedUp = true;
      }
      if (stage >= 4) {
        _driverReachedDropoff = true;
      }

      if (stage == 4 && !_orderDelivered) {
        // ★ FIX (D5): fetch the AUTHORITATIVE order before declaring
        // delivery — the parent state + snapshot must record DELIVERED,
        // not the stale DRIVER_ASSIGNED snapshot.
        _deliverFromNotification();
        return;
      }

      setState(() {});
      // ★ Notifications are ACCELERATORS, REST stays the source of truth:
      // pull the authoritative status immediately so the parent order,
      // the persisted snapshot and the indicator all converge at once.
      _pollDeliveryStatus();
    }
  }

  /// ★ NEW — a "delivered" notification arrived. Verify with TOS, then
  /// run the normal delivered flow with a FRESH order (status DELIVERED).
  /// Falls back to a local DELIVERED copy if the fetch fails, so the UI
  /// never stalls; the next poll / restore re-hydrates the real data.
  Future<void> _deliverFromNotification() async {
    final id = widget.orderResponse?.id;
    OrderResponse? fresh;
    if (id != null && id.isNotEmpty) {
      try {
        fresh = await BookingApiService.getOrderById(id);
      } catch (_) {}
    }
    if (!mounted || _orderDelivered) return;
    final current = widget.orderResponse;
    if (current == null) return;

    if (fresh != null && fresh.status.toUpperCase() == 'COMPLETED') {
      _stopAllTimers();
      _handleOrderAlreadyCompleted();
      return;
    }
    final delivered =
        (fresh != null && fresh.status.toUpperCase() == 'DELIVERED')
            ? fresh
            : current.copyWith(status: 'DELIVERED');
    _handleOrderDelivered(delivered);
  }

  /// Extracts the orderId from a notification, checking multiple
  /// possible locations in the notification data structure.
  String? _extractOrderIdFromNotification(Map<String, dynamic> notification) {
    // Direct field (set by _handleOrderAccepted in NotificationSocketService)
    final orderId = notification['orderId'];
    if (orderId != null && orderId.toString().isNotEmpty) {
      return orderId.toString();
    }

    // Inside metadata (from FCM data or socket metadata)
    final metadata = notification['metadata'];
    if (metadata is Map<String, dynamic>) {
      final metaOrderId = metadata['orderId'] ?? metadata['order_id'];
      if (metaOrderId != null && metaOrderId.toString().isNotEmpty) {
        return metaOrderId.toString();
      }
    }

    return null;
  }

  /// Maps a notification to a driver stage 0..4 (-1 = not stage-relevant).
  /// ★ Three layers, most reliable first:
  ///   1. Explicit `metadata.stage` hint sent by the driver app
  ///      (deterministic, language-proof — see driver Edit D1/D2).
  ///   2. The driver's ACTUAL TNOT event names / templateNames
  ///      (PACKAGE_PICKED_UP / order_pickup / order_dropoff / …).
  ///   3. Legacy fuzzy title/message matching (EN + FR) as a fallback.
  int _stageFromNotification(Map<String, dynamic> notification) {
    final type = (notification['type'] ?? '').toString().toLowerCase();
    final eventType =
        (notification['eventType'] ?? '').toString().toLowerCase();
    final title = (notification['title'] ?? '').toString().toLowerCase();
    final message = (notification['message'] ?? '').toString().toLowerCase();

    final metadata = notification['metadata'];
    final metaEvent =
        (metadata is Map ? (metadata['event'] ?? '') : '')
            .toString()
            .toLowerCase();
    final templateName =
        (notification['templateName'] ??
                (metadata is Map ? metadata['templateName'] : '') ??
                '')
            .toString()
            .toLowerCase();

    // ── 1) Explicit stage hint from the driver app ──
    final stageRaw = metadata is Map ? metadata['stage'] : null;
    final hint =
        stageRaw is int ? stageRaw : int.tryParse(stageRaw?.toString() ?? '');
    if (hint != null && hint >= 0 && hint <= 4) return hint;

    // ── 2) Deterministic event / template tokens ──
    final tokens = '$type $eventType $metaEvent $templateName';
    if (tokens.contains('package_delivered') ||
        tokens.contains('order_delivered') ||
        tokens.contains('delivery_completed')) {
      return 4;
    }
    if (tokens.contains('driver_arrived_at_dropoff') ||
        tokens.contains('order_dropoff') ||
        tokens.contains('arrived_destination') ||
        tokens.contains('order_in_transit')) {
      return 3;
    }
    if (tokens.contains('package_picked_up') ||
        tokens.contains('order_pickup') ||
        tokens.contains('picked_up')) {
      // Pickup CONFIRMED ⇒ cargo onboard ⇒ heading to drop-off.
      return 3;
    }
    if (tokens.contains('order_accepted') ||
        tokens.contains('driver_assigned')) {
      return 0;
    }
    if (tokens.contains('order_cancelled') ||
        tokens.contains('cancelled_by_driver')) {
      return -1; // cancellation is handled by the order poll (flow reset)
    }

    // ── 3) Legacy fuzzy text matching (EN + FR) ──
    final allText = '$type $eventType $title $message';

    if (allText.contains('delivered') ||
        allText.contains('has been delivered') ||
        allText.contains('order delivered') ||
        allText.contains('livré') ||
        allText.contains('livre') ||
        allText.contains('commande livrée')) {
      return 4;
    }
    if (allText.contains('heading to drop') ||
        allText.contains('on the way to delivery') ||
        allText.contains('on the way to drop') ||
        allText.contains('en route to drop') ||
        allText.contains('is on the way') ||
        allText.contains('vers livraison') ||
        allText.contains('en chemin') ||
        allText.contains('en route pour la livraison')) {
      return 3;
    }
    if (allText.contains('picked up') ||
        allText.contains('has been picked') ||
        allText.contains('package has been picked') ||
        allText.contains('cargo loaded') ||
        allText.contains('collected your package') ||
        allText.contains('récupéré') ||
        allText.contains('recupere') ||
        allText.contains('colis récupéré') ||
        allText.contains('a récupéré')) {
      return 3; // pickup confirmed → to drop-off (matches layer 2)
    }
    if (allText.contains('heading to pickup') ||
        allText.contains('on the way to pickup') ||
        allText.contains('en route to pickup') ||
        allText.contains('vers enlèvement') ||
        allText.contains('vers enlevement') ||
        allText.contains("en route pour l")) {
      return 1;
    }
    if (allText.contains('driver has accepted') ||
        allText.contains('chauffeur affecté') ||
        allText.contains('chauffeur a accepté')) {
      return 0;
    }
    return -1;
  }

  // ═══════════════════════════════════════════════════════════
  // DRIVER PROGRESS INDICATOR WIDGET
  // ─────────────────────────────────────────────────────────
  // Renders the 5-step horizontal tracker shown at the top of the
  // driver detail step. Layout matches the screenshot you shared:
  //
  //   ●─────●─────●─────◉─────○
  //   Done  Done  Done  Now   Pending
  //
  // Visual states per circle:
  //   • COMPLETED  → solid fleetGreen circle + white check icon
  //   • CURRENT    → solid deepNavy circle + white stage icon
  //                  (with a soft pulsing halo for emphasis)
  //   • PENDING    → light surface circle + dimmed stage icon
  //
  // Connector lines between circles:
  //   • Between completed steps → fleetGreen (the journey is done)
  //   • Before the current step → fleetGreen (previous step done)
  //   • After the current step  → outlineVariant (pending)
  //
  // ⚠️  LOCALIZATION: uses these translation keys — add them to
  //     lib/core/localization/translations.dart (both `_en` and
  //     `_fr`) inside the `'booking'` map:
  //
  //         'stageAccepted':  'Accepted',
  //         'stageToPickup':  'To Pickup',
  //         'stagePickedUp':  'Picked Up',
  //         'stageToDropoff': 'To Drop-off',
  //         'stageDelivered': 'Delivered',
  //         'tripProgress':   'Trip Progress',
  //
  //         'stageAccepted':  'Accepté',
  //         'stageToPickup':  'Vers enlèvement',
  //         'stagePickedUp':  'Récupéré',
  //         'stageToDropoff': 'Vers livraison',
  //         'stageDelivered': 'Livré',
  //         'tripProgress':   'Progression du trajet',
  //
  //     If a key is missing, AppLocalizations.t() returns the key
  //     itself — a visible cue to add the missing translation.
  // ═══════════════════════════════════════════════════════════
  Widget _buildDriverProgressIndicator() {
    final l = AppLocalizations.of(context);
    final currentStage = _getCurrentDriverStage();

    // Stages definition: icon (pending state), label, accent color.
    // The COMPLETED state always shows a checkmark regardless of icon,
    // so the per-stage icon is only used for CURRENT and PENDING.
    final stages = <Map<String, dynamic>>[
      {'icon': LucideIcons.user_check, 'label': l.t('booking.stageAccepted')},
      {'icon': LucideIcons.map_pin, 'label': l.t('booking.stageToPickup')},
      {'icon': LucideIcons.package, 'label': l.t('booking.stagePickedUp')},
      {'icon': LucideIcons.truck, 'label': l.t('booking.stageToDropoff')},
      {'icon': LucideIcons.flag, 'label': l.t('booking.stageDelivered')},
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.outlineVariant.withOpacity(0.3),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withOpacity(0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Section title — small, subtle, lets the client know
          // this row represents the live trip progress.
          Text(
            l.t('booking.tripProgress'),
            style: AppTypography.labelMd.copyWith(
              color: AppColors.onSurfaceVariant,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 14),

          // Row of 5 circles + 4 connector lines.
          // Layout uses List.generate so we interleave connectors
          // between circles (same pattern as _buildStepIndicator).
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: List.generate(stages.length * 2 - 1, (index) {
              // Connector lines sit on odd indices.
              if (index.isOdd) {
                final lineIndex = index ~/ 2;
                // Line is "filled" (green) only when the step
                // BEFORE it is completed (i.e. lineIndex+1 <=
                // currentStage). Otherwise it's a dim track.
                final isFilled = (lineIndex + 1) <= currentStage;
                return Expanded(
                  child: Container(
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    // Align with circle centers (30px tall, center at 15px).
                    transform: Matrix4.translationValues(0, 15, 0),
                    decoration: BoxDecoration(
                      color:
                          isFilled
                              ? AppColors.fleetGreen
                              : AppColors.outlineVariant.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                );
              }

              // Circles sit on even indices.
              final stepIndex = index ~/ 2;
              final stage = stages[stepIndex];
              final isCompleted = stepIndex < currentStage;
              final isCurrent = stepIndex == currentStage;
              final isPending = !isCompleted && !isCurrent;

              final IconData stageIcon = stage['icon'] as IconData;
              final String stageLabel = stage['label'] as String;

              // Pick the right color & icon for the circle state.
              final Color circleColor =
                  isCompleted
                      ? AppColors.fleetGreen
                      : isCurrent
                      ? AppColors.deepNavy
                      : AppColors.surfaceContainer;
              final Color iconColor =
                  (isCompleted || isCurrent) ? Colors.white : AppColors.outline;
              final Color borderColor =
                  isCompleted
                      ? AppColors.fleetGreen
                      : isCurrent
                      ? AppColors.deepNavy
                      : AppColors.outlineVariant.withOpacity(0.5);
              final Color labelColor =
                  isCurrent
                      ? AppColors.onSurface
                      : isCompleted
                      ? AppColors.onSurface
                      : AppColors.outline;
              final FontWeight labelWeight =
                  isCurrent ? FontWeight.w700 : FontWeight.w500;

              // The icon shown inside the circle:
              //  - completed → checkmark (always)
              //  - current   → the stage's icon (truck, flag, …)
              //  - pending   → the stage's icon, dimmed
              final IconData insideIcon =
                  isCompleted ? LucideIcons.check : stageIcon;

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ── FIXED: all circles use the SAME 30×30 Stack
                  // so they are perfectly vertically aligned. The
                  // halo for the CURRENT step is INSIDE the Stack
                  // (behind the circle), NOT above it in the Column.
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      // Fixed-size box so all circles occupy the
                      // same vertical space (30×30).
                      const SizedBox(width: 30, height: 30),

                      // Halo — only for the CURRENT step. Rendered
                      // BEHIND the circle (first child = bottom layer).
                      if (isCurrent)
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: AppColors.deepNavy.withOpacity(0.12),
                            shape: BoxShape.circle,
                          ),
                        ),

                      // The colored circle itself (26×26, centered
                      // inside the 30×30 Stack).
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: circleColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: borderColor,
                            width: isPending ? 1.5 : 0,
                          ),
                          boxShadow:
                              (isCompleted || isCurrent)
                                  ? [
                                    BoxShadow(
                                      color: (isCompleted
                                              ? AppColors.fleetGreen
                                              : AppColors.deepNavy)
                                          .withOpacity(0.25),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                  : null,
                        ),
                        child: Icon(
                          insideIcon,
                          size: isCompleted ? 14 : 13,
                          color: iconColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Label under the circle — wraps on 2 lines max
                  // for narrow screens. Centered to keep alignment
                  // with the circle above.
                  SizedBox(
                    width: 52,
                    child: Text(
                      stageLabel,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelMd.copyWith(
                        color: labelColor,
                        fontSize: 9,
                        fontWeight: labelWeight,
                        height: 1.2,
                      ),
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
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

        // ═══════════════════════════════════════════════════════════
        // DRIVER PROGRESS INDICATOR — 5-step horizontal tracker
        // showing at which stage the driver currently is:
        //   1. Accepted → 2. To Pickup → 3. Picked Up
        //   → 4. To Drop-off → 5. Delivered
        // Stage is derived from the order `status` field
        // (see _getCurrentDriverStage). The current stage is
        // highlighted with a navy circle + white icon; completed
        // stages are green with a checkmark; pending stages are
        // light gray with a dimmed icon.
        // ═══════════════════════════════════════════════════════════
        _buildDriverProgressIndicator(),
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

        // ── BUG FIX: Cancel Order button removed from the driver
        // detail step. The client should NOT be able to cancel the
        // order once a driver has been assigned and is actively
        // tracking. Only the "Complete Order" button (green) is
        // shown — and only AFTER the order is delivered.
        if (_orderDelivered) _buildCompleteOrderButton(),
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
        message: submitted == true ? l.t('booking.ratingSubmitted') : null,
      );
    });
  }

  void _handleOrderCompleted({String? message}) {
    if (isBuildPhase) {
      frameSafe(() => _handleOrderCompleted(message: message));
      return;
    }
    if (!mounted) return;

    final l = AppLocalizations.of(context);
    _stopAllTimers();
    _driverAssigned = false;
    _driverProfile = null;
    _driverLocation = null;
    _orderDelivered = false;
    _completingOrder = false;
    _lastVerifiedOrderId = null;
    _missingRecoveryScheduled = false;

    widget.onReset();
    _goToStep(BookingStep.welcome);

    safeSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.circle_check, color: Colors.white, size: 18),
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
    frameSafe(() {
      if (!mounted) return;
      print('[BookingSheet] Order cancelled — resetting booking flow');
      widget.onReset();
      safeSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(LucideIcons.check, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppLocalizations.of(
                    context,
                  ).t('booking.orderCancelledSuccess'),
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.fleetGreen,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.all(16),
          duration: const Duration(seconds: 3),
        ),
      );
    });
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

  // ═════════════════════════════════════════════════════════════════
  // RESEND SECTION — small wrapper that picks the right widget
  // depending on whether the wait has elapsed or not:
  //   • Before the wait elapses → subtle countdown hint
  //                              ("Resend option in 04:59")
  //   • After the wait elapses  → PROMINENT CENTERED CARD with:
  //                                 - alert icon
  //                                 - explanatory title
  //                                 - explanatory subtitle
  //                                 - tappable "Resend Request" button
  //   • While resending         → same card, button shows a spinner
  // Returns an empty SizedBox while neither is active (e.g. right at
  // the start before the countdown has initialized).
  // ═════════════════════════════════════════════════════════════════
  Widget _buildResendSection() {
    // Button already revealed (or currently resending) → show the
    // prominent centered card.
    if (_showResendButton || _isResendingOrder) {
      return _buildResendCard();
    }

    // Still inside the wait window → show the mm:ss countdown.
    if (_resendCountdownSeconds > 0) {
      return _buildResendCountdownText();
    }

    // Countdown hasn't been armed yet (e.g. polling just started
    // a few ms ago). Render nothing so we don't flash empty space.
    return const SizedBox.shrink();
  }

  // ── COUNTDOWN TEXT (subtle hint while the wait is still active) ──
  // Format: "Resend option in 04:59" (mm:ss).
  //
  // ⚠️  LOCALIZATION: this uses the translation key
  //     `booking.resendIn` with a {time} placeholder. Add the key to
  //     lib/core/localization/translations.dart (both `_en` and `_fr`)
  //     like this:
  //         'resendIn': 'Resend option in {time}',
  //         'resendIn': 'Renvoi dans {time}',
  //     If the key is missing, AppLocalizations.t() returns the key
  //     itself as a fallback (so you'll see "booking.resendIn" in the
  //     UI — a clear visual cue to add the translation).
  Widget _buildResendCountdownText() {
    final l = AppLocalizations.of(context);
    final mm = (_resendCountdownSeconds ~/ 60).toString().padLeft(2, '0');
    final ss = (_resendCountdownSeconds % 60).toString().padLeft(2, '0');
    return Center(
      child: Text(
        l.t('booking.resendIn', {'time': '$mm:$ss'}),
        style: AppTypography.bodySm.copyWith(
          color: AppColors.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════
  // RESEND CARD — the prominent, centered call-to-action shown once
  // the wait has elapsed and no driver has accepted the order yet.
  //
  // Layout (all centered horizontally):
  //   ┌─────────────────────────────────────────────┐
  //   │              ┌──────────┐                   │
  //   │              │  ⚠ icon  │   ← amber badge   │
  //   │              └──────────┘                   │
  //   │                                              │
  //   │    No driver has accepted your order yet     │  ← title (bold)
  //   │                                              │
  //   │   You can resend the request to broadcast     │  ← subtitle
  //   │   it again to nearby drivers.                 │
  //   │                                              │
  //   │   ┌──────────────────────────────────────┐   │
  //   │   │  ↻  Resend Request                    │   │  ← button
  //   │   └──────────────────────────────────────┘   │
  //   └─────────────────────────────────────────────┘
  //
  // ⚠️  LOCALIZATION: uses THREE translation keys — add them to
  //     lib/core/localization/translations.dart (both `_en` + `_fr`):
  //
  //     'noDriverAcceptedTitle':
  //         'No driver has accepted your order yet',
  //     'noDriverAcceptedSubtitle':
  //         'You can resend the request to broadcast it again to nearby drivers.',
  //     'resendRequest':
  //         'Resend Request',
  //
  //     'noDriverAcceptedTitle':
  //         'Aucun chauffeur n\'a accepté votre commande',
  //     'noDriverAcceptedSubtitle':
  //         'Vous pouvez renvoyer la demande pour la diffuser à nouveau aux chauffeurs à proximité.',
  //     'resendRequest':
  //         'Renvoyer la demande',
  //
  //     If a key is missing, AppLocalizations.t() returns the key
  //     itself as a fallback (you'll see "booking.noDriverAcceptedTitle"
  //     in the UI — a clear visual cue to add the translation).
  // ═════════════════════════════════════════════════════════════════
  Widget _buildResendCard() {
    final l = AppLocalizations.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        // Soft amber tint so the card stands out from the white
        // surface below, but doesn't shout over the green "searching"
        // badge at the top of the step.
        color: AppColors.navOrange.withOpacity(0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.navOrange.withOpacity(0.3),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.navOrange.withOpacity(0.14),
              shape: BoxShape.circle,
              // Subtle ring around the badge for visual weight.
              border: Border.all(
                color: AppColors.navOrange.withOpacity(0.35),
                width: 1.5,
              ),
            ),
            child: const Icon(
              LucideIcons.user_x,
              size: 26,
              color: AppColors.navOrange,
            ),
          ),
          const SizedBox(height: 14),

          // ── EXPLANATORY TITLE (the "situation" line) ──
          // This is the line that tells the client exactly what
          // happened: "No driver has accepted your order yet".
          Text(
            l.t('booking.noDriverAcceptedTitle'),
            style: AppTypography.headlineMd.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1.4,
              color: AppColors.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),

          // ── EXPLANATORY SUBTITLE (what tapping the button does) ──
          // Tells the user the consequence of tapping: their SAME
          // order will be re-broadcast to nearby drivers.
          Text(
            l.t('booking.noDriverAcceptedSubtitle'),
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
              fontSize: 13,
              height: 1.5,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),

          // ── RESEND BUTTON (or spinner while resending) ──
          // Now a SOLID orange button (the primary call-to-action in
          // this state) — distinct from the red Cancel button below.
          _buildResendActionButton(),
        ],
      ),
    );
  }

  // The actual tappable button inside the resend card. Extracted so
  // the card layout above stays readable.
  Widget _buildResendActionButton() {
    final l = AppLocalizations.of(context);
    return GestureDetector(
      onTap: _isResendingOrder ? null : _resendOrderRequest,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        width: double.infinity,
        height: 52,
        decoration: BoxDecoration(
          // Solid orange while idle → dimmed while resending (the
          // spinner takes over as the visual focus).
          color:
              _isResendingOrder
                  ? AppColors.navOrange.withOpacity(0.5)
                  : AppColors.navOrange,
          borderRadius: BorderRadius.circular(14),
          boxShadow:
              _isResendingOrder
                  ? null
                  : [
                    BoxShadow(
                      color: AppColors.navOrange.withOpacity(0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
        ),
        child: Center(
          child:
              _isResendingOrder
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
                        LucideIcons.refresh_cw,
                        color: Colors.white,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        l.t('booking.resendRequest'),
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
                        l.t('booking.rateDriverSubtitle', {
                          'name': displayName,
                        }),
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
                _rating == 0
                    ? l.t('booking.ratingSelectFirst')
                    : '$_rating / 5',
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
