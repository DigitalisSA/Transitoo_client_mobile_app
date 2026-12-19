# Transitoo Client App

> **Transport & Mobility Client Application** — A Flutter-based mobile client for the Transitoo transport ecosystem. Enables users to book transport services, rent vehicles, track orders in real time, and manage their profile with secure authentication and push notifications.

---

## 📖 Table of Contents

- [Overview](#overview)
- [Features](#features)
- [System Design](#system-design)
- [Flutter Architecture](#flutter-architecture)
- [Folder Structure](#folder-structure)
- [Tech Stack](#tech-stack)
- [Services & API Integration](#services--api-integration)
- [Authentication & Security](#authentication--security)
- [Real-Time Notifications](#real-time-notifications)
- [Localization & Internationalization](#localization--internationalization)
- [Theme & Design System](#theme--design-system)
- [Getting Started](#getting-started)
- [Project Conventions](#project-conventions)
- [License](#license)

---

## 📱 Overview

The **Transitoo Client App** is the customer-facing mobile application of the Transitoo platform — a multi-service transport and mobility ecosystem. Built with **Flutter** (Dart SDK ^3.7.0), it provides a seamless experience for booking transport orders, renting vehicles, managing user profiles, and receiving real-time order updates via push notifications and WebSockets.

The app communicates with several backend microservices (Client Service, Orders Service, Driver Service, IAM Service, Notification Service, and Rental/Vehicle Service) over REST APIs and Socket.IO, with Firebase Cloud Messaging (FCM) handling push notifications even when the app is backgrounded or terminated.

---

## ✨ Features

| Category | Features |
|----------|----------|
| **Authentication** | OTP-based sign-in via email or phone, access/refresh token rotation, proactive token refresh (12-min cycle), secure token storage, logout & session revocation |
| **Transport Booking** | Multi-step booking flow (vehicle selection, item details, pricing, driver assignment, confirmation), real-time order tracking |
| **Vehicle Rental** | Rental catalogue, vehicle search & filtering, rental detail view, quote/devis generation, contract management, rental history |
| **Maps & Location** | OpenStreetMap-based interactive map (flutter_map), live driver/order markers, location autocomplete, geolocation permissions |
| **Notifications** | Firebase Cloud Messaging (FCM), local heads-up & lock-screen notifications, Socket.IO real-time event stream, notification history |
| **Profile** | Profile setup & editing, avatar upload (multipart), user preferences, language selection (EN/FR) |
| **Messaging** | In-app messaging screen for driver/customer communication |
| **Navigation** | Tab-based bottom navigation (Home, Messages, Rental, Profile), deep-link ready route registry |
| **Offline/Reliability** | Connectivity monitoring, request timeout handling, 401 automatic token refresh with request queuing, app lifecycle-aware token refresh |

---

## 🏗️ System Design

The client app follows a **layered, feature-based architecture** that separates concerns between the UI layer, business-logic services, and data/networking layer.

```
┌─────────────────────────────────────────────────────────────────┐
│                     PRESENTATION LAYER                          │
│  (lib/screens/ + lib/core/widgets/)                             │
│  Screens → Widgets → Provider (ChangeNotifier)                  │
└─────────────────────────────────────────────────────────────────┘
                              ↕
┌─────────────────────────────────────────────────────────────────┐
│                     BUSINESS LOGIC LAYER                        │
│  (lib/core/services/)                                           │
│  AuthService · ApiClient · NotificationService ·               │
│  OrderService · BookingApiService · RentalApiService ·          │
│  LocationService · WebSocketService · ...                       │
└─────────────────────────────────────────────────────────────────┘
                              ↕
┌─────────────────────────────────────────────────────────────────┐
│                     DATA / NETWORK LAYER                        │
│  REST APIs (http) · Socket.IO · Firebase FCM ·                  │
│  SharedPreferences · flutter_secure_storage                     │
└─────────────────────────────────────────────────────────────────┘
                              ↕
┌─────────────────────────────────────────────────────────────────┐
│                     EXTERNAL SERVICES                           │
│  TCS · TOS · TDS · TIAM · TNOT · TVS (microservices)            │
│  Firebase Console · OpenStreetMap (OSM)                         │
└─────────────────────────────────────────────────────────────────┘
```

### Key Design Decisions

1. **Provider for state management** — Lightweight, built-in Flutter recommendation; used via `ChangeNotifierProvider` / `Consumer` for locale and UI state.
2. **Singleton service pattern** — `ApiClient`, `NotificationService`, `AuthService`, `AppLifecycleService` are implemented as singletons/static classes for global access.
3. **Repository-less (service-direct) data access** — Feature screens call domain services directly (`BookingApiService`, `RentalApiService`, etc.), which in turn use `ApiClient` for HTTP or `WebSocketService`/`NotificationSocketService` for real-time streams.
4. **Custom tab router** — `AppRouter` maintains a single source of truth for tab routes (`/home`, `/messages`, `/rental`, `/profile`) with fade transitions and `pushReplacement`.
5. **Token resilience** — `ApiClient` intercepts 401 responses, silently refreshes the access token via `AuthService`, and replays queued requests to prevent logout loops.
6. **Firebase-first push** — FCM handles foreground/background/terminated messages; a native Android foreground service keeps the Socket.IO connection alive when the screen is locked.

---


## 📂 Folder Structure

```
client_app/
├── android/                  # Android platform project (Gradle, build config)
├── assets/
│   └── images/               # Static image assets
├── ios/                      # iOS platform project (Xcode, CocoaPods)
├── linux/, macos/, windows/  # Desktop platform projects
├── lib/
│   ├── main.dart             # App entry point, Firebase init, theme, routes
│   ├── core/
│   │   ├── constants/
│   │   │   └── api_constants.dart   # All REST/WebSocket endpoints & timeouts
│   │   ├── localization/
│   │   │   ├── app_localizations.dart
│   │   │   ├── locale_provider.dart # ChangeNotifier for EN/FR switching
│   │   │   └── translations.dart    # All localized strings
│   │   ├── models/
│   │   │   └── profile_models.dart
│   │   ├── navigation/
│   │   │   └── app_router.dart      # Tab route registry & navigation
│   │   ├── services/
│   │   │   ├── api_client.dart          # HTTP client with 401 retry + queue
│   │   │   ├── auth_service.dart        # OTP, refresh token, logout
│   │   │   ├── notification_service.dart# FCM + local notifications
│   │   │   ├── notification_socket_service.dart # Socket.IO stream
│   │   │   ├── websocket_service.dart
│   │   │   ├── booking_api_service.dart
│   │   │   ├── rental_api_service.dart
│   │   │   ├── order_service.dart
│   │   │   ├── location_service.dart
│   │   │   ├── connectivity_service.dart
│   │   │   ├── device_service.dart
│   │   │   ├── secure_storage_service.dart
│   │   │   ├── user_service.dart
│   │   │   ├── user_session_service.dart
│   │   │   └── app_lifecycle_service.dart
│   │   ├── theme/
│   │   │   ├── app_colors.dart        # Fleet Precision design palette
│   │   │   └── app_typography.dart
│   │   ├── utils/
│   │   │   ├── currency_formatter.dart
│   │   │   └── location_utils.dart
│   │   └── widgets/
│   │       ├── app_navigation.dart
│   │       ├── bottom_nav_bar.dart
│   │       ├── main_layout.dart
│   │       ├── map_overlay.dart
│   │       ├── location_autocomplete_field.dart
│   │       ├── custom_button.dart
│   │       └── custom_input_field.dart
│   └── screens/
│       ├── splash_screen.dart
│       ├── phone_number_screen.dart
│       ├── otp_verification_screen.dart
│       ├── home_screen.dart
│       ├── messages_screen.dart
│       ├── profile_screen.dart
│       ├── profile_setup_screen.dart
│       ├── booking/
│       │   ├── booking_screen.dart
│       │   ├── models/booking_models.dart
│       │   ├── models/mock_data.dart
│       │   ├── steps/
│       │   │   ├── vehicle_step.dart
│       │   │   ├── items_step.dart
│       │   │   ├── pricing_step.dart
│       │   │   ├── driver_step.dart
│       │   │   └── confirmation_step.dart
│       │   └── widgets/
│       │       ├── bottom_action_bar.dart
│       │       ├── driver_card.dart
│       │       ├── item_card.dart
│       │       ├── price_breakdown.dart
│       │       ├── stepper_header.dart
│       │       ├── summary_section.dart
│       │       └── vehicle_card.dart
│       ├── home/booking_sheet.dart
│       └── rental/
│           ├── rental_catalogue_screen.dart
│           ├── rental_booking_screen.dart
│           ├── rental_detail_screen.dart
│           ├── my_rentals_screen.dart
│           ├── rental_success_screen.dart
│           └── models/rental_models.dart
├── pubspec.yaml              # Flutter dependencies & assets
├── analysis_options.yaml     # Dart analyzer lint rules (flutter_lints)
├── google-services.json      # Firebase Android config
├── README.md
├── .gitignore
```

## 🛠️ Tech Stack

| Layer | Technology | Version | Purpose |
|-------|-----------|---------|---------|
| **Framework** | Flutter SDK | stable | Cross-platform UI toolkit |
| **Language** | Dart | ^3.7.0 | Application logic |
| **State Management** | provider | ^6.1.5+1 | ChangeNotifier-based state |
| **HTTP Client** | http | ^1.6.0 | REST API calls |
| **Maps** | flutter_map | ^8.3.0 | OpenStreetMap rendering |
| **Maps (Geo)** | latlong2 | ^0.9.1 | LatLng coordinates |
| **Local Storage** | shared_preferences | ^2.5.3 | Lightweight key-value |
| **Secure Storage** | flutter_secure_storage | ^10.3.1 | Encrypted token storage |
| **Push Notifications** | firebase_core | ^4.11.0 | Firebase initialization |
| | firebase_messaging | ^16.4.1 | FCM push messages |
| | flutter_local_notifications | ^19.5.0 | Heads-up / lock-screen notifications |
| **Real-Time** | socket_io_client | ^3.1.5 | WebSocket event stream |
| **Location** | geolocator | ^14.0.2 | GPS & position updates |
| **Permissions** | permission_handler | ^12.0.3 | Runtime permissions |
| **Media** | image_picker | ^1.2.1 | Photo / avatar selection |
| **Device Info** | device_info_plus | ^12.4.0 | Device identification |
| **Network Info** | network_info_plus | ^7.0.0 | Connectivity status |
| **URLs & Sharing** | url_launcher | ^6.3.2 | Open links / phone |
| | share_plus | ^12.0.2 | Share content |
| **Utilities** | uuid | ^4.5.3 | Unique identifiers |
| | google_fonts | ^6.3.2 | Inter font family |
| | flutter_lucide | ^1.11.0 | Icon set |
| | intl | 0.20.3 | Localization formatting |
| **Localization** | flutter_localizations | sdk | Flutter built-in i18n |
| **Dev Linting** | flutter_lints | ^5.0.0 | Recommended Dart lint rules |

---

## 🔌 Services & API Integration

The app integrates with six backend microservices. All endpoints are centralized in `lib/core/constants/api_constants.dart`.

| Service | Base URL | Responsibility |
|---------|----------|----------------|
| **TCS (Client Service)** | `https://tcs.digitalissa.com/api/v1` | Auth (OTP, login, profile), client management |
| **TOS (Orders Service)** | `https://tos.digitalissa.com/api/orders` | Transport order lifecycle |
| **TDS (Driver Service)** | `https://tds.digitalissa.com` | Driver assignment & tracking |
| **TIAM (IAM Service)** | `https://tiam.digitalissa.com` | Identity & access management |
| **TNOT (Notification Service)** | `https://tnot.digitalissa.com` | FCM token registration, notifications |
| **TVS (Rental/Vehicle Service)** | `https://tvs.digitalissa.com` | Vehicle catalogue, rentals, contracts |

### `ApiClient` (networking layer)

- Singleton HTTP wrapper with automatic `Authorization: Bearer <token>` header injection.
- Injects `X-Device-Id` on every request.
- **401 interceptor**: On token expiry, silently refreshes via `AuthService.refreshTokenSilently()`, queues concurrent requests during refresh, and replays them on success.
- 30-second default request timeout; 15-second quick timeout.

---

## 🔐 Authentication & Security

- **OTP Authentication**: Email or phone-based OTP flow (`sendOtp` → `verifyOtp`), returning `accessToken` + `refreshToken`.
- **Secure Storage**: Tokens and device ID stored in `flutter_secure_storage` (encrypted keystore/keychain).
- **Token Rotation**: Access tokens are short-lived (15 min). A **proactive refresh timer** runs every 12 minutes so users never experience a 401 mid-session.
- **Refresh Serialization**: `_refreshFuture` lock prevents concurrent refresh requests from consuming the same rotated refresh token (race-condition safe).
- **Logout**: Clears all local tokens, cancels refresh timers, and calls the server logout endpoint.

---

## 📬 Real-Time Notifications

The app combines **Firebase Cloud Messaging (FCM)** and **Socket.IO** for reliable real-time updates:

1. **FCM** — Handles lock-screen and background push notifications. Token is auto-registered with the Notification Service on app start and on token refresh.
2. **Local Notifications** — `flutter_local_notifications` creates heads-up popups and lock-screen visible alerts (Android `visibility: public`, `fullScreenIntent: true`; iOS `timeSensitive` interruption level).
3. **Socket.IO** — `NotificationSocketService` maintains a persistent WebSocket connection for instant in-app order updates. Reconnects on app resume.
4. **Android Foreground Service** — Keeps the process alive when the screen is locked so the Socket.IO connection does not drop (pattern similar to WhatsApp's persistent connection notification).

Notification history is kept in-memory (last 50) with read/unread tracking.

---

## 🌐 Localization & Internationalization

- **Supported locales**: English (`en`) and French (`fr`).
- **Provider**: `LocaleProvider` (`ChangeNotifier`) holds the active locale; changes are reflected app-wide via `Consumer<LocaleProvider>`.
- **Delegates**: `AppLocalizations.delegate` plus Flutter's global Material, Widgets, and Cupertino localizations.
- **Translations**: All strings managed in `lib/core/localization/translations.dart`.

---

## 🎨 Theme & Design System

The app follows the **Fleet Precision** design system, centralized in `lib/core/theme/`:

- **Primary brand color**: Deep Navy (`0xFF071B4D`)
- **Secondary / action color**: Fleet Green (`0xFF1FAF38`)
- **Accent / alert color**: Nav Orange (`0xFFFF7A00`)
- **Typography**: Inter (via `google_fonts`)
- **Material Design 3** with custom `ColorScheme.fromSeed`
- **Surface palette**: Layered surface colors (`surface`, `surfaceContainerLow`, `surfaceContainerHigh`, etc.) for elevation and depth
- All colors are defined as `static const` in `AppColors` to guarantee consistency across screens.

---

## 🚀 Getting Started

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.7.0+)
- Dart SDK (bundled with Flutter)
- Android Studio / Xcode (for platform builds)
- A Firebase project with `google-services.json` placed in `android/app/`

### Installation

```bash
# 1. Clone the repository
git clone <repository-url>
cd client_app

# 2. Install dependencies
flutter pub get

# 3. Verify Flutter setup
flutter doctor

# 4. Run the app
flutter run
```

### Supported Platforms

- Android (minimum SDK per `build.gradle.kts`)
- iOS
- Web, Linux, macOS, Windows (project configured, primarily developed for mobile)

### Build for Release

```bash
flutter build apk --release      # Android APK
flutter build ios --release      # iOS (requires macOS + Xcode)
flutter build web --release      # Web
```

---

## 📐 Project Conventions

When contributing to this project, please follow these conventions:

1. **Route registration**: To add a new tab, add the route name in `AppRoutes`, register the screen builder in `AppRouter._routes`, add a `NavItem` in `app_navigation.dart`, and add the translation key.
2. **API endpoints**: Add all new endpoints to `lib/core/constants/api_constants.dart` — never hardcode URLs in services.
3. **State management**: Use `ChangeNotifierProvider` / `Consumer` for UI state; keep business logic inside `lib/core/services/`.
4. **Translations**: Add new strings to `translations.dart` and reference via `AppLocalizations.of(context)`.
5. **Lint rules**: The project uses `package:flutter_lints/flutter.yaml`. Run `flutter analyze` before committing.
6. **Commit messages**: Use conventional commits (e.g., `feat:`, `fix:`, `chore:`, `docs:`).

---

## 📄 License

This project is part of the Transitoo platform. All rights reserved.

---

*Generated for the Transitoo Client App — Flutter client for transport & mobility services.*