// lib/core/services/websocket_service.dart
// Socket.IO connection to the Client Service (tcs.digitalissa.com)
// Handles: ride requests, driver tracking, location updates, etc.

import 'dart:async';
import 'dart:ui';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../constants/api_constants.dart';
import 'app_lifecycle_service.dart';
import 'auth_service.dart';
import 'connectivity_service.dart';
import 'secure_storage_service.dart';
import 'user_service.dart';

class WebSocketService {
  static io.Socket? _socket;
  static bool _isConnected = false;
  static bool _isDisposed = false;
  static String? _currentClientId;

  static bool _shouldReconnect = true;
  static int _reconnectAttempts = 0;
  static Timer? _reconnectTimer;
  static bool _isReconnecting = false;

  static StreamSubscription? _lifecycleSub;
  static StreamSubscription? _connectivitySub;

  static final StreamController<Map<String, dynamic>> _rideController =
      StreamController<Map<String, dynamic>>.broadcast();

  static Stream<Map<String, dynamic>> get rideStream => _rideController.stream;
  static bool get isConnected => _isConnected;

  static Future<void> connect() async {
    if (_isConnected && _socket != null) return;
    if (_isDisposed) _isDisposed = false;

    final token = await SecureStorageService.getAccessToken();
    final user = await UserService.getUser();
    final clientId = user?['id']?.toString();

    if (token == null || clientId == null) {
      print('[ClientSocket] Missing credentials');
      return;
    }

    _currentClientId = clientId;
    _shouldReconnect = true;

    _startLifecycleMonitoring();
    _startConnectivityMonitoring();
    _createSocket(token);
  }

  static void _createSocket(String token) {
    if (_socket != null) {
      _socket!.dispose();
      _socket = null;
    }

    print('[ClientSocket] Creating socket to ${ApiConstants.wsUrl}');

    _socket = io.io(
      ApiConstants.wsUrl,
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

  static void _setupEventHandlers() {
    _socket!
      ..onConnect((_) {
        _isConnected = true;
        _reconnectAttempts = 0;
        _isReconnecting = false;
        print('[ClientSocket] ✅ Connected, socketId: ${_socket!.id}');
      })
      ..on('ride_request', (data) {
        _rideController.add({
          'event': 'ride_request',
          'data': data,
          'receivedAt': DateTime.now().toIso8601String(),
        });
      })
      ..on('driver_location', (data) {
        _rideController.add({
          'event': 'driver_location',
          'data': data,
          'receivedAt': DateTime.now().toIso8601String(),
        });
      })
      ..on('ride_status', (data) {
        _rideController.add({
          'event': 'ride_status',
          'data': data,
          'receivedAt': DateTime.now().toIso8601String(),
        });
      })
      ..onDisconnect((_) {
        _isConnected = false;
        print('[ClientSocket] ⚠ Disconnected');
        if (ConnectivityService.instance.isAvailable) {
          _scheduleReconnect();
        }
      })
      ..onError((err) {
        print('[ClientSocket] Error: $err');
        _isConnected = false;
      })
      ..onConnectError((err) {
        print('[ClientSocket] Connect error: $err');
        _isConnected = false;
        _isReconnecting = false;
      })
      ..onReconnect((attempt) {
        print('[ClientSocket] Auto-reconnect: $attempt');
        _reconnectAttempts = 0;
      })
      ..onReconnectError((err) {
        print('[ClientSocket] Auto-reconnect error: $err');
        _isConnected = false;
      });
  }

  // ── LIFECYCLE ──

  static void _startLifecycleMonitoring() {
    _lifecycleSub?.cancel();
    AppLifecycleService.instance.startListening();

    _lifecycleSub = AppLifecycleService.instance.stateStream.listen((state) {
      if (state == AppLifecycleState.resumed) {
        print('[ClientSocket] App resumed');
        if (!_isConnected && _shouldReconnect && !_isReconnecting) {
          if (ConnectivityService.instance.isAvailable) {
            _cancelReconnectTimer();
            _reconnectNow();
          }
        }
      }
    });
  }

  // ── CONNECTIVITY ──

  static void _startConnectivityMonitoring() {
    _connectivitySub?.cancel();
    ConnectivityService.instance.startMonitoring();

    _connectivitySub =
        ConnectivityService.instance.connectivityStream.listen((hasConnection) {
      if (hasConnection) {
        print('[ClientSocket] Network restored');
        _cancelReconnectTimer();
        _reconnectAttempts = 0;
        if (!_isConnected && _shouldReconnect && !_isReconnecting) {
          _reconnectNow();
        }
      } else {
        print('[ClientSocket] Network lost — pausing reconnect');
        _cancelReconnectTimer();
      }
    });
  }

  // ── RECONNECTION ──

  static void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  static void _scheduleReconnect() {
    if (!_shouldReconnect || _isDisposed || _isReconnecting) return;
    if (_reconnectTimer != null) return;
    if (!ConnectivityService.instance.isAvailable) return;

    _reconnectAttempts++;
    final delay = _calculateBackoffDelay();

    print('[ClientSocket] Scheduling reconnect in ${delay}ms (attempt $_reconnectAttempts)');

    _reconnectTimer = Timer(Duration(milliseconds: delay), () {
      _reconnectTimer = null;
      if (_shouldReconnect && !_isConnected && !_isDisposed && !_isReconnecting) {
        if (ConnectivityService.instance.isAvailable) {
          _reconnectNow();
        }
      }
    });
  }

  static int _calculateBackoffDelay() {
    final baseDelay = 3000 * (1 << (_reconnectAttempts - 1).clamp(0, 4));
    return baseDelay.clamp(3000, 30000);
  }

  static Future<void> _reconnectNow() async {
    if (_isConnected || _isDisposed || _isReconnecting) return;
    if (!ConnectivityService.instance.isAvailable) {
      print('[ClientSocket] Network unavailable — skipping');
      return;
    }

    _isReconnecting = true;
    print('[ClientSocket] Reconnecting...');

    try {
      final refreshed = await AuthService.refreshTokenSilently();
      if (!refreshed) {
        print('[ClientSocket] Token refresh failed — using stored token');
      }

      final token = await SecureStorageService.getAccessToken();
      if (token == null) {
        print('[ClientSocket] No token available');
        return;
      }

      if (!ConnectivityService.instance.isAvailable) {
        print('[ClientSocket] Network lost during refresh — aborting');
        return;
      }

      try {
        _socket?.dispose();
      } catch (_) {}
      _socket = null;
      _isConnected = false;

      _createSocket(token);
    } catch (e) {
      print('[ClientSocket] Reconnect error: $e');
      _isReconnecting = false;
      _scheduleReconnect();
    }
  }

  static Future<void> reconnectIfNeeded() async {
    if (!_isConnected && _shouldReconnect && !_isReconnecting) {
      if (ConnectivityService.instance.isAvailable) {
        _cancelReconnectTimer();
        _reconnectAttempts = 0;
        await _reconnectNow();
      }
    }
  }

  static void on(String event, Function(dynamic) handler) {
    _socket?.on(event, handler);
  }

  static void emit(String event, dynamic data) {
    _socket?.emit(event, data);
  }

  static void disconnect() {
    _shouldReconnect = false;
    _cancelReconnectTimer();

    try {
      _socket?.disconnect();
      _socket?.dispose();
    } catch (_) {}

    _socket = null;
    _isConnected = false;
    _isReconnecting = false;
  }

  static void dispose() {
    _isDisposed = true;
    _shouldReconnect = false;

    _lifecycleSub?.cancel();
    _connectivitySub?.cancel();
    _cancelReconnectTimer();

    disconnect();
    _rideController.close();
  }
}