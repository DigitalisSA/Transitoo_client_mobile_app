// lib/screens/splash_screen.dart
// Animated splash with auth state routing.

import 'package:client_app/core/services/websocket_service.dart';
import 'package:client_app/screens/email_screen.dart';
import 'package:flutter/material.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
import '../core/theme/app_colors.dart';
import 'home_screen.dart';
import 'phone_number_screen.dart';
import 'profile_setup_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.6, curve: Curves.easeOut),
    );

    _scaleAnimation = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.7, curve: Curves.easeOutBack),
      ),
    );

    _controller.forward();
    _initialize();
  }

  Future<void> _initialize() async {
    await Future.delayed(const Duration(seconds: 2));

    try {
      final isLoggedIn = await AuthService.isLoggedIn();
      if (!isLoggedIn) {
        // _goTo(const PhoneNumberScreen());
        _goTo(const EmailScreen());
        return;
      }

      final result = await AuthService.getCurrentUser();
      if (!mounted) return;

      if (result['success'] != true) {
        await AuthService.logout();
        // _goTo(const PhoneNumberScreen());
        _goTo(const EmailScreen());
        return;
      }

      final user = result['data']['user'] as Map<String, dynamic>;
      final profileComplete = user['first_name'] != null &&
          user['first_name'].toString().trim().isNotEmpty;

      WebSocketService.connect();

      if (profileComplete) {
        _goTo(const HomeScreen());
      } else {
        _goTo(const ProfileSetupScreen());
      }
    } catch (e) {
      print('[Splash] Session validation failed: $e');
      await AuthService.logout();
      // _goTo(const PhoneNumberScreen());
       _goTo(const EmailScreen());
    }
  }

  void _goTo(Widget screen) {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, animation, __) => screen,
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 600),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.surfaceContainerLowest,
      body: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return FadeTransition(
              opacity: _fadeAnimation,
              child: ScaleTransition(
                scale: _scaleAnimation,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/images/transitoo_icon.png',
                      width: 140,
                      height: 70,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 24),
                    const SizedBox(
                      width: 32,
                      height: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: AppColors.fleetGreen,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}