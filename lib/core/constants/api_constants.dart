// lib/core/constants/api_constants.dart
class ApiConstants {
  ApiConstants._();

  // ── Client Service (TCS) ──
  static const String baseUrl = 'https://tcs.digitalissa.com/api/v1';
  static const String wsUrl = 'https://tcs.digitalissa.com';

  // -- Orders Service (TOS)
  static const String ordersEndpoint = 'https://tos.digitalissa.com/api/orders';

  // ── Driver Service (TDS) ──
  static const String tdsBaseUrl = 'https://tds.digitalissa.com';

  // ── IAM Service (TIAM) ──
  static const String tiamBaseUrl = 'https://tiam.digitalissa.com';

  // ── Notification Service (TNOT) ──
  static const String notiBaseUrl = 'https://tnot.digitalissa.com';
  static const String notiWsUrl = 'https://tnot.digitalissa.com';

  // Auth endpoints (TCS)
  static const String sendOtpEndpoint = '$baseUrl/auth/send-otp';
  static const String resendOtpEndpoint = '$baseUrl/auth/resend-otp';
  static const String verifyOtpEndpoint = '$baseUrl/auth/verify-otp';
  static const String refreshEndpoint = '$baseUrl/auth/refresh';
  static const String logoutEndpoint = '$baseUrl/auth/logout';
  static const String meEndpoint = '$baseUrl/auth/me';
  static const String updateProfileEndpoint = '$baseUrl/clients/profile';
  static const String revokeAllEndpoint = '$baseUrl/auth/revoke-all';

  static const Duration requestTimeout = Duration(seconds: 30);
}