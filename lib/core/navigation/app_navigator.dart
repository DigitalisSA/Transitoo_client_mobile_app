// lib/core/navigation/app_navigator.dart
// Global navigator key so services can show the update / blocked screens
// from anywhere (socket events, background checks) without a BuildContext.
import 'package:flutter/material.dart';

class AppNavigator {
  AppNavigator._();
  static final GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();
  static NavigatorState? get navigator => key.currentState;
  static BuildContext? get context => key.currentContext;
}