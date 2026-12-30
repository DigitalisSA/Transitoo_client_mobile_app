// lib/core/services/sms_otp_service.dart
// Dart bridge to the native SMS receiver (SmsCodePlugin.kt).
//  - Requests RECEIVE_SMS contextually (Permission.sms → RECEIVE_SMS).
//  - Streams validated 6-digit codes from "Transitoo …" messages.
//  - Auto-stops after 5 minutes (privacy + battery) — mirrors the SMS
//    Retriever API's own timeout contract.
//  - iOS: no-op here; the keyboard's native one-time-code AutoFill handles it.
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum SmsAutoReadState {
  idle,
  listening,
  denied,
  permanentlyDenied,
  unsupported,
}

class SmsOtpService extends ChangeNotifier {
  SmsOtpService._();
  static final SmsOtpService instance = SmsOtpService._();

  static const MethodChannel _method = MethodChannel('com.transitoo/sms_code');
  static const EventChannel _events =
      EventChannel('com.transitoo/sms_code/events');
  static const Duration _window = Duration(minutes: 5);

  final StreamController<String> _codes = StreamController<String>.broadcast();
  Stream<String> get codeStream => _codes.stream;

  StreamSubscription<dynamic>? _nativeSub;
  Timer? _timeout;

  SmsAutoReadState state = SmsAutoReadState.idle;
  bool get isListening => state == SmsAutoReadState.listening;

  /// Requests permission (once, contextually) and starts the native receiver.
  Future<SmsAutoReadState> start() async {
    if (!Platform.isAndroid) {
      _set(SmsAutoReadState.unsupported);
      return state;
    }
    if (isListening) {
      _armTimeout(); // re-arm the 5-min window (e.g. after resend)
      return state;
    }

    var status = await Permission.sms.status;
    if (status.isDenied) status = await Permission.sms.request();

    if (status.isPermanentlyDenied || status.isRestricted) {
      _set(SmsAutoReadState.permanentlyDenied);
      return state;
    }
    if (!status.isGranted) {
      _set(SmsAutoReadState.denied);
      return state;
    }

    try {
      _nativeSub ??= _events.receiveBroadcastStream().listen(
        (dynamic code) {
          final c = code?.toString() ?? '';
          if (RegExp(r'^\d{6}$').hasMatch(c)) {
            debugPrint('[SmsOtp] Code detected via SMS');
            _codes.add(c);
          }
        },
        onError: (Object e) => debugPrint('[SmsOtp] event error: $e'),
      );
      await _method.invokeMethod('start');
      _set(SmsAutoReadState.listening);
      _armTimeout();
    } catch (e) {
      debugPrint('[SmsOtp] start failed: $e');
      _set(SmsAutoReadState.denied);
    }
    return state;
  }

  /// Silent restart used on app-resume: only if the user granted the
  /// permission in Settings meanwhile. NEVER pops the permission dialog.
  Future<void> resumeIfGranted() async {
    if (!Platform.isAndroid || isListening) return;
    if (await Permission.sms.isGranted) await start();
  }

  Future<void> stop() async {
    _timeout?.cancel();
    _timeout = null;
    await _nativeSub?.cancel();
    _nativeSub = null;
    try {
      await _method.invokeMethod('stop');
    } catch (_) {}
    _set(SmsAutoReadState.idle);
  }

  Future<void> openSettings() => openAppSettings();

  void _armTimeout() {
    _timeout?.cancel();
    _timeout = Timer(_window, stop);
  }

  void _set(SmsAutoReadState s) {
    if (state == s) return;
    state = s;
    notifyListeners();
  }
}