// lib/core/services/otp_session_storage.dart
// Persists the pending OTP verification so a background process kill
// (user left to copy the code from the Messages app) is INVISIBLE:
// the next launch resumes the exact same OTP screen — same number,
// same countdown, same typed digits. Never throws.
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class OtpSession {
  final String? phone;
  final String? email;
  final String countryCode;
  final String rawIdentifier;
  final DateTime startedAt;
  final String digits;

  const OtpSession({
    this.phone,
    this.email,
    required this.countryCode,
    required this.rawIdentifier,
    required this.startedAt,
    required this.digits,
  });
}

class OtpSessionStorage {
  OtpSessionStorage._();

  static const String _key = 'pending_otp_session';
  static const int _version = 1;

  /// A verification older than this is dead (server OTP is long expired).
  static const Duration _validFor = Duration(minutes: 10);

  /// Called when the OTP screen opens for a FRESH code.
  static Future<void> start({
    String? phone,
    String? email,
    required String countryCode,
    required String rawIdentifier,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'v': _version,
          'phone': phone,
          'email': email,
          'countryCode': countryCode,
          'rawIdentifier': rawIdentifier,
          'startedAt': DateTime.now().millisecondsSinceEpoch,
          'digits': '',
        }),
      );
    } catch (_) {}
  }

  /// Persist typed digits on every change (max 6 tiny writes).
  static Future<void> saveDigits(String digits) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is! Map<String, dynamic>) return;
      m['digits'] = digits;
      await prefs.setString(_key, jsonEncode(m));
    } catch (_) {}
  }

  /// Resend succeeded → new 60 s window, empty digits.
  static Future<void> restartTimer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is! Map<String, dynamic>) return;
      m['startedAt'] = DateTime.now().millisecondsSinceEpoch;
      m['digits'] = '';
      await prefs.setString(_key, jsonEncode(m));
    } catch (_) {}
  }

  /// Splash fast-path: a recent, valid pending verification (or null).
  static Future<OtpSession?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw);
      if (m is! Map<String, dynamic> || m['v'] != _version) {
        await clear();
        return null;
      }
      final startedAt = DateTime.fromMillisecondsSinceEpoch(
        (m['startedAt'] as num?)?.toInt() ?? 0,
      );
      if (DateTime.now().difference(startedAt) > _validFor) {
        await clear();
        return null;
      }
      final phone = m['phone']?.toString();
      final email = m['email']?.toString();
      final hasPhone = phone != null && phone.isNotEmpty;
      final hasEmail = email != null && email.isNotEmpty;
      if (!hasPhone && !hasEmail) {
        await clear();
        return null;
      }
      return OtpSession(
        phone: hasPhone ? phone : null,
        email: hasEmail ? email : null,
        countryCode: m['countryCode']?.toString() ?? '',
        rawIdentifier: m['rawIdentifier']?.toString() ?? '',
        startedAt: startedAt,
        digits: m['digits']?.toString() ?? '',
      );
    } catch (_) {
      await clear();
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}