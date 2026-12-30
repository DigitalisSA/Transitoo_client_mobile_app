// lib/core/services/notification_service.dart
// CHANGED: the permanent foreground-service keep-alive notification
// ("Transitoo — Connected — receiving order updates") is REMOVED.
// The native foreground service is now used ONLY by AppUpdateService,
// and only while an update APK is downloading.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import 'app_lifecycle_service.dart';
import 'notification_socket_service.dart';
import 'secure_storage_service.dart';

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

  String? get fcmToken => _fcmToken;

  // ── INITIALIZATION ──
  Future<void> initialize() async {
    if (_isInitialized) return;
    print('[NotificationService] Initializing...');

    await _createNotificationChannels();
    await _initLocalNotifications();
    await _initFCM();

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
  Future<void> _createNotificationChannels() async {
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

    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(orderChannel);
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

    await _localNotifications
        .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>()
        ?.requestPermissions(alert: true, badge: true, sound: true);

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
        criticalAlert: true,
      );
      print('[FCM] Permission: ${settings.authorizationStatus}');

      _fcmToken = await _fcm.getToken();
      print(
          '[FCM] Token: ${_fcmToken != null ? "${_fcmToken!.substring(0, 30)}..." : "NULL"}');
      if (_fcmToken != null) {
        await _registerTokenWithServer();
      }

      _fcm.onTokenRefresh.listen((token) {
        print('[FCM] Token refreshed');
        _fcmToken = token;
        _registerTokenWithServer();
      });

      _fcmForegroundSub =
          FirebaseMessaging.onMessage.listen(_onFCMForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen(_onFCMMessageOpenedApp);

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
    final isForeground = AppLifecycleService.instance.isInForeground;
    if (!isForeground) {
      _showLocalNotification(notification);
    }
  }

  // ── SHOW LOCAL NOTIFICATION ──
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
      importance: Importance.max,
      priority: Priority.max,
      showWhen: true,
      enableVibration: true,
      playSound: true,
      icon: '@mipmap/ic_launcher',
      visibility: NotificationVisibility.public,
      fullScreenIntent: true,
      category: AndroidNotificationCategory.message,
      ticker: 'Transitoo notification',
      channelAction: AndroidNotificationChannelAction.createIfNotExists,
      largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
      autoCancel: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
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