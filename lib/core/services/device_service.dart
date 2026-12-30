// lib/core/services/device_service.dart
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import 'secure_storage_service.dart';

class DeviceService {
  static const _uuid = Uuid();
  static final DeviceInfoPlugin _deviceInfo = DeviceInfoPlugin();
  static const MethodChannel _native = MethodChannel('com.transitoo/app_update');

  static Future<String> getDeviceId() async {
    var id = await SecureStorageService.getDeviceId();
    if (id == null || id.isEmpty) {
      id = _uuid.v4();
      await SecureStorageService.setDeviceId(id);
      print('[DeviceService] Generated new deviceId: $id');
    }
    return id;
  }

  /// ANDROID_ID (SSAID) — survives app reinstall on the same phone.
  /// Resets only on factory reset. Used as secondary device identity.
  static Future<String?> getAndroidId() async {
    if (!Platform.isAndroid) return null;
    try {
      final id = await _native.invokeMethod<String>('getAndroidId');
      return (id == null || id.isEmpty) ? null : id;
    } catch (e) {
      print('[DeviceService] getAndroidId error: $e');
      return null;
    }
  }

  static Future<String> getDeviceName() async {
    try {
      if (Platform.isAndroid) {
        final info = await _deviceInfo.androidInfo;
        return '${info.manufacturer} ${info.model}'.trim();
      } else if (Platform.isIOS) {
        final info = await _deviceInfo.iosInfo;
        return info.name;
      }
    } catch (e) {
      print('[DeviceService] getDeviceName error: $e');
    }
    return 'Unknown Device';
  }

  static Future<String> getDeviceType() async {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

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

  /// Full hardware profile sent to the device registry.
  static Future<Map<String, dynamic>> getDeviceProfile() async {
    final deviceId = await getDeviceId();
    final androidId = await getAndroidId();
    final map = <String, dynamic>{
      'device_id': deviceId,
      'android_id': androidId,
      'platform': await getDeviceType(),
      'device_name': await getDeviceName(),
    };
    try {
      if (Platform.isAndroid) {
        final info = await _deviceInfo.androidInfo;
        map.addAll({
          'brand': info.brand,
          'model': info.model,
          'manufacturer': info.manufacturer,
          'os_version': info.version.release,
          'sdk_int': info.version.sdkInt,
          'hardware_signature':
              '${info.brand}|${info.manufacturer}|${info.model}|${info.device}|${info.hardware}'
                  .substring(0, 250),
        });
      } else if (Platform.isIOS) {
        final info = await _deviceInfo.iosInfo;
        map.addAll({
          'brand': 'Apple',
          'model': info.model,
          'manufacturer': 'Apple',
          'os_version': info.systemVersion,
          'hardware_signature': info.identifierForVendor ?? '',
        });
      }
    } catch (e) {
      print('[DeviceService] getDeviceProfile error: $e');
    }
    return map;
  }
}