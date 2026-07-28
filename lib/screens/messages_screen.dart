// lib/screens/messages_screen.dart
// Notification history screen — shows order acceptance and other alerts

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../core/services/notification_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/main_layout.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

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

  @override
  void initState() {
    super.initState();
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

  @override
  void dispose() {
    _historySubscription.cancel();
    super.dispose();
  }

  // ── Navigation ──

  void _handleNavTap(BuildContext context, int index, String routeName) {
    if (index == 1) return; // Already on messages

    Widget? targetScreen;
    switch (routeName) {
      case '/home':
        targetScreen = const HomeScreen();
        break;
      case '/profile':
        targetScreen = const ProfileScreen();
        break;
    }

    if (targetScreen != null) {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          pageBuilder: (_, animation, __) => targetScreen!,
          transitionsBuilder: (_, animation, __, child) {
            return FadeTransition(opacity: animation, child: child);
          },
          transitionDuration: const Duration(milliseconds: 200),
        ),
      );
    }
  }

  // ── Actions ──

  void _markAllAsRead() {
    HapticFeedback.lightImpact();
    _notificationService.markAllAsRead();
  }

  void _clearAll() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Clear all?', style: AppTypography.headlineMd),
        content: Text(
          'This will remove all notifications from your history.',
          style: AppTypography.bodySm.copyWith(color: AppColors.onSurfaceVariant),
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
    final unreadCount = _notifications.where((n) => n['read'] != true).length;

    return MainLayout(
      currentNavIndex: 1,
      backgroundColor: AppColors.background,
      onNavTap: (index, route) => _handleNavTap(context, index, route),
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
                          LucideIcons.checkCheck,
                          size: 20,
                          color: AppColors.fleetGreen,
                        ),
                        tooltip: 'Mark all as read',
                      ),
                      IconButton(
                        onPressed: _clearAll,
                        icon: const Icon(
                          LucideIcons.trash2,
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
              SliverFillRemaining(
                child: _buildEmptyState(),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final notification = _notifications[index];
                      return _buildNotificationCard(notification);
                    },
                    childCount: _notifications.length,
                  ),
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
              LucideIcons.bellOff,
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
    
    // Icon based on type
    IconData icon = LucideIcons.bell;
    Color iconColor = AppColors.fleetGreen;
    
    switch (type) {
      case 'order_accepted':
        icon = LucideIcons.checkCircle2;
        iconColor = AppColors.fleetGreen;
        break;
      case 'order_cancelled':
        icon = LucideIcons.xCircle;
        iconColor = AppColors.error;
        break;
      case 'driver_arrived':
        icon = LucideIcons.mapPin;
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
        child: const Icon(LucideIcons.trash2, color: AppColors.error),
      ),
      onDismissed: (_) {
        // Remove from list
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: isRead 
              ? AppColors.surfaceContainerLowest 
              : AppColors.fleetGreen.withOpacity(0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isRead 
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
            // Navigate to order detail if applicable
          },
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Status indicator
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
                
                // Icon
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
                
                // Content
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.labelLg.copyWith(
                          fontWeight: isRead ? FontWeight.w500 : FontWeight.w700,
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