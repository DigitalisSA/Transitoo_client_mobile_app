// lib/screens/splash_screen.dart
import 'package:client_app/core/services/websocket_service.dart';
import 'package:flutter/material.dart';
import '../core/services/access_control_service.dart';
import '../core/services/app_update_service.dart';
import '../core/services/auth_service.dart';
import '../core/services/otp_session_storage.dart';
import '../core/theme/app_colors.dart';
import 'dart:async';
import '../core/navigation/app_navigator.dart';
import '../core/services/active_order_storage.dart';
import '../core/services/booking_draft_storage.dart';
import '../core/services/user_service.dart';
import 'account_blocked_screen.dart';
import 'app_update_screen.dart';
import 'home_screen.dart';
import 'otp_verification_screen.dart';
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
      vsync: this, duration: const Duration(milliseconds: 1800),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller, curve: const Interval(0.0, 0.6, curve: Curves.easeOut),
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
    // ── FAST RESUME ─────────────────────────────────────────────
    // A recent OTP verification is pending → the process was killed
    // while the user was in the Messages app. Resume instantly:
    // no 2 s splash delay, no update/network wait on this path.
    final pending = await OtpSessionStorage.load();
    if (pending != null) {
      // Persisted device/account block still wins (local, instant).
      await AccessControlService.instance.restore();
      if (!mounted) return;
      if (AccessControlService.instance.isBlocked) {
        _goTo(const AccountBlockedScreen());
        return;
      }
      if (!await AuthService.isLoggedIn()) {
        if (!mounted) return;
        _goTo(OtpVerificationScreen(
          phone: pending.phone,
          email: pending.email,
          countryCode: pending.countryCode,
          rawIdentifier: pending.rawIdentifier,
          resumeSession: pending,
        ));
        // Non-blocking: the update wall / sheet is still enforced
        // (maybePrompt pushes ForceUpdateScreen when mandatory).
        AppUpdateService.instance.init().then((_) async {
          final info = await AppUpdateService.instance.checkNow();
          if (info != null) AppUpdateService.instance.maybePrompt();
        });
        return;
      }
      // Logged in meanwhile → the pending session is stale.
      await OtpSessionStorage.clear();
    }

    // ── BOOKING FAST RESUME ─────────────────────────────────────
    // MIUI killed the process mid-booking. A draft or active order
    // exists → land straight back on Home (HomeScreen restores the
    // exact step) with NO 2 s splash delay and NO blocking network.
    // Update wall / access / session validation run in BACKGROUND.
    await AccessControlService.instance.restore();
    if (!mounted) return;
    if (AccessControlService.instance.isBlocked) {
      _goTo(const AccountBlockedScreen());
      return;
    }
    if (await AuthService.isLoggedIn()) {
      final draft = await BookingDraftStorage.load();
      final active = await ActiveOrderStorage.load();
      if (draft != null || active != null) {
        final cached = await UserService.getUser();
        final nameOk =
            (cached?['first_name'] ?? '').toString().trim().isNotEmpty;
        if (nameOk) {
          if (!mounted) return;
          WebSocketService.connect();
          _goTo(const HomeScreen());
          unawaited(_backgroundRefresh());
          return;
        }
      }
    }

    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;

    // 1) UPDATE WALL — applies even before login (public endpoint).
    await AppUpdateService.instance.init();
    final update = await AppUpdateService.instance.checkNow(force: true);
    if (!mounted) return;
    if (update != null && AppUpdateService.instance.isMandatory) {
      _goTo(const ForceUpdateScreen());
      return;
    }

    // 2) ACCESS GATE — persisted block first, then live register + check.
    final blocked = await AccessControlService.instance.onAppStart();
    if (!mounted) return;
    if (blocked) {
      _goTo(const AccountBlockedScreen());
      return;
    }

    // 3) AUTH ROUTING (unchanged behaviour).
    try {
      final isLoggedIn = await AuthService.isLoggedIn();
      if (!isLoggedIn) {
        _goTo(const PhoneNumberScreen());
        return;
      }
      final result = await AuthService.getCurrentUser();
      if (!mounted) return;
      if (result['success'] != true) {
        await AuthService.logout();
        _goTo(const PhoneNumberScreen());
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
      // 4) Optional update sheet after landing.
      AppUpdateService.instance.maybePrompt();
    } catch (e) {
      print('[Splash] Session validation failed: $e');
      await AuthService.logout();
      _goTo(const PhoneNumberScreen());
    }
  }

  /// Non-blocking checks after a booking fast-resume. The mandatory
  /// update wall still enforces itself (maybePrompt pushes it via
  /// AppNavigator); a truly dead session routes back to login.
  Future<void> _backgroundRefresh() async {
    try {
      await AppUpdateService.instance.init();
      final info = await AppUpdateService.instance.checkNow(); // throttled
      if (info != null) await AppUpdateService.instance.maybePrompt();
      await AccessControlService.instance.checkNow();
      final res = await AuthService.getCurrentUser();
      if (res['success'] != true) {
        await AuthService.logout();
        AppNavigator.navigator?.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const PhoneNumberScreen()),
          (route) => false,
        );
      }
    } catch (e) {
      print('[Splash] Background refresh skipped: $e');
    }
  }

  void _goTo(Widget screen) {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, animation, __) => screen,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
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
                      width: 140, height: 70, fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 24),
                    const SizedBox(
                      width: 32, height: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 3, color: AppColors.fleetGreen,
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