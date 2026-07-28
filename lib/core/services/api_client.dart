// lib/core/services/api_client.dart
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import 'auth_service.dart';
import 'device_service.dart';
import 'secure_storage_service.dart';

class ApiClient {
  static final http.Client _client = http.Client();
  static bool _isRefreshing = false;
  static final List<_QueuedRequest> _pendingQueue = [];

  static Future<http.Response> get(
    String url, {
    Map<String, String>? headers,
  }) => _request('GET', url, headers: headers);

  static Future<http.Response> post(
    String url, {
    Map<String, String>? headers,
    Object? body,
  }) => _request('POST', url, headers: headers, body: body);

  static Future<http.Response> put(
    String url, {
    Map<String, String>? headers,
    Object? body,
  }) => _request('PUT', url, headers: headers, body: body);

  static Future<http.Response> delete(
    String url, {
    Map<String, String>? headers,
  }) => _request('DELETE', url, headers: headers);

  static Future<http.Response> _request(
    String method,
    String url, {
    Map<String, String>? headers,
    Object? body,
    bool isRetry = false,
  }) async {
    final deviceId = await DeviceService.getDeviceId();
    final token = await SecureStorageService.getAccessToken();

    final defaultHeaders = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-Device-Id': deviceId,
      if (token != null) 'Authorization': 'Bearer $token',
    };

    if (headers != null) defaultHeaders.addAll(headers);

    late http.Response response;
    try {
      final uri = Uri.parse(url);
      final encodedBody =
          body is String ? body : (body != null ? jsonEncode(body) : null);

      switch (method) {
        case 'GET':
          response = await _client
              .get(uri, headers: defaultHeaders)
              .timeout(ApiConstants.requestTimeout);
          break;
        case 'POST':
          response = await _client
              .post(uri, headers: defaultHeaders, body: encodedBody)
              .timeout(ApiConstants.requestTimeout);
          break;
        case 'PUT':
          response = await _client
              .put(uri, headers: defaultHeaders, body: encodedBody)
              .timeout(ApiConstants.requestTimeout);
          break;
        case 'DELETE':
          response = await _client
              .delete(uri, headers: defaultHeaders)
              .timeout(ApiConstants.requestTimeout);
          break;
        default:
          throw Exception('Unsupported method: $method');
      }
    } catch (e) {
      throw Exception('Network error: $e');
    }

    // 401 interceptor with refresh-token queue
    if (response.statusCode == 401 && !isRetry) {
      if (_isRefreshing) {
        final queued = _QueuedRequest(method, url, headers, body);
        _pendingQueue.add(queued);
        return queued.future;
      }

      _isRefreshing = true;
      final refreshed = await AuthService.refreshTokenSilently();

      if (refreshed) {
        // Flush queue FIRST (while flag is still true, so new arrivals still queue)
        _flushQueue(success: true);
        // THEN clear the flag
        _isRefreshing = false;
        return _request(
          method,
          url,
          headers: headers,
          body: body,
          isRetry: true,
        );
      } else {
        _flushQueue(success: false);
        _isRefreshing = false;
        await AuthService.logout();
        throw Exception('SESSION_EXPIRED');
      }
    }

    return response;
  }

  static void _flushQueue({required bool success}) {
    while (_pendingQueue.isNotEmpty) {
      final req = _pendingQueue.removeAt(0);
      if (success) {
        req.retry();
      } else {
        req.fail(Exception('SESSION_EXPIRED'));
      }
    }
  }
}

class _QueuedRequest {
  final String method;
  final String url;
  final Map<String, String>? headers;
  final Object? body;
  final _completer = Completer<http.Response>();

  _QueuedRequest(this.method, this.url, this.headers, this.body);

  Future<http.Response> get future => _completer.future;

  void retry() {
    ApiClient._request(
      method,
      url,
      headers: headers,
      body: body,
      isRetry: true,
    ).then(_completer.complete).catchError(_completer.completeError);
  }

  void fail(Object error) => _completer.completeError(error);
}
