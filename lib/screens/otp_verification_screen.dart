// lib/screens/otp_verification_screen.dart
// WhatsApp-style 6-digit OTP. Auto-advance, shake on error, countdown timer.
// Handles both Email and Phone verification flows seamlessly.
//
// UX FIXES:
//  - SMS auto-read is SILENT: no "Listening…" badge, no status chip.
//    When a "Transitoo …" SMS arrives the boxes simply fill and verify.
//    Permission denied → manual entry (the subtitle already explains it).
//  - PROCESS-DEATH RESUME: number + countdown + typed digits are persisted
//    (OtpSessionStorage). If Android kills the app while the user copies
//    the code from the Messages app, the next launch lands DIRECTLY back
//    on this screen with the same state — no visible restart.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/access_control_service.dart';
import '../core/services/auth_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/otp_session_storage.dart';
import '../core/services/sms_otp_service.dart';
import '../core/services/websocket_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/custom_button.dart';
import 'account_blocked_screen.dart';
import 'home_screen.dart';
import 'phone_number_screen.dart';
import 'profile_setup_screen.dart';

class OtpVerificationScreen extends StatefulWidget {
  final String? phone;
  final String? email;
  final String countryCode;
  final String rawIdentifier; // raw phone number or email

  /// Non-null when resuming after the process was killed in background.
  final OtpSession? resumeSession;

  const OtpVerificationScreen({
    super.key,
    this.phone,
    this.email,
    this.countryCode = '',
    required this.rawIdentifier,
    this.resumeSession,
  });

  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;

  int _secondsRemaining = 60;
  Timer? _timer;
  bool _canResend = false;
  bool _isLoading = false;

  late final AnimationController _shakeController;
  late final Animation<double> _shakeAnimation;

  // ── Silent SMS auto-read ──
  StreamSubscription<String>? _smsSub;
  final Set<String> _rejectedCodes = {};

  bool get _isEmail => widget.email != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _controllers = List.generate(6, (_) => TextEditingController());

    // Professional backspace handling for empty fields.
    _focusNodes = List.generate(
      6,
      (index) => FocusNode(onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.backspace) {
          if (_controllers[index].text.isEmpty) {
            if (index > 0) {
              _controllers[index - 1].clear();
              _focusNodes[index - 1].requestFocus();
              _persistDigits();
              return KeyEventResult.handled;
            }
          } else {
            _controllers[index].clear();
            if (index > 0) {
              _focusNodes[index - 1].requestFocus();
            }
            _persistDigits();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      }),
    );

    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _shakeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.easeInOut),
    );

    // ── Fresh start vs. resume-after-process-death ──
    final resume = widget.resumeSession;
    var firstFocus = 0;
    if (resume != null) {
      final d = resume.digits.replaceAll(RegExp(r'\D'), '');
      for (var i = 0; i < 6; i++) {
        _controllers[i].text = i < d.length ? d[i] : '';
      }
      firstFocus = d.length.clamp(0, 5);
      final elapsed = DateTime.now().difference(resume.startedAt).inSeconds;
      _startTimer(seconds: 60 - elapsed);
    } else {
      OtpSessionStorage.start(
        phone: widget.phone,
        email: widget.email,
        countryCode: widget.countryCode,
        rawIdentifier: widget.rawIdentifier,
      );
      _startTimer();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNodes[firstFocus].requestFocus();
      // Resumed with a complete code that never got verified → finish it.
      if (resume != null && _otp.length == 6) _handleVerify();
      // Let the screen settle before the contextual permission dialog.
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted) _startSmsAutoRead();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _smsSub?.cancel();
    SmsOtpService.instance.stop(); // receiver dies with this screen
    // Route removed (back / success) → the pending session is over.
    // NOTE: process death does NOT run dispose — that is exactly why the
    // persisted session survives and the next launch can resume here.
    OtpSessionStorage.clear();
    _timer?.cancel();
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    _shakeController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from Settings after granting SMS permission → resume
    // silently (never re-pops the permission dialog).
    if (state == AppLifecycleState.resumed && !_isEmail) {
      SmsOtpService.instance.resumeIfGranted();
    }
  }

  void _persistDigits() => OtpSessionStorage.saveDigits(_otp);

  // ═══════════════════════════════════════════════════════════
  // SILENT SMS AUTO-READ (no UI status — boxes just fill)
  // ═══════════════════════════════════════════════════════════
  Future<void> _startSmsAutoRead() async {
    if (_isEmail) return;
    _smsSub ??= SmsOtpService.instance.codeStream.listen(_onSmsCode);
    await SmsOtpService.instance.start();
  }

  /// A "Transitoo …" SMS arrived with a valid 6-digit code.
  /// Fill the boxes with a stagger (Apple AutoFill feel) → auto-verify.
  Future<void> _onSmsCode(String code) async {
    if (!mounted || _isLoading) return;
    if (_rejectedCodes.contains(code)) return; // already failed once
    if (_otp == code) return; // already entered

    HapticFeedback.mediumImpact();
    for (var i = 0; i < 6; i++) {
      await Future.delayed(const Duration(milliseconds: 55));
      if (!mounted || _isLoading) return;
      setState(() => _controllers[i].text = code[i]);
      HapticFeedback.selectionClick();
    }
    if (!mounted) return;
    _persistDigits();
    _focusNodes[5].unfocus();
    await Future.delayed(const Duration(milliseconds: 280));
    if (!mounted) return;
    _handleVerify();
  }

  // ═══════════════════════════════════════════════════════════
  // TIMER / RESEND
  // ═══════════════════════════════════════════════════════════
  void _startTimer({int seconds = 60}) {
    _timer?.cancel();
    _secondsRemaining = seconds.clamp(0, 60);
    _canResend = _secondsRemaining <= 0;
    if (_canResend) return;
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

  String get _otp => _controllers.map((c) => c.text).join();

  void _onDigitChanged(int index, String value) {
    // Paste / fast-typing: distribute digits across the boxes.
    if (value.length > 1) {
      final digits = value.replaceAll(RegExp(r'[^0-9]'), '').split('');
      for (int i = 0; i < 6; i++) {
        if (i < digits.length) {
          _controllers[i].text = digits[i];
        } else {
          _controllers[i].clear();
        }
      }
      _persistDigits();
      if (digits.length >= 6) {
        _focusNodes[5].unfocus();
        _handleVerify();
      } else {
        _focusNodes[digits.length].requestFocus();
      }
      return;
    }
    // Single digit entry.
    if (value.length == 1) {
      HapticFeedback.lightImpact();
      _persistDigits();
      if (index < 5) {
        _focusNodes[index + 1].requestFocus();
      } else {
        _focusNodes[index].unfocus();
        _handleVerify();
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // VERIFY
  // ═══════════════════════════════════════════════════════════
  Future<void> _handleVerify() async {
    if (_isLoading) return;
    final l = AppLocalizations.of(context);
    final otp = _otp;
    if (otp.length != 6) {
      _triggerShake();
      _showSnackBar(l.t('auth.otpHint'), isError: true);
      return;
    }

    setState(() => _isLoading = true);
    final result = await AuthService.verifyOtp(
      phone: widget.phone,
      email: widget.email,
      otp: otp,
    );
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result['success'] == true) {
      await OtpSessionStorage.clear(); // verification finished
      final isNewUser = result['isNewUser'] == true;
      try {
        await WebSocketService.connect();
        print('[OTP] ✅ Client socket (TCS) connected');
        await NotificationService.instance.initialize();
        print('[OTP] ✅ Notification service (TNOT) connected');
      } catch (e) {
        print('[OTP] Socket init failed (non-critical): $e');
      }

      // Access gate: a banned phone number is blocked even on a new phone.
      final blocked = await AccessControlService.instance.onLogin();
      if (!mounted) return;
      if (blocked) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AccountBlockedScreen()),
          (route) => false,
        );
        return;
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
      // Remember the failed code — an SMS redelivery must never loop it.
      _rejectedCodes.add(otp);
      _triggerShake();
      _showSnackBar(result['message'] ?? l.t('auth.invalidOtp'), isError: true);
      for (final c in _controllers) {
        c.clear();
      }
      _persistDigits();
      _focusNodes[0].requestFocus();
    }
  }

  void _triggerShake() {
    _shakeController.forward(from: 0);
  }

  Future<void> _handleResend() async {
    final l = AppLocalizations.of(context);
    if (!_canResend || _isLoading) return;
    setState(() => _isLoading = true);
    final result = await AuthService.resendOtp(
      phone: widget.phone,
      email: widget.email,
    );
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (result['success'] == true) {
      _startTimer();
      OtpSessionStorage.restartTimer(); // fresh 60 s window persisted too
      _startSmsAutoRead(); // re-arm the 5-min listening window
      setState(() {});
    } else {
      _showSnackBar(result['message'] ?? l.t('auth.failedResend'),
          isError: true);
    }
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: isError ? AppColors.error : AppColors.fleetGreen,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ));
  }

  void _handleBack() {
    OtpSessionStorage.clear();
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      // Restored session → OTP is the root route. Go back to phone entry.
      nav.pushReplacement(
        MaterialPageRoute(builder: (_) => const PhoneNumberScreen()),
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrow_left, color: AppColors.onSurface),
          onPressed: _handleBack,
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
                      _isEmail
                          ? 'Enter the 6-digit code sent to\n${widget.rawIdentifier}'
                          : l.t('auth.otpTitle', {
                              'countryCode': widget.countryCode,
                              'number': widget.rawIdentifier,
                            }),
                      textAlign: TextAlign.center,
                      style: AppTypography.headlineLgMobile.copyWith(
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _isEmail
                          ? 'We\'ll verify your email address to get you started.'
                          : l.t('auth.otpSubtitle'),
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
                        final dx = 12 *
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
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: AspectRatio(
                                aspectRatio: 0.78,
                                child: TextField(
                                  controller: _controllers[index],
                                  focusNode: _focusNodes[index],
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  textAlignVertical: TextAlignVertical.center,
                                  // iOS: native keyboard one-time-code AutoFill.
                                  autofillHints: index == 0
                                      ? const [AutofillHints.oneTimeCode]
                                      : null,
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
                                    fillColor:
                                        AppColors.surfaceContainerLowest,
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
                                  onChanged: (value) =>
                                      _onDigitChanged(index, value),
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
                                  'seconds': _secondsRemaining
                                      .toString()
                                      .padLeft(2, '0'),
                                }),
                          style: AppTypography.bodySm.copyWith(
                            color: _canResend
                                ? AppColors.fleetGreen
                                : AppColors.outline,
                            fontWeight: _canResend
                                ? FontWeight.w700
                                : FontWeight.w400,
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