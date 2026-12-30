// lib/core/services/notification_socket_service.dart
//
// Socket.IO connection to the Notification Service (tnot.digitalissa.com)
// Handles: order:accepted, notification:new, etc.
//
// FIXES APPLIED:
// 1. Socket auth token is kept fresh via a periodic timer that reads
//    the latest token from SecureStorage (kept fresh by AuthService's
//    proactive refresh). This ensures auto-reconnects and manual
//    reconnects always use a valid token.
// 2. Token refresh cycle starts on connect() and stops on dispose().
// 3. Proper cleanup of all timers and subscriptions.

import 'dart:async';
import 'dart:ui';
import 'package:client_app/core/services/notification_service.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../constants/api_constants.dart';
import 'app_lifecycle_service.dart';
import 'auth_service.dart';
import 'connectivity_service.dart';
import 'device_service.dart';
import 'secure_storage_service.dart';
import 'user_service.dart';
import 'access_control_service.dart';

class NotificationSocketService {
  NotificationSocketService._();
  static final NotificationSocketService _instance =
      NotificationSocketService._();
  static NotificationSocketService get instance => _instance;

  io.Socket? _socket;
  bool _isConnected = false;
  bool _isDisposed = false;
  String? _currentClientId;

  // Reconnection state
  bool _shouldReconnect = true;
  int _reconnectAttempts = 0;
  Timer? _reconnectTimer;
  bool _isReconnecting = false; // Guard: prevent concurrent reconnects

  StreamSubscription? _lifecycleSub;
  StreamSubscription? _connectivitySub;

  // Token refresh
  Timer? _tokenRefreshTimer;
  static const _tokenRefreshInterval = Duration(minutes: 12);

  final StreamController<Map<String, dynamic>> _notificationController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get notificationStream =>
      _notificationController.stream;
  bool get isConnected => _isConnected;

  final StreamController<Map<String, dynamic>> _orderAcceptedController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get orderAcceptedStream =>
      _orderAcceptedController.stream;

  // ═══════════════════════════════════════════════════════════════
  //  CONNECT
  // ═══════════════════════════════════════════════════════════════

  Future<void> connect() async {
    if (_isConnected && _socket != null) {
      print('[NotiSocket] Already connected');
      return;
    }
    if (_isDisposed) {
      _isDisposed = false;
    }

    final token = await SecureStorageService.getAccessToken();
    final user = await UserService.getUser();
    final clientId = user?['id']?.toString();

    if (token == null || clientId == null) {
      print('[NotiSocket] Missing credentials');
      return;
    }

    _currentClientId = clientId;
    _shouldReconnect = true;

    _startLifecycleMonitoring();
    _startConnectivityMonitoring();
    _startTokenRefreshCycle();
    _createSocket(token);
  }

  // ═══════════════════════════════════════════════════════════════
  //  TOKEN REFRESH CYCLE
  // ═══════════════════════════════════════════════════════════════

  void _startTokenRefreshCycle() {
    _tokenRefreshTimer?.cancel();
    _tokenRefreshTimer = Timer.periodic(_tokenRefreshInterval, (_) async {
      if (!ConnectivityService.instance.isAvailable) return;
      final newToken = await SecureStorageService.getAccessToken();
      if (newToken != null && _socket != null) {
        _socket!.io.options?['auth'] = {'token': newToken};
        print('[NotiSocket] Token refreshed in socket options');
      }
    });
  }

  void _stopTokenRefreshCycle() {
    _tokenRefreshTimer?.cancel();
    _tokenRefreshTimer = null;
  }

  // ═══════════════════════════════════════════════════════════════
  //  SOCKET CREATION
  // ═══════════════════════════════════════════════════════════════

  void _createSocket(String token) {
    if (_socket != null) {
      _socket!.dispose();
      _socket = null;
    }

    print('[NotiSocket] Creating socket to ${ApiConstants.notiWsUrl}');

    _socket = io.io(
      ApiConstants.notiWsUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(3000)
          .setReconnectionDelayMax(15000)
          .setRandomizationFactor(0.5)
          .build(),
    );

    _setupEventHandlers();
    _socket!.connect();
  }

  // ═══════════════════════════════════════════════════════════════
  //  EVENT HANDLERS
  // ═══════════════════════════════════════════════════════════════

  void _setupEventHandlers() {
    _socket!
      ..onConnect((_) async {
        _isConnected = true;
        _reconnectAttempts = 0;
        _isReconnecting = false;
        print('[NotiSocket] ✅ Connected, socketId: ${_socket!.id}');

        final deviceId = await DeviceService.getDeviceId();
        final deviceName = await DeviceService.getDeviceName();
        final deviceType = await DeviceService.getDeviceType();

        _socket!.emit('client:connect', {
          'client_id': _currentClientId,
          'fcm_token': NotificationService.instance.fcmToken,
          'device_id': deviceId,
          'device_name': deviceName,
          'device_type': deviceType,
        });
      })
      ..on('client:connected', (data) {
        print('[NotiSocket] client:connected: $data');
      })
      ..on('client:connect:error', (data) {
        print('[NotiSocket] client:connect:error: $data');
      })
      ..on('order:accepted', (data) {
        print('[NotiSocket] 📩 order:accepted');
        _handleOrderAccepted(data);
      })
      // ★ FIX (D3): forward ALL order-lifecycle notifications, not just
      // 'order_accepted'. The driver sends order_pickup / order_dropoff /
      // order_delivered via TNOT — they were silently DROPPED here, which
      // starved BookingSheet's stage listener AND the notification history.
      ..on('notification:new', (data) {
        print('[NotiSocket] 📩 notification:new');
        _handleGenericNotification(data);
      })
      // ★ Defensive: TNOT may also emit dedicated lifecycle events.
      // Listening to extra names is harmless if the server never emits them.
      ..on('order:picked_up', (d) => _handleLifecycleEvent(d, 'order_pickup'))
      ..on(
        'order:in_transit',
        (d) => _handleLifecycleEvent(d, 'order_in_transit'),
      )
      ..on(
        'order:arrived_dropoff',
        (d) => _handleLifecycleEvent(d, 'order_dropoff'),
      )
      ..on(
        'order:delivered',
        (d) => _handleLifecycleEvent(d, 'order_delivered'),
      )
      ..on(
        'order:cancelled',
        (d) => _handleLifecycleEvent(d, 'order_cancelled'),
      )
      ..on('order:status', (d) => _handleLifecycleEvent(d, 'order_status'))
      ..on('account:blocked', (data) {
        print('[NotiSocket] ⛔ account:blocked received');
        final reason = data is Map ? data['reason']?.toString() : null;
        AccessControlService.instance.handleServerBlock(reason);
      })
      ..onDisconnect((_) {
        _isConnected = false;
        print('[NotiSocket] ⚠ Disconnected');
        if (ConnectivityService.instance.isAvailable) {
          _scheduleReconnect();
        }
      })
      ..onError((err) {
        print('[NotiSocket] Error: $err');
        _isConnected = false;
      })
      ..onConnectError((err) {
        print('[NotiSocket] Connect error: $err');
        _isConnected = false;
        _isReconnecting = false;
      })
      ..onReconnect((attempt) {
        print('[NotiSocket] Auto-reconnect: $attempt');
        _reconnectAttempts = 0;
      })
      ..onReconnectError((err) {
        print('[NotiSocket] Auto-reconnect error: $err');
        _isConnected = false;
      });
  }

  // ═══════════════════════════════════════════════════════════════
  //  ORDER ACCEPTED
  // ═══════════════════════════════════════════════════════════════

  void _handleOrderAccepted(dynamic data) {
    if (data == null) return;
    final Map<String, dynamic> notification =
        data is Map<String, dynamic> ? data : {'raw': data};

    final metadata =
        notification['metadata'] is Map<String, dynamic>
            ? notification['metadata'] as Map<String, dynamic>
            : <String, dynamic>{};

    final templateVars =
        metadata['templateVariables'] is Map<String, dynamic>
            ? metadata['templateVariables'] as Map<String, dynamic>
            : <String, dynamic>{};

    final enriched = {
      ...notification,
      'orderId': metadata['orderId'],
      'driverId': metadata['driverId'],
      'driverName': metadata['driverName'] ?? templateVars['driver_name'],
      'driverPhone': metadata['driverPhone'] ?? templateVars['driver_phone'],
      'vehicleType': metadata['vehicleType'] ?? templateVars['vehicle_type'],
      'pickupAddress':
          metadata['pickupAddress'] ?? templateVars['pickup_address'],
      'dropoffAddress':
          metadata['dropoffAddress'] ?? templateVars['dropoff_address'],
      'estimatedArrival':
          metadata['estimatedArrival'] ?? templateVars['estimated_arrival'],
      'eventType': 'order_accepted',
      'receivedAt': DateTime.now().toIso8601String(),
    };

    _notificationController.add(enriched);
    _orderAcceptedController.add(enriched);
  }

  // ═══════════════════════════════════════════════════════════════
  //  ORDER LIFECYCLE NOTIFICATIONS (pickup / dropoff / delivered / …)
  // ═══════════════════════════════════════════════════════════════

  /// Notification types that represent order progress. Anything carrying
  /// an orderId is also forwarded (future-proof for new TNOT templates).
  static const Set<String> _lifecycleTypes = {
    'order_pickup',
    'order_picked_up',
    'package_picked_up',
    'order_dropoff',
    'order_arrived',
    'driver_arrived_at_dropoff',
    'order_in_transit',
    'order_delivered',
    'package_delivered',
    'delivery_completed',
    'order_cancelled',
    'order_status',
  };

  void _handleGenericNotification(dynamic data) {
    if (data is! Map<String, dynamic>) return;
    final type = (data['type'] ?? '').toString().toLowerCase();

    // Acceptance keeps its dedicated path (HomeScreen listens to
    // orderAcceptedStream to switch the sheet to "driver assigned").
    if (type == 'order_accepted') {
      _handleOrderAccepted(data);
      return;
    }

    final metadata = data['metadata'];
    final hasOrderId =
        data['orderId'] != null ||
        (metadata is Map &&
            (metadata['orderId'] != null || metadata['order_id'] != null));
    final event = (metadata is Map ? (metadata['event'] ?? '') : '').toString();

    if (_lifecycleTypes.contains(type) ||
        type.startsWith('order') ||
        (hasOrderId && (event.isNotEmpty || data['templateName'] != null))) {
      _handleOrderLifecycleNotification(data, type);
    } else {
      print(
        '[NotiSocket] notification:new type="$type" — not order-related, ignored',
      );
    }
  }

  void _handleLifecycleEvent(dynamic data, String fallbackType) {
    print('[NotiSocket] 📩 lifecycle event: $fallbackType');
    if (data is! Map<String, dynamic>) return;
    _handleOrderLifecycleNotification(data, fallbackType);
  }

  /// Enriches a lifecycle notification exactly like _handleOrderAccepted,
  /// but PRESERVES the real type/event (pickup ≠ accepted!) and publishes
  /// ONLY to notificationStream:
  ///   → NotificationService history (Messages screen + FCM parity)
  ///   → BookingSheet._notifStageSub (progress indicator acceleration)
  /// It must NEVER touch _orderAcceptedController — HomeScreen would
  /// misinterpret a pickup/delivered event as a new driver assignment.
  void _handleOrderLifecycleNotification(
    Map<String, dynamic> notification,
    String fallbackType,
  ) {
    final metadata =
        notification['metadata'] is Map<String, dynamic>
            ? notification['metadata'] as Map<String, dynamic>
            : <String, dynamic>{};
    final templateVars =
        metadata['templateVariables'] is Map<String, dynamic>
            ? metadata['templateVariables'] as Map<String, dynamic>
            : <String, dynamic>{};

    final type = (notification['type'] ?? fallbackType).toString();

    final enriched = {
      ...notification,
      'type': type,
      'orderId':
          notification['orderId'] ??
          metadata['orderId'] ??
          metadata['order_id'],
      'driverId': notification['driverId'] ?? metadata['driverId'],
      'driverName': metadata['driverName'] ?? templateVars['driver_name'],
      'pickupAddress':
          metadata['pickupAddress'] ?? templateVars['pickup_address'],
      'dropoffAddress':
          metadata['dropoffAddress'] ?? templateVars['dropoff_address'],
      'eventType': type.toLowerCase(),
      'receivedAt': DateTime.now().toIso8601String(),
    };

    print(
      '[NotiSocket] ➡ lifecycle forwarded: type=$type '
      'orderId=${enriched['orderId']}',
    );
    _notificationController.add(enriched);
  }

  // ═══════════════════════════════════════════════════════════════
  //  LIFECYCLE MONITORING
  // ═══════════════════════════════════════════════════════════════

  void _startLifecycleMonitoring() {
    _lifecycleSub?.cancel();
    AppLifecycleService.instance.startListening();

    _lifecycleSub = AppLifecycleService.instance.stateStream.listen((state) {
      if (state == AppLifecycleState.resumed) {
        print('[NotiSocket] App resumed');
        // Only reconnect if: not connected, network available, not already trying
        if (!_isConnected && _shouldReconnect && !_isReconnecting) {
          if (ConnectivityService.instance.isAvailable) {
            _cancelReconnectTimer();
            _reconnectNow();
          }
          // If network is not available, the connectivity callback will handle it
        }
      }
    });
  }

  // ═══════════════════════════════════════════════════════════════
  //  CONNECTIVITY MONITORING
  // ═══════════════════════════════════════════════════════════════

  void _startConnectivityMonitoring() {
    _connectivitySub?.cancel();
    ConnectivityService.instance.startMonitoring();

    _connectivitySub = ConnectivityService.instance.connectivityStream.listen((
      hasConnection,
    ) {
      if (hasConnection) {
        // ── Network RESTORED ──
        // Cancel any pending timer, reset attempts, do ONE fresh reconnect
        print('[NotiSocket] Network restored');
        _cancelReconnectTimer();
        _reconnectAttempts = 0;

        if (!_isConnected && _shouldReconnect && !_isReconnecting) {
          _reconnectNow();
        }
      } else {
        // ── Network LOST ──
        // Cancel all pending reconnect attempts — no point trying
        print('[NotiSocket] Network lost — pausing reconnect attempts');
        _cancelReconnectTimer();
      }
    });
  }

  // ═══════════════════════════════════════════════════════════════
  //  RECONNECTION LOGIC
  // ═══════════════════════════════════════════════════════════════

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  void _scheduleReconnect() {
    if (!_shouldReconnect || _isDisposed || _isReconnecting) return;
    if (_reconnectTimer != null) return;
    // Don't schedule if network is down — connectivity callback will handle it
    if (!ConnectivityService.instance.isAvailable) return;

    _reconnectAttempts++;
    final delay = _calculateBackoffDelay();

    print(
      '[NotiSocket] Scheduling reconnect in ${delay}ms (attempt $_reconnectAttempts)',
    );

    _reconnectTimer = Timer(Duration(milliseconds: delay), () {
      _reconnectTimer = null;
      if (_shouldReconnect &&
          !_isConnected &&
          !_isDisposed &&
          !_isReconnecting) {
        if (ConnectivityService.instance.isAvailable) {
          _reconnectNow();
        }
      }
    });
  }

  int _calculateBackoffDelay() {
    final baseDelay = 3000 * (1 << (_reconnectAttempts - 1).clamp(0, 4));
    return baseDelay.clamp(3000, 30000);
  }

  Future<void> _reconnectNow() async {
    if (_isConnected || _isDisposed || _isReconnecting) return;

    // ── CRITICAL: Check network BEFORE attempting ──
    if (!ConnectivityService.instance.isAvailable) {
      print('[NotiSocket] Network unavailable — skipping reconnect');
      return;
    }

    _isReconnecting = true;
    print('[NotiSocket] Reconnecting...');

    try {
      // Refresh token (network is available at this point)
      final refreshed = await AuthService.refreshTokenSilently();
      if (!refreshed) {
        print('[NotiSocket] Token refresh failed — using stored token');
      }

      final token = await SecureStorageService.getAccessToken();
      if (token == null) {
        print('[NotiSocket] No token available');
        return;
      }

      // Re-check network after token refresh (took time)
      if (!ConnectivityService.instance.isAvailable) {
        print('[NotiSocket] Network lost during refresh — aborting');
        return;
      }

      // Dispose old socket
      try {
        _socket?.dispose();
      } catch (_) {}
      _socket = null;
      _isConnected = false;

      _createSocket(token);
    } catch (e) {
      print('[NotiSocket] Reconnect error: $e');
      _isReconnecting = false;
      _scheduleReconnect();
    }
  }

  Future<void> reconnectIfNeeded() async {
    if (!_isConnected && _shouldReconnect && !_isReconnecting) {
      if (ConnectivityService.instance.isAvailable) {
        _cancelReconnectTimer();
        _reconnectAttempts = 0;
        await _reconnectNow();
      }
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  DISCONNECT / DISPOSE
  // ═══════════════════════════════════════════════════════════════

  void disconnect() {
    _shouldReconnect = false;
    _cancelReconnectTimer();
    _stopTokenRefreshCycle();

    try {
      _socket?.disconnect();
      _socket?.dispose();
    } catch (_) {}

    _socket = null;
    _isConnected = false;
    _isReconnecting = false;
  }

  void dispose() {
    _isDisposed = true;
    _shouldReconnect = false;

    _lifecycleSub?.cancel();
    _connectivitySub?.cancel();
    _cancelReconnectTimer();
    _stopTokenRefreshCycle();

    disconnect();
    _notificationController.close();
  }
}
