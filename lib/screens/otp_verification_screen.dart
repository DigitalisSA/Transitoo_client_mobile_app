// lib/screens/otp_verification_screen.dart
// WhatsApp-style 6-digit OTP. Auto-advance, shake on error, countdown timer.
// FIXED: Responsive OTP boxes + scrollable layout to prevent overflow.

import 'dart:async';
import 'package:client_app/core/services/notification_service.dart';
import 'package:client_app/core/services/websocket_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/custom_button.dart';
import 'home_screen.dart';
import 'profile_setup_screen.dart';

class OtpVerificationScreen extends StatefulWidget {
  final String phone;
  final String countryCode;
  final String rawNumber;

  const OtpVerificationScreen({
    super.key,
    required this.phone,
    required this.countryCode,
    required this.rawNumber,
  });

  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen>
    with SingleTickerProviderStateMixin {
  final List<TextEditingController> _controllers = List.generate(
    6,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());

  int _secondsRemaining = 60;
  Timer? _timer;
  bool _canResend = false;
  bool _isLoading = false;

  late AnimationController _shakeController;
  late Animation<double> _shakeAnimation;

  @override
  void initState() {
    super.initState();
    _startTimer();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _shakeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.easeInOut),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNodes[0].requestFocus();
    });
  }

  void _startTimer() {
    _canResend = false;
    _secondsRemaining = 60;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_secondsRemaining > 0) {
          _secondsRemaining--;
        } else {
          _canResend = true;
          timer.cancel();
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (var c in _controllers) {
      c.dispose();
    }
    for (var f in _focusNodes) {
      f.dispose();
    }
    _shakeController.dispose();
    super.dispose();
  }

  String get _otp => _controllers.map((c) => c.text).join();

  void _onDigitChanged(int index, String value) {
    if (value.length == 1) {
      HapticFeedback.lightImpact();
      if (index < 5) {
        _focusNodes[index + 1].requestFocus();
      } else {
        _focusNodes[index].unfocus();
        _handleVerify();
      }
    } else if (value.isEmpty && index > 0) {
      _focusNodes[index - 1].requestFocus();
    }
  }

  Future<void> _handleVerify() async {
    final l = AppLocalizations.of(context);
    final otp = _otp;
    if (otp.length != 6) {
      _triggerShake();
      _showSnackBar(l.t('auth.otpHint'), isError: true);
      return;
    }

    setState(() => _isLoading = true);
    final result = await AuthService.verifyOtp(phone: widget.phone, otp: otp);
    setState(() => _isLoading = false);

    if (!mounted) return;

    if (result['success'] == true) {
      final isNewUser = result['isNewUser'] == true;
     
      // ── CONNECT BOTH SOCKETS ──
      try {
        // Client socket (TCS) — for ride tracking
        await WebSocketService.connect();
        print('[OTP] ✅ Client socket (TCS) connected');

        // Notification socket (TNOT) — for order acceptance alerts
        await NotificationService.instance.initialize();
        print('[OTP] ✅ Notification service (TNOT) connected');
      } catch (e) {
        print('[OTP] Socket init failed (non-critical): $e');
      }

      if (isNewUser) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const ProfileSetupScreen()),
          (route) => false,
        );
      } else {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()),
          (route) => false,
        );
      }
    } else {
      _triggerShake();
      _showSnackBar(result['message'] ?? l.t('auth.invalidOtp'), isError: true);
      for (var c in _controllers) {
        c.clear();
      }
      _focusNodes[0].requestFocus();
    }
  }

  void _triggerShake() {
    _shakeController.forward(from: 0);
  }

  Future<void> _handleResend() async {
    final l = AppLocalizations.of(context);
    if (!_canResend) return;
    setState(() => _isLoading = true);
    final result = await AuthService.resendOtp(phone: widget.phone);
    setState(() => _isLoading = false);

    if (!mounted) return;

    if (result['success'] == true) {
      _startTimer();
      _showSnackBar(l.t('auth.otpResent'), isError: false);
    } else {
      _showSnackBar(result['message'] ?? l.t('auth.failedResend'), isError: true);
    }
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: AppColors.onSurface),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: CustomScrollView(
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(height: 16),
                    Text(
                      l.t('auth.otpTitle', {
                        'countryCode': widget.countryCode,
                        'number': widget.rawNumber,
                      }),
                      textAlign: TextAlign.center,
                      style: AppTypography.headlineLgMobile.copyWith(
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l.t('auth.otpSubtitle'),
                      textAlign: TextAlign.center,
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 36),
                    AnimatedBuilder(
                      animation: _shakeAnimation,
                      builder: (context, child) {
                        final dx =
                            12 *
                            (0.5 - _shakeAnimation.value) *
                            (_shakeAnimation.status == AnimationStatus.forward
                                ? 1
                                : 0);

                        return Transform.translate(
                          offset: Offset(dx, 0),
                          child: child,
                        );
                      },
                      child: Row(
                        children: List.generate(6, (index) {
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: AspectRatio(
                                aspectRatio: 0.78,
                                child: TextField(
                                  controller: _controllers[index],
                                  focusNode: _focusNodes[index],
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  maxLength: 1,
                                  textAlignVertical: TextAlignVertical.center,
                                  style: AppTypography.headlineMd.copyWith(
                                    color: AppColors.onSurface,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 20,
                                  ),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  decoration: InputDecoration(
                                    counterText: '',
                                    contentPadding: EdgeInsets.zero,
                                    filled: true,
                                    fillColor: AppColors.surfaceContainerLowest,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: AppColors.outlineVariant,
                                        width: 1.5,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(
                                        color: AppColors.outlineVariant,
                                        width: 1.5,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                        color: AppColors.fleetGreen,
                                        width: 2.5,
                                      ),
                                    ),
                                  ),
                                  onChanged:
                                      (value) => _onDigitChanged(index, value),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                    const SizedBox(height: 28),
                    GestureDetector(
                      onTap: _canResend ? _handleResend : null,
                      child: AnimatedOpacity(
                        opacity: _canResend ? 1.0 : 0.6,
                        duration: const Duration(milliseconds: 300),
                        child: Text(
                          _canResend
                              ? l.t('auth.resendCode')
                              : l.t('auth.resendIn', {
                                  'seconds': _secondsRemaining.toString().padLeft(2, '0'),
                                }),
                          style: AppTypography.bodySm.copyWith(
                            color:
                                _canResend
                                    ? AppColors.fleetGreen
                                    : AppColors.outline,
                            fontWeight:
                                _canResend ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                    const Expanded(child: SizedBox()),
                    CustomButton(
                      text: l.t('auth.verify'),
                      onPressed: _handleVerify,
                      isLoading: _isLoading,
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}