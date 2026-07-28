// lib/core/services/device_service.dart
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:uuid/uuid.dart';
import 'secure_storage_service.dart';

class DeviceService {
  static const _uuid = Uuid();
  static final DeviceInfoPlugin _deviceInfo = DeviceInfoPlugin();

  static Future<String> getDeviceId() async {
    var id = await SecureStorageService.getDeviceId();
    if (id == null || id.isEmpty) {
      id = _uuid.v4();
      await SecureStorageService.setDeviceId(id);
      print('[DeviceService] Generated new deviceId: $id');
    }
    return id;
  }

  /// Get device name (e.g., "iPhone 14", "SM-G991B")
  static Future<String> getDeviceName() async {
    try {
      if (Platform.isAndroid) {
        final info = await _deviceInfo.androidInfo;
        return '${info.manufacturer} ${info.model}'.trim();
      } else if (Platform.isIOS) {
        final info = await _deviceInfo.iosInfo;
        return info.name ?? 'unknown device';
      }
    } catch (e) {
      print('[DeviceService] getDeviceName error: $e');
    }
    return 'Unknown Device';
  }

  /// Get device type (e.g., "android", "ios")
  static Future<String> getDeviceType() async {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

  /// Get all device info as a map for API headers
  static Future<Map<String, String>> getDeviceHeaders() async {
    final deviceId = await getDeviceId();
    final deviceName = await getDeviceName();
    final deviceType = await getDeviceType();

    return {
      'X-Device-Id': deviceId,
      'X-Device-Name': deviceName,
      'X-Device-Type': deviceType,
    };
  }
}