import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageService {
  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';
  static const _deviceIdKey = 'device_id';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  static Future<void> setAccessToken(String token) =>
      _storage.write(key: _accessTokenKey, value: token);
  static Future<String?> getAccessToken() =>
      _storage.read(key: _accessTokenKey);
  static Future<void> deleteAccessToken() =>
      _storage.delete(key: _accessTokenKey);

  static Future<void> setRefreshToken(String token) =>
      _storage.write(key: _refreshTokenKey, value: token);
  static Future<String?> getRefreshToken() =>
      _storage.read(key: _refreshTokenKey);
  static Future<void> deleteRefreshToken() =>
      _storage.delete(key: _refreshTokenKey);

  static Future<void> setDeviceId(String id) =>
      _storage.write(key: _deviceIdKey, value: id);
  static Future<String?> getDeviceId() =>
      _storage.read(key: _deviceIdKey);

  static Future<void> clearAll() async {
    await _storage.deleteAll();
  }
}