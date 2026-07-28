// lib/core/services/notification_service.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import 'app_lifecycle_service.dart';
import 'notification_socket_service.dart';
import 'secure_storage_service.dart';
import 'user_service.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService _instance = NotificationService._();
  static NotificationService get instance => _instance;

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final FirebaseMessaging _fcm = FirebaseMessaging.instance;

  final List<Map<String, dynamic>> _notificationHistory = [];
  final StreamController<List<Map<String, dynamic>>> _historyController =
      StreamController<List<Map<String, dynamic>>>.broadcast();

  Stream<List<Map<String, dynamic>>> get historyStream =>
      _historyController.stream;
  List<Map<String, dynamic>> get notificationHistory =>
      List.unmodifiable(_notificationHistory);

  bool _isInitialized = false;
  bool _fcmAvailable = false;
  String? _fcmToken;
  StreamSubscription? _socketSubscription;
  StreamSubscription? _lifecycleSub;
  StreamSubscription? _fcmForegroundSub;

  // Foreground service channel
  static const MethodChannel _fgChannel =
      MethodChannel('com.transitoo/foreground_service');

  String? get fcmToken => _fcmToken;

  // ── INITIALIZATION ──

  Future<void> initialize() async {
    if (_isInitialized) return;
    print('[NotificationService] Initializing...');

    await _createNotificationChannels();
    await _initLocalNotifications();
    await _initFCM();

    // Start Android foreground service to keep process alive
    await _startForegroundService();

    await NotificationSocketService.instance.connect();

    _socketSubscription =
        NotificationSocketService.instance.notificationStream.listen(
      _onSocketNotification,
      onError: (err) => print('[NotificationService] Stream error: $err'),
    );

    _lifecycleSub =
        AppLifecycleService.instance.stateStream.listen((state) {
      if (state == AppLifecycleState.resumed) {
        print('[NotificationService] App resumed');
        NotificationSocketService.instance.reconnectIfNeeded();
        _registerTokenWithServer();
      }
    });

    await _loadHistory();

    _isInitialized = true;
    print('[NotificationService] Initialized (FCM: $_fcmAvailable)');
  }

  // ── NOTIFICATION CHANNELS ──
  // Create BOTH the main channel and a high-priority heads-up channel

  Future<void> _createNotificationChannels() async {
    // Main channel — order updates
    const orderChannel = AndroidNotificationChannel(
      'transitoo_orders',
      'Order Updates',
      description: 'Notifications about your transport requests',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
      enableLights: true,
      showBadge: true,
    );

    // Silent channel — background keep-alive
    const serviceChannel = AndroidNotificationChannel(
      'transitoo_service',
      'Background Service',
      description: 'Keeps Transitoo connected for real-time updates',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
      showBadge: false,
    );

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(orderChannel);
      await androidPlugin.createNotificationChannel(serviceChannel);
      print('[NotificationService] Android channels created');
    }
  }

  // ── LOCAL NOTIFICATIONS ──

  Future<void> _initLocalNotifications() async {
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    await _localNotifications.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: (details) {
        _onNotificationTapped(details.payload);
      },
    );

    // iOS permissions
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(alert: true, badge: true, sound: true);

    // Android 13+ notification permission
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.requestNotificationsPermission();
    }

    print('[NotificationService] Local notifications initialized');
  }

  // ── FCM ──

  Future<void> _initFCM() async {
    try {
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
        // Android 13+ critical for lock screen
        criticalAlert: true,
      );
      print('[FCM] Permission: ${settings.authorizationStatus}');

      _fcmToken = await _fcm.getToken();
      print('[FCM] Token: ${_fcmToken != null ? "${_fcmToken!.substring(0, 30)}..." : "NULL"}');

      if (_fcmToken != null) {
        await _registerTokenWithServer();
      }

      _fcm.onTokenRefresh.listen((token) {
        print('[FCM] Token refreshed');
        _fcmToken = token;
        _registerTokenWithServer();
      });

      // Foreground messages
      _fcmForegroundSub =
          FirebaseMessaging.onMessage.listen(_onFCMForegroundMessage);

      // Background tap
      FirebaseMessaging.onMessageOpenedApp.listen(_onFCMMessageOpenedApp);

      // Terminated tap
      final initialMessage = await _fcm.getInitialMessage();
      if (initialMessage != null) {
        Future.delayed(
          const Duration(seconds: 1),
          () => _onFCMMessageOpenedApp(initialMessage),
        );
      }

      _fcmAvailable = true;
      print('[FCM] Initialized');
    } catch (e) {
      _fcmAvailable = false;
      print('[FCM] Not available: $e');
    }
  }

  // ── ANDROID FOREGROUND SERVICE ──
  // This keeps the process alive when screen is locked / app is backgrounded.
  // Without this, Android may kill the process and Socket.IO dies.
  // WhatsApp does the same thing (their persistent "Checking for new messages" notification).

  Future<void> _startForegroundService() async {
    if (!Platform.isAndroid) return;

    try {
      final result = await _fgChannel.invokeMethod('startService', {
        'title': 'Transitoo',
        'body': 'Connected — receiving order updates',
        'channelId': 'transitoo_service',
        'channelName': 'Background Service',
      });
      print('[FGService] Started: $result');
    } catch (e) {
      // Channel not implemented yet — that's fine, service is optional
      print('[FGService] Not available (native code not wired): $e');
    }
  }

  Future<void> stopForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _fgChannel.invokeMethod('stopService');
    } catch (_) {}
  }

  // ── REGISTER FCM TOKEN WITH SERVER ──

  Future<void> _registerTokenWithServer() async {
    if (_fcmToken == null) return;

    try {
      final accessToken = await SecureStorageService.getAccessToken();
      if (accessToken == null) return;

      final url = Uri.parse(
          '${ApiConstants.notiBaseUrl}/notifications/register-fcm-token');

      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
        body: jsonEncode({'fcm_token': _fcmToken}),
      );

      if (response.statusCode == 200) {
        print('[FCM] Token registered with server');
      } else {
        print('[FCM] Token registration failed: ${response.statusCode}');
      }
    } catch (e) {
      print('[FCM] Token registration error: $e');
    }
  }

  // ── FCM HANDLERS ──

  void _onFCMForegroundMessage(RemoteMessage message) {
    print('[FCM] Foreground: ${message.notification?.title}');

    final notification = message.notification;
    final data = message.data;

    final notifMap = {
      'id': data['notificationId'] ?? DateTime.now().millisecondsSinceEpoch,
      'type': data['type'] ?? 'general',
      'title': notification?.title ?? 'Transitoo',
      'message': notification?.body ?? 'New notification',
      'metadata': data,
      'receivedAt': DateTime.now().toIso8601String(),
    };

    _addToHistory(notifMap);

    // Always show local notification for foreground FCM
    // This gives the user heads-up popup even when they're using the app
    _showLocalNotification(notifMap);
  }

  void _onFCMMessageOpenedApp(RemoteMessage message) {
    print('[FCM] Opened from: ${message.data}');
    _onNotificationTapped(jsonEncode(message.data));
  }

  // ── SOCKET HANDLER ──

  void _onSocketNotification(Map<String, dynamic> notification) {
    print('[NotificationService] Socket: ${notification['title']}');
    _addToHistory(notification);

    // Show local notification if app is not in foreground
    final isForeground = AppLifecycleService.instance.isInForeground;
    if (!isForeground) {
      _showLocalNotification(notification);
    }
  }

  // ── SHOW LOCAL NOTIFICATION ──
  // Configured for lock screen visibility + heads-up popup

  Future<void> _showLocalNotification(
      Map<String, dynamic> notification) async {
    final title = notification['title']?.toString() ?? 'Transitoo';
    final body = notification['message']?.toString() ?? 'New update';
    final payload = jsonEncode({
      'type': notification['type'],
      'orderId':
          notification['metadata']?['orderId'] ?? notification['orderId'],
    });

    final androidDetails = AndroidNotificationDetails(
      'transitoo_orders',
      'Order Updates',
      channelDescription: 'Notifications about your transport requests',
      importance: Importance.max,     // Shows as heads-up popup
      priority: Priority.max,         // Highest priority
      showWhen: true,
      enableVibration: true,
      playSound: true,
      icon: '@mipmap/ic_launcher',
      // ── LOCK SCREEN: These three are the key settings ──
      visibility: NotificationVisibility.public,  // Show full content on lock screen
      fullScreenIntent: true,                     // Wake screen for critical notifications
      category: AndroidNotificationCategory.message,
      ticker: 'Transitoo notification',
      // ── HEADS-UP: Force popup even in Do Not Disturb ──
      channelAction: AndroidNotificationChannelAction.createIfNotExists,
      // Large icon for visibility
      largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
      autoCancel: true,
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      // ── iOS LOCK SCREEN: Time-sensitive breaks through Focus/DND ──
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    await _localNotifications.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      NotificationDetails(android: androidDetails, iOS: iosDetails),
      payload: payload,
    );

    print('[NotificationService] Local notification shown');
  }

  // ── HISTORY ──

  void _addToHistory(Map<String, dynamic> notification) {
    final id = notification['id'];
    if (id != null && _notificationHistory.any((n) => n['id'] == id)) {
      return;
    }

    _notificationHistory.insert(0, {
      ...notification,
      'read': false,
      'localTimestamp': DateTime.now().toIso8601String(),
    });

    if (_notificationHistory.length > 50) {
      _notificationHistory.removeLast();
    }

    _historyController.add(List.unmodifiable(_notificationHistory));
    _persistHistory();
  }

  Future<void> _persistHistory() async {}
  Future<void> _loadHistory() async {}

  // ── PUBLIC API ──

  void markAsRead(int notificationId) {
    final index =
        _notificationHistory.indexWhere((n) => n['id'] == notificationId);
    if (index >= 0) {
      _notificationHistory[index]['read'] = true;
      _historyController.add(List.unmodifiable(_notificationHistory));
    }
  }

  void markAllAsRead() {
    for (final n in _notificationHistory) {
      n['read'] = true;
    }
    _historyController.add(List.unmodifiable(_notificationHistory));
  }

  int get unreadCount =>
      _notificationHistory.where((n) => n['read'] != true).length;

  void dispose() {
    stopForegroundService();
    _socketSubscription?.cancel();
    _lifecycleSub?.cancel();
    _fcmForegroundSub?.cancel();
    _historyController.close();
    NotificationSocketService.instance.dispose();
  }

  void _onNotificationTapped(String? payload) {
    print('[NotificationService] Tapped: $payload');
    // TODO: Navigate to order details based on payload
  }
}