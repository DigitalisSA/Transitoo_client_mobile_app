// lib/core/services/user_service.dart
// Updated for the new user schema (phone-first auth).

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class UserService {
  UserService._();

  static const String _userDataKey = 'user_data';

  static Future<void> saveUser(Map<String, dynamic> user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userDataKey, jsonEncode(user));
    final first = user['first_name'] ?? '';
    final last = user['last_name'];
    final displayName = last != null ? '$first $last' : first;
    print('[UserService] Saved: $displayName');
  }

  static Future<Map<String, dynamic>?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userJson = prefs.getString(_userDataKey);
    if (userJson == null) return null;
    try {
      return jsonDecode(userJson) as Map<String, dynamic>;
    } catch (e) {
      print('[UserService] Parse error: $e');
      return null;
    }
  }

  static Future<String?> getFirstName() async => (await getUser())?['first_name'] as String?;
  static Future<String?> getLastName() async => (await getUser())?['last_name'] as String?;
  static Future<String?> getUsername() async => (await getUser())?['username'] as String?;
  static Future<String?> getEmail() async => (await getUser())?['email'] as String?;
  static Future<String?> getPhone() async => (await getUser())?['phone'] as String?;
  static Future<String?> getAvatarUrl() async => (await getUser())?['avatar_url'] as String?;
  static Future<String?> getBio() async => (await getUser())?['bio'] as String?;
  static Future<bool> isVerified() async => (await getUser())?['is_verified'] == 1;

  static Future<String?> getFullName() async {
    final user = await getUser();
    if (user == null) return null;
    final first = user['first_name'] ?? '';
    final last = user['last_name'];
    final full = last != null ? '${first.toString().trim()} ${last.toString().trim()}'.trim() : first.toString().trim();
    return full.isEmpty ? null : full;
  }

  static Future<void> clearUser() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userDataKey);
    print('[UserService] Cleared');
  }
}