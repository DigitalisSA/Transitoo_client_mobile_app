// lib/core/services/fcm_background_handler.dart

import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// This MUST be a top-level function (not inside a class).
/// The `@pragma` annotation ensures tree-shaking doesn't remove it.
/// Firebase calls this when a message arrives and the app is
/// terminated (killed) or in the background (screen locked).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Firebase must be initialized in the background isolate
  await Firebase.initializeApp();

  print('[FCM-BG] Background message received: ${message.messageId}');
  print('[FCM-BG] Data: ${message.data}');
  print('[FCM-BG] Notification: ${message.notification?.title}');

  // If the message has a notification payload, FCM auto-displays it
  // in the system tray. But if it's a data-only message, we must
  // show a local notification ourselves.
  if (message.notification == null) {
    // Data-only message — show local notification manually
    final data = message.data;
    final title = data['title'] ?? 'Transitoo';
    final body = data['message'] ?? data['body'] ?? 'New update';

    final flutterLocalNotifications = FlutterLocalNotificationsPlugin();

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    await flutterLocalNotifications.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
    );

    const androidDetails = AndroidNotificationDetails(
      'transitoo_orders',
      'Order Updates',
      channelDescription: 'Notifications about your transport requests',
      importance: Importance.max,
      priority: Priority.high,
      showWhen: true,
      enableVibration: true,
      playSound: true,
      icon: '@mipmap/ic_launcher',
      visibility: NotificationVisibility.public,
      fullScreenIntent: true,
      category: AndroidNotificationCategory.message,
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    await flutterLocalNotifications.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title,
      body,
      const NotificationDetails(android: androidDetails, iOS: iosDetails),
      payload: jsonEncode(data),
    );

    print('[FCM-BG] Local notification shown for data-only message');
  } else {
    print('[FCM-BG] Notification payload present — FCM handles display');
  }
}