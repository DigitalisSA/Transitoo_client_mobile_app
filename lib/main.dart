// lib/main.dart
// Entry point with localization delegates and auto-detection.

import 'package:client_app/core/services/app_lifecycle_service.dart';
import 'package:client_app/core/services/auth_service.dart';
import 'package:client_app/core/services/fcm_background_handler.dart';
import 'package:client_app/core/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'core/localization/app_localizations.dart';
import 'core/localization/locale_provider.dart';
import 'core/theme/app_colors.dart';
import 'screens/splash_screen.dart';
import 'core/navigation/app_navigator.dart';
import 'core/services/app_update_service.dart';
import 'core/services/access_control_service.dart';

// Top-level handler — runs when app is killed or in background
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  print('[FCM] 🔔 Background message: ${message.messageId}');
  print('[FCM] Title: ${message.notification?.title}');
  print('[FCM] Body: ${message.notification?.body}');
  // FCM automatically shows the notification in the system tray
  // when the message has a "notification" payload.
  // No additional code needed here for basic display.
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase (required for FCM push notifications)
  bool firebaseReady = false;
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
    firebaseReady = true;
    print('[MAIN] ✅ Firebase initialized');
  } catch (e) {
    print('[MAIN] ⚠ Firebase not configured: $e');
    print('[MAIN] Push notifications (lock screen) will not work.');
  }

  // ← REMOVED: duplicate FirebaseMessaging.onBackgroundMessage registration

  await AuthService.initializeTokenRefresh();

  // Listen for app resume to immediately refresh the token
  // (proactive timer doesn't fire when app is backgrounded)
  AppLifecycleService.instance.startListening();
  AppLifecycleService.instance.stateStream.listen((state) {
    if (state == AppLifecycleState.resumed) {
      print('[MAIN] App resumed — refreshing token immediately');
      AuthService.refreshTokenSilently();
      AppUpdateService.instance.checkNow().then((info) {
        if (info != null) AppUpdateService.instance.maybePrompt();
      });
      AccessControlService.instance.checkNow();
    }
  });

  // Initialize notification service (FCM + socket + local notifications)
  await NotificationService.instance.initialize();

  runApp(const TransitooDriverApp());
}

class TransitooDriverApp extends StatelessWidget {
  const TransitooDriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => LocaleProvider(),
      child: Consumer<LocaleProvider>(
        builder: (context, localeProvider, child) {
          return MaterialApp(
            title: 'Transitoo Client',
            navigatorKey: AppNavigator.key,
            debugShowCheckedModeBanner: false,
            locale: localeProvider.locale,
            supportedLocales: const [Locale('en'), Locale('fr')],
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            localeResolutionCallback: (locale, supportedLocales) {
              if (locale == null) return const Locale('en');
              for (final supported in supportedLocales) {
                if (supported.languageCode == locale.languageCode) {
                  return supported;
                }
              }
              return const Locale('en');
            },
            theme: ThemeData(
              useMaterial3: true,
              scaffoldBackgroundColor: AppColors.surfaceContainerLowest,
              colorScheme: ColorScheme.fromSeed(
                seedColor: AppColors.fleetGreen,
                primary: AppColors.fleetGreen,
                secondary: AppColors.deepNavy,
                surface: AppColors.surface,
                onSurface: AppColors.onSurface,
                error: AppColors.error,
              ),
              fontFamily: 'Inter',
            ),
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}
