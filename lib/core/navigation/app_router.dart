// lib/core/navigation/app_router.dart
// ─────────────────────────────────────────────────────────────
// SINGLE source of truth for tab navigation.
// To add a new tab: 1) add route+screen below, 2) add NavItem in
// app_navigation.dart, 3) add its translation key. That's all.
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../screens/home_screen.dart';
import '../../screens/messages_screen.dart';
import '../../screens/profile_screen.dart';
import '../../screens/rental/rental_catalogue_screen.dart';

/// Route names — referenced by NavItems, MainLayout and screens.
class AppRoutes {
  AppRoutes._();

  static const String home = '/home';
  static const String messages = '/messages';
  static const String rental = '/rental';
  static const String profile = '/profile';
}

class AppRouter {
  AppRouter._();

  /// Currently active tab. Updated on every [goToTab].
  static String _current = AppRoutes.home;
  static String get currentRoute => _current;

  /// route → screen registry. The ONLY place that knows which
  /// widget a tab route maps to.
  static final Map<String, WidgetBuilder> _routes = {
    AppRoutes.home: (_) => const HomeScreen(),
    AppRoutes.messages: (_) => const MessagesScreen(),
    AppRoutes.rental: (_) => const RentalCatalogueScreen(),
    AppRoutes.profile: (_) => const ProfileScreen(),
  };

  /// Switch top-level tab (replaces current screen, fade transition).
  /// No-ops if already on [routeName] or if the route is unknown.
  static void goToTab(BuildContext context, String routeName, {bool force = false}) {
    if (!force && routeName == _current) return;

    final builder = _routes[routeName];
    if (builder == null) {
      debugPrint('[AppRouter] Unknown route: $routeName');
      return;
    }

    _current = routeName;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, animation, __) => builder(context),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 200),
      ),
    );
  }

  /// Call after logout / fresh login so navigation restarts at Home.
  static void reset() => _current = AppRoutes.home;
}