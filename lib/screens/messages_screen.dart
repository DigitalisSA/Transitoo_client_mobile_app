// lib/screens/messages_screen.dart
// Notification history screen — shows order acceptance and other alerts

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/services/auth_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/user_service.dart';
import '../core/localization/app_localizations.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/main_layout.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'rental/rental_catalogue_screen.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final NotificationService _notificationService = NotificationService.instance;
  late StreamSubscription _historySubscription;
  List<Map<String, dynamic>> _notifications = [];
  bool _isLoading = true;

  // ── User data for drawer ──
  String _userFirstName = '';
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _loadUserData();

    _historySubscription = _notificationService.historyStream.listen((history) {
      if (!mounted) return;
      setState(() {
        _notifications = history;
        _isLoading = false;
      });
    });

    // Initial load
    setState(() {
      _notifications = _notificationService.notificationHistory;
      _isLoading = false;
    });
  }

  Future<void> _loadUserData() async {
    final result = await AuthService.getCurrentUser();
    if (result['success'] == true && mounted) {
      final user = result['data']['user'] as Map<String, dynamic>;
      setState(() {
        _userFirstName = user['first_name'] ?? '';
        _avatarUrl = user['avatar_url'];
      });
      return;
    }

    final firstName = await UserService.getFirstName();
    final avatar = await UserService.getAvatarUrl();
    if (mounted) {
      setState(() {
        _userFirstName = firstName ?? '';
        _avatarUrl = avatar;
      });
    }
  }

  String _getGreeting(AppLocalizations l) {
    final hour = DateTime.now().hour;
    if (hour < 12) return l.t('home.greetingMorning');
    if (hour < 17) return l.t('home.greetingAfternoon');
    return l.t('home.greetingEvening');
  }

  @override
  void dispose() {
    _historySubscription.cancel();
    super.dispose();
  }

  // ── Actions ──

  void _markAllAsRead() {
    HapticFeedback.lightImpact();
    _notificationService.markAllAsRead();
  }

  void _clearAll() {
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text('Clear all?', style: AppTypography.headlineMd),
            content: Text(
              'This will remove all notifications from your history.',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Cancel', style: AppTypography.labelMd),
              ),
              TextButton(
                onPressed: () {
                  // Clear history
                  Navigator.pop(ctx);
                },
                child: Text(
                  'Clear',
                  style: AppTypography.labelMd.copyWith(color: AppColors.error),
                ),
              ),
            ],
          ),
    );
  }

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final unreadCount = _notifications.where((n) => n['read'] != true).length;

    return MainLayout(
      backgroundColor: AppColors.background,
      // ── FIX: Pass user data so the drawer/sidebar avatar renders ──
      drawerUserName:
          _userFirstName.isEmpty ? l.t('home.welcome') : _userFirstName,
      drawerGreeting: _getGreeting(l),
      avatarUrl: _avatarUrl,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // Header
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Notifications',
                            style: AppTypography.headlineLgMobile.copyWith(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            unreadCount > 0
                                ? '$unreadCount unread'
                                : 'All caught up',
                            style: AppTypography.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_notifications.isNotEmpty) ...[
                      IconButton(
                        onPressed: _markAllAsRead,
                        icon: const Icon(
                          LucideIcons.check_check,
                          size: 20,
                          color: AppColors.fleetGreen,
                        ),
                        tooltip: 'Mark all as read',
                      ),
                      IconButton(
                        onPressed: _clearAll,
                        icon: const Icon(
                          LucideIcons.trash,
                          size: 20,
                          color: AppColors.error,
                        ),
                        tooltip: 'Clear all',
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Content
            if (_isLoading)
              const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_notifications.isEmpty)
              SliverFillRemaining(child: _buildEmptyState())
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final notification = _notifications[index];
                    return _buildNotificationCard(notification);
                  }, childCount: _notifications.length),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.surfaceContainerHigh,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              LucideIcons.bell_off,
              size: 32,
              color: AppColors.outline,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'No notifications yet',
            style: AppTypography.headlineMd.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'When a driver accepts your request,\nyou\'ll see it here.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySm.copyWith(
              color: AppColors.outline,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationCard(Map<String, dynamic> notification) {
    final isRead = notification['read'] == true;
    final type = notification['type']?.toString() ?? 'general';
    final title = notification['title']?.toString() ?? 'Notification';
    final message = notification['message']?.toString() ?? '';
    final timestamp = _formatTimestamp(notification['receivedAt']);

    IconData icon = LucideIcons.bell;
    Color iconColor = AppColors.fleetGreen;

    switch (type) {
      case 'order_accepted':
        icon = LucideIcons.circle_check;
        iconColor = AppColors.fleetGreen;
        break;
      case 'order_cancelled':
        icon = LucideIcons.circle;
        iconColor = AppColors.error;
        break;
      case 'driver_arrived':
        icon = LucideIcons.map_pin;
        iconColor = AppColors.deepNavy;
        break;
    }

    return Dismissible(
      key: ValueKey(notification['id'] ?? notification.hashCode),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: AppColors.error.withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(LucideIcons.trash, color: AppColors.error),
      ),
      onDismissed: (_) {
        // Remove from list
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color:
              isRead
                  ? AppColors.surfaceContainerLowest
                  : AppColors.fleetGreen.withOpacity(0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color:
                isRead
                    ? AppColors.outlineVariant.withOpacity(0.3)
                    : AppColors.fleetGreen.withOpacity(0.2),
            width: isRead ? 1 : 1.5,
          ),
        ),
        child: InkWell(
          onTap: () {
            if (!isRead) {
              _notificationService.markAsRead(notification['id']);
            }
          },
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isRead)
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(top: 6, right: 12),
                    decoration: BoxDecoration(
                      color: AppColors.fleetGreen,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  const SizedBox(width: 20),

                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconColor.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: iconColor),
                ),
                const SizedBox(width: 14),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.labelLg.copyWith(
                          fontWeight:
                              isRead ? FontWeight.w500 : FontWeight.w700,
                          color: AppColors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message,
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                          height: 1.4,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        timestamp,
                        style: AppTypography.labelMd.copyWith(
                          fontSize: 11,
                          color: AppColors.outline,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatTimestamp(dynamic timestamp) {
    if (timestamp == null) return '';
    try {
      final dt = DateTime.parse(timestamp.toString());
      final now = DateTime.now();
      final diff = now.difference(dt);

      if (diff.inMinutes < 1) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 7) return '${diff.inDays}d ago';
      return '${dt.day}/${dt.month}/${dt.year}';
    } catch (_) {
      return '';
    }
  }
}
