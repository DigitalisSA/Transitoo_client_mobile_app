// lib/core/services/user_session_service.dart
// Central user identity (name + avatar) for app chrome.
// Loaded once — MainLayout listens to it, screens pass nothing.

import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'user_service.dart';

class UserSessionService extends ChangeNotifier {
  UserSessionService._();
  static final UserSessionService instance = UserSessionService._();

  String _firstName = '';
  String? _avatarUrl;
  bool _loaded = false;

  String get firstName => _firstName;
  String? get avatarUrl => _avatarUrl;
  String? _phone;
  String? _email;
  String? get phone => _phone;
  String? get email => _email;
  bool get isLoaded => _loaded;

  /// Loads only on first call — safe to call from every screen.
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await reload();
  }

  Future<void> reload() async {
    final result = await AuthService.getCurrentUser();
    if (result['success'] == true) {
      final user = result['data']['user'] as Map<String, dynamic>;
      _phone = (user['telephone'] ?? user['phone'])?.toString();
      _email = user['email']?.toString();
      _firstName = (user['first_name'] ?? '') as String;
      _avatarUrl = user['avatar_url'] as String?;
      _loaded = true;
      notifyListeners();
      return;
    }
    // Fallback to cached values
    _firstName = await UserService.getFirstName() ?? '';
    _avatarUrl = await UserService.getAvatarUrl();
    _loaded = true;
    notifyListeners();
  }

  /// Call after avatar upload / profile edit — chrome updates everywhere.
  Future<void> refresh() => reload();

  /// Call on logout.
  void clear() {
    _firstName = '';
    _phone = null;
  _email = null;
    _avatarUrl = null;
    _loaded = false;
    notifyListeners();
  }
}
