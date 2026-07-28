// lib/core/services/connectivity_service.dart
// Monitors network state and notifies when connection is restored

import 'dart:async';
import 'dart:io';

class ConnectivityService {
  ConnectivityService._();
  static final ConnectivityService _instance = ConnectivityService._();
  static ConnectivityService get instance => _instance;

  final _connectivityController = StreamController<bool>.broadcast();
  Stream<bool> get connectivityStream => _connectivityController.stream;

  Timer? _checkTimer;
  bool _lastState = true;

  /// Synchronous check — used before attempting reconnect
  bool get isAvailable => _lastState;

  void startMonitoring() {
    _checkTimer?.cancel();
    _checkTimer = Timer.periodic(const Duration(seconds: 5), (_) => _check());
    _check();
  }

  void stopMonitoring() {
    _checkTimer?.cancel();
    _checkTimer = null;
  }

  Future<void> _check() async {
    try {
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 3));
      final hasConnection =
          result.isNotEmpty && result[0].rawAddress.isNotEmpty;

      if (hasConnection != _lastState) {
        print('[Connectivity] Network state: $_lastState → $hasConnection');
        _lastState = hasConnection;
        _connectivityController.add(hasConnection);
      }
    } catch (e) {
      if (_lastState != false) {
        print('[Connectivity] Network unreachable');
        _lastState = false;
        _connectivityController.add(false);
      }
    }
  }

  void dispose() {
    stopMonitoring();
    _connectivityController.close();
  }
}