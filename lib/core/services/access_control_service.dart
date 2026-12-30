// lib/core/services/access_control_service.dart
// Account + device kill switch.
//   • Registers every device the client uses (linked to their account).
//   • Checks the block list on launch, login, resume and via socket push.
//   • A blocked state is PERSISTED so airplane mode cannot bypass it.
//   • Blocking is account-level → survives switching to a new phone.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/api_constants.dart';
import '../navigation/app_navigator.dart';
import '../../screens/account_blocked_screen.dart';
import 'api_client.dart';
import 'auth_service.dart';
import 'device_service.dart';
import 'notification_service.dart';
import 'user_service.dart';

enum AccessVerdict { allowed, blocked, unreachable }

class AccessControlService extends ChangeNotifier {
  AccessControlService._();
  static final AccessControlService instance = AccessControlService._();

  static const String _prefsKey = 'access_block_state';

  bool _blocked = false;
  String? _reason;
  bool _screenShown = false;
  DateTime? _lastCheck;

  bool get isBlocked => _blocked;
  String? get blockReason => _reason;

  /// Restore persisted block (call from splash before anything else).
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        _blocked = true;
        _reason = j is Map ? j['reason']?.toString() : null;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// App launch: persisted block wins; otherwise register + evaluate.
  Future<bool> onAppStart() async {
    await restore();
    if (_blocked) { _showBlockedScreen(); return true; }
    if (!await AuthService.isLoggedIn()) return false;
    return _registerAndEvaluate();
  }

  /// Right after OTP login succeeds.
  Future<bool> onLogin() => _registerAndEvaluate();

  Future<bool> _registerAndEvaluate() async {
    try {
      final profile = await DeviceService.getDeviceProfile();
      final user = await UserService.getUser();
      final pkg = await PackageInfo.fromPlatform();
      final body = <String, dynamic>{
        ...profile,
        'app_version': pkg.version,
        'app_version_code': int.tryParse(pkg.buildNumber) ?? 0,
        'fcm_token': NotificationService.instance.fcmToken,
        'client_phone': user?['phone']?.toString(),
        'client_email': user?['email']?.toString(),
        'client_name': [
          user?['first_name'] ?? '',
          user?['last_name'] ?? '',
        ].join(' ').trim(),
      };
      final res = await ApiClient.post(ApiConstants.deviceRegisterEndpoint, body: body);
      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (res.statusCode == 200 && data is Map && data['allowed'] == false) {
        await _engage(data['reason']?.toString());
        return true;
      }
      await _clear();
      return false;
    } catch (e) {
      print('[AccessControl] Register/check failed (offline?): $e');
      return _blocked; // keep persisted block; fail-open only when never blocked
    }
  }

  /// Throttled resume check (60 s).
  Future<void> checkNow({bool force = false}) async {
    if (_blocked) return;
    if (!await AuthService.isLoggedIn()) return;
    if (!force &&
        _lastCheck != null &&
        DateTime.now().difference(_lastCheck!) < const Duration(seconds: 60)) {
      return;
    }
    _lastCheck = DateTime.now();
    try {
      final deviceId = await DeviceService.getDeviceId();
      final androidId = await DeviceService.getAndroidId();
      final uri = Uri.parse(ApiConstants.accessCheckEndpoint).replace(
        queryParameters: {
          'device_id': deviceId,
          if (androidId != null) 'android_id': androidId,
        },
      );
      final res = await ApiClient.get(uri.toString());
      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (res.statusCode == 200 && data is Map) {
        if (data['allowed'] == false) {
          await _engage(data['reason']?.toString());
        } else {
          await _clear();
        }
      }
    } catch (e) {
      print('[AccessControl] Check failed: $e');
    }
  }

  /// Forced live verify — used by the blocked screen's "Check again".
  Future<AccessVerdict> verifyNow() async {
    if (!await AuthService.isLoggedIn()) return AccessVerdict.unreachable;
    try {
      final deviceId = await DeviceService.getDeviceId();
      final androidId = await DeviceService.getAndroidId();
      final uri = Uri.parse(ApiConstants.accessCheckEndpoint).replace(
        queryParameters: {
          'device_id': deviceId,
          if (androidId != null) 'android_id': androidId,
        },
      );
      final res = await ApiClient.get(uri.toString());
      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (res.statusCode == 200 && data is Map) {
        if (data['allowed'] == false) {
          _reason = data['reason']?.toString() ?? _reason;
          notifyListeners();
          return AccessVerdict.blocked;
        }
        await _clear();
        return AccessVerdict.allowed;
      }
      return AccessVerdict.unreachable;
    } catch (_) {
      return AccessVerdict.unreachable;
    }
  }

  /// Called by the socket when the admin blocks this account live.
  Future<void> handleServerBlock(String? reason) async {
    await _engage(reason);
  }

  Future<void> _engage(String? reason) async {
    _blocked = true;
    _reason = reason ?? _reason;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey,
          jsonEncode({'reason': _reason, 'at': DateTime.now().toIso8601String()}));
    } catch (_) {}
    notifyListeners();
    _showBlockedScreen();
  }

  Future<void> _clear() async {
    if (!_blocked) return;
    _blocked = false;
    _reason = null;
    _screenShown = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
    notifyListeners();
  }

  /// Sign-out path from the blocked screen.
  Future<void> clearLocal() async {
    _screenShown = false;
    await _clear();
  }

  void _showBlockedScreen() {
    if (_screenShown) return;
    final nav = AppNavigator.navigator;
    if (nav == null) return;
    _screenShown = true;
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AccountBlockedScreen()),
      (route) => false,
    );
  }

  /// Called when leaving the blocked screen (restored / signed out).
  void screenClosed() => _screenShown = false;
}