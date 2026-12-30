// lib/core/services/app_lifecycle_service.dart
// Central app lifecycle tracker — used by both sockets to pause/resume connections.

import 'dart:async';
import 'package:flutter/material.dart';

class AppLifecycleService extends WidgetsBindingObserver {
  AppLifecycleService._();
  static final AppLifecycleService _instance = AppLifecycleService._();
  static AppLifecycleService get instance => _instance;

  AppLifecycleState _currentState = AppLifecycleState.resumed;
  bool _isListening = false;

  final _stateController = StreamController<AppLifecycleState>.broadcast();
  Stream<AppLifecycleState> get stateStream => _stateController.stream;
  AppLifecycleState get currentState => _currentState;
  bool get isInForeground => _currentState == AppLifecycleState.resumed;
  bool get isInBackground =>
      _currentState == AppLifecycleState.paused ||
      _currentState == AppLifecycleState.hidden;

  void startListening() {
    if (_isListening) return; // one observer, no matter how many callers
    _isListening = true;
    WidgetsBinding.instance.addObserver(this);
  }

  void stopListening() {
    if (!_isListening) return;
    _isListening = false;
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == _currentState) return; // dedupe identical transitions
    print('[AppLifecycle] State changed: $_currentState → $state');
    _currentState = state;
    _stateController.add(state);
  }

  void dispose() {
    stopListening();
    _stateController.close();
  }
}