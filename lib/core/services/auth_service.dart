// lib/core/services/auth_service.dart
//
// FIXES APPLIED:
// 1. Added refresh serialization lock (_refreshFuture) — prevents concurrent
//    refresh requests from consuming the same rotated refresh token.
// 2. Added proactive token refresh timer — refreshes every 12 minutes
//    (before the 15-minute access token expires), so the user never
//    experiences a 401 delay. This is how WhatsApp does it.
// 3. updateProfileWithAvatar now handles 401 with a single retry.
// 4. logout() stops the proactive refresh timer.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../constants/api_constants.dart';
import 'api_client.dart';
import 'device_service.dart';
import 'secure_storage_service.dart';
import 'user_service.dart';

class AuthService {
  // ── Refresh serialization ──
  // Only ONE refresh HTTP request runs at a time. All other callers
  // await the same Future. This prevents the rotated refresh token
  // from being consumed twice.
  static Future<bool>? _refreshFuture;

  // ── Proactive refresh ──
  static Timer? _proactiveRefreshTimer;
  static const _proactiveRefreshInterval = Duration(minutes: 12);

  // ═══════════════════════════════════════════════════════════════
  //  PROACTIVE TOKEN REFRESH
  // ═══════════════════════════════════════════════════════════════

  /// Start a periodic timer that silently refreshes the access token
  /// every 12 minutes. Call after login and on app startup.
  static void startProactiveRefresh() {
    _proactiveRefreshTimer?.cancel();
    _proactiveRefreshTimer = Timer.periodic(
      _proactiveRefreshInterval,
      (_) async {
        print('[AuthService] Proactive token refresh triggered...');
        final result = await refreshTokenSilently();
        if (!result) {
          print('[AuthService] Proactive refresh failed — '
              'will retry next cycle');
        }
      },
    );
    print('[AuthService] Proactive refresh started '
        '(every ${_proactiveRefreshInterval.inMinutes}min)');
  }

  /// Stop the proactive refresh timer. Call on logout.
  static void stopProactiveRefresh() {
    _proactiveRefreshTimer?.cancel();
    _proactiveRefreshTimer = null;
    print('[AuthService] Proactive refresh stopped');
  }

  /// Call on app startup if the user is already logged in.
  /// Ensures the proactive refresh timer is running even if the
  /// app was killed and reopened without re-logging in.
  static Future<void> initializeTokenRefresh() async {
    final loggedIn = await isLoggedIn();
    if (loggedIn) {
      startProactiveRefresh();
      print('[AuthService] Token refresh initialized (user already logged in)');
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  SEND OTP
  // ═══════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> sendOtp({required String phone}) async {
    print('[AuthService] Sending OTP to: $phone');
    try {
      final response = await http
          .post(
            Uri.parse(ApiConstants.sendOtpEndpoint),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'phone': phone}),
          )
          .timeout(ApiConstants.requestTimeout);

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'message': data['message'],
          'data': data['data'],
        };
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Failed to send OTP',
      };
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  RESEND OTP
  // ═══════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> resendOtp({required String phone}) async {
    print('[AuthService] Resending OTP to: $phone');
    try {
      final response = await http
          .post(
            Uri.parse(ApiConstants.resendOtpEndpoint),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'phone': phone}),
          )
          .timeout(ApiConstants.requestTimeout);

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'message': data['message'],
          'data': data['data'],
        };
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Failed to resend OTP',
      };
    } catch (e) {
      print('[AuthService] Resend OTP error: $e');
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  VERIFY OTP
  // ═══════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> verifyOtp({
    required String phone,
    required String otp,
  }) async {
    print('[AuthService] Verifying OTP for: $phone');
    final deviceHeaders = await DeviceService.getDeviceHeaders();
    print('[AuthService] Device headers: $deviceHeaders');

    try {
      final response = await http
          .post(
            Uri.parse(ApiConstants.verifyOtpEndpoint),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              ...deviceHeaders,
            },
            body: jsonEncode({'phone': phone, 'otp': otp}),
          )
          .timeout(ApiConstants.requestTimeout);

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final tokenData = data['data'] as Map<String, dynamic>;
        final accessToken = tokenData['accessToken'] as String?;
        final refreshToken = tokenData['refreshToken'] as String?;
        final returnedDeviceId = tokenData['deviceId'] as String?;

        if (accessToken != null) {
          await SecureStorageService.setAccessToken(accessToken);
        }
        if (refreshToken != null) {
          await SecureStorageService.setRefreshToken(refreshToken);
        }
        if (returnedDeviceId != null) {
          await SecureStorageService.setDeviceId(returnedDeviceId);
        }

        final user = tokenData['user'] as Map<String, dynamic>?;
        if (user != null) await UserService.saveUser(user);

        // ✅ Start proactive refresh so the token never expires silently
        startProactiveRefresh();

        return {
          'success': true,
          'message': data['message'],
          'data': tokenData,
          'isNewUser': tokenData['isNewUser'] == true,
        };
      }
      return {'success': false, 'message': data['message'] ?? 'Invalid OTP'};
    } catch (e) {
      print('[AuthService] Verify OTP error: $e');
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  SILENT TOKEN REFRESH (with serialization lock)
  // ═══════════════════════════════════════════════════════════════
  //
  //  If a refresh is already in progress, new callers await the
  //  same Future instead of firing a second HTTP request with
  //  the same (now-consumed) refresh token.

  static Future<bool> refreshTokenSilently() async {
    // If a refresh is already running, piggyback on it
    if (_refreshFuture != null) {
      print('[AuthService] Refresh already in progress — waiting...');
      return _refreshFuture!;
    }

    // Start a new refresh
    _refreshFuture = _doRefresh();
    final result = await _refreshFuture!;
    _refreshFuture = null; // Clear so the next call can start fresh
    return result;
  }

  static Future<bool> _doRefresh() async {
    final refreshToken = await SecureStorageService.getRefreshToken();
    final deviceHeaders = await DeviceService.getDeviceHeaders();

    if (refreshToken == null) {
      print('[AuthService] No refresh token available');
      return false;
    }

    try {
      final response = await http
          .post(
            Uri.parse(ApiConstants.refreshEndpoint),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              ...deviceHeaders,
            },
            body: jsonEncode({'refreshToken': refreshToken}),
          )
          .timeout(ApiConstants.requestTimeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final tokenData = data['data'] as Map<String, dynamic>?;
        if (tokenData != null) {
          final newAccess = tokenData['accessToken'] as String?;
          final newRefresh = tokenData['refreshToken'] as String?;
          if (newAccess != null) {
            // Write new tokens to secure storage
            await SecureStorageService.setAccessToken(newAccess);
            if (newRefresh != null) {
              await SecureStorageService.setRefreshToken(newRefresh);
            }
            print('[AuthService] Tokens refreshed silently');
            return true;
          }
        }
      }

      print('[AuthService] Refresh failed: ${response.statusCode}');
      return false;
    } catch (e) {
      print('[AuthService] Silent refresh exception: $e');
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  GET CURRENT USER
  // ═══════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> getCurrentUser() async {
    try {
      final response = await ApiClient.get(ApiConstants.meEndpoint);
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final user = data['data']['user'] as Map<String, dynamic>;
        await UserService.saveUser(user);
        return {'success': true, 'data': data['data']};
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Failed to load user',
      };
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  UPDATE PROFILE (JSON)
  // ═══════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> updateProfile(
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await ApiClient.put(
        ApiConstants.updateProfileEndpoint,
        body: body,
      );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final user = data['data']['user'] as Map<String, dynamic>;
        await UserService.saveUser(user);
        return {'success': true, 'data': data['data']};
      }
      return {'success': false, 'message': data['message'] ?? 'Update failed'};
    } catch (e) {
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  // ═══════════════════════════════════════════════════════════════
  //  UPDATE PROFILE WITH AVATAR (multipart — with 401 retry)
  // ═══════════════════════════════════════════════════════════════
  //
  //  This method bypasses ApiClient because it uses MultipartRequest.
  //  We handle 401 manually with a single retry.

  static Future<Map<String, dynamic>> updateProfileWithAvatar({
    required Map<String, String> fields,
    File? avatarFile,
  }) async {
    print('[AuthService] Updating profile with avatar...');

    // Get fresh token (proactive refresh keeps it fresh, but read it
    // right before the request for maximum freshness)
    var token = await SecureStorageService.getAccessToken();
    if (token == null) {
      return {'success': false, 'message': 'Not authenticated'};
    }

    // ── Attempt 1 ──
    http.Response response = await _doMultipartUpload(token, fields, avatarFile);

    // ── If 401 → refresh token and retry once ──
    if (response.statusCode == 401) {
      print('[AuthService] Avatar upload got 401, refreshing token...');
      final refreshed = await refreshTokenSilently();
      if (refreshed) {
        token = await SecureStorageService.getAccessToken();
        if (token != null) {
          response = await _doMultipartUpload(token, fields, avatarFile);
        } else {
          return {'success': false, 'message': 'Token refresh failed'};
        }
      } else {
        return {'success': false, 'message': 'Session expired'};
      }
    }

    print('[AuthService] Update profile response: ${response.statusCode}');

    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final user = data['data']['user'] as Map<String, dynamic>;
        await UserService.saveUser(user);
        return {'success': true, 'data': data['data']};
      }
      return {'success': false, 'message': data['message'] ?? 'Update failed'};
    } catch (e, stack) {
      print('[AuthService] Update profile parse error: $e');
      print(stack);
      return {'success': false, 'message': 'Failed to parse response'};
    }
  }

  /// Internal: perform the multipart upload with the given token.
  static Future<http.Response> _doMultipartUpload(
    String token,
    Map<String, String> fields,
    File? avatarFile,
  ) async {
    final uri = Uri.parse(ApiConstants.updateProfileEndpoint);
    final request = http.MultipartRequest('PUT', uri);
    request.headers['Authorization'] = 'Bearer $token';

    // Text fields
    fields.forEach((key, value) {
      if (value.trim().isNotEmpty) {
        request.fields[key] = value.trim();
      }
    });

    // Avatar file with explicit MIME type
    if (avatarFile != null) {
      final fileName = avatarFile.path
          .split(Platform.pathSeparator)
          .last
          .toLowerCase();
      final fileSize = await avatarFile.length();
      print('[AuthService] Uploading file: $fileName ($fileSize bytes)');

      final ext = fileName.split('.').last;
      String mimeType = 'image/jpeg'; // fallback
      switch (ext) {
        case 'jpg':
        case 'jpeg':
          mimeType = 'image/jpeg';
          break;
        case 'png':
          mimeType = 'image/png';
          break;
        case 'gif':
          mimeType = 'image/gif';
          break;
        case 'webp':
          mimeType = 'image/webp';
          break;
      }

      final multipartFile = await http.MultipartFile.fromPath(
        'avatar',
        avatarFile.path,
        filename: fileName,
        contentType: MediaType.parse(mimeType),
      );
      request.files.add(multipartFile);
      print('[AuthService] Attaching avatar: $fileName ($mimeType)');
    }

    final streamedResponse =
        await request.send().timeout(ApiConstants.requestTimeout);
    return http.Response.fromStream(streamedResponse);
  }

  // ═══════════════════════════════════════════════════════════════
  //  IS LOGGED IN
  // ═══════════════════════════════════════════════════════════════

  static Future<bool> isLoggedIn() async {
    final token = await SecureStorageService.getAccessToken();
    return token != null && token.isNotEmpty;
  }

  // ═══════════════════════════════════════════════════════════════
  //  LOGOUT
  // ═══════════════════════════════════════════════════════════════

  static Future<void> logout() async {
    // Stop proactive refresh immediately
    stopProactiveRefresh();

    final refreshToken = await SecureStorageService.getRefreshToken();
    final deviceHeaders = await DeviceService.getDeviceHeaders();

    if (refreshToken != null) {
      try {
        await http
            .post(
              Uri.parse(ApiConstants.logoutEndpoint),
              headers: {
                'Accept': 'application/json',
                'Content-Type': 'application/json',
                ...deviceHeaders,
              },
              body: jsonEncode({'refreshToken': refreshToken}),
            )
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        print('[AuthService] Logout request failed (ignoring): $e');
      }
    } else {
      print('[AuthService] Missing credentials, skipping server logout');
    }

    // Clear all local state
    _refreshFuture = null;
    await SecureStorageService.clearAll();
    await UserService.clearUser();
    print('[AuthService] Logout complete');
  }
}