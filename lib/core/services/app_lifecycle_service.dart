// lib/core/services/app_lifecycle_service.dart
// Central app lifecycle tracker — used by both sockets to pause/resume connections

import 'dart:async';
import 'package:flutter/material.dart';

class AppLifecycleService extends WidgetsBindingObserver {
  AppLifecycleService._();
  static final AppLifecycleService _instance = AppLifecycleService._();
  static AppLifecycleService get instance => _instance;

  AppLifecycleState _currentState = AppLifecycleState.resumed;
  final _stateController = StreamController<AppLifecycleState>.broadcast();

  Stream<AppLifecycleState> get stateStream => _stateController.stream;
  AppLifecycleState get currentState => _currentState;
  bool get isInForeground => _currentState == AppLifecycleState.resumed;
  bool get isInBackground => 
      _currentState == AppLifecycleState.paused || 
      _currentState == AppLifecycleState.hidden;

  void startListening() {
    WidgetsBinding.instance.addObserver(this);
  }

  void stopListening() {
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    print('[AppLifecycle] State changed: $_currentState → $state');
    _currentState = state;
    _stateController.add(state);
  }

  void dispose() {
    stopListening();
    _stateController.close();
  }
}