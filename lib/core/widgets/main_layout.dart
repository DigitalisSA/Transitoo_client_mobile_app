// lib/core/widgets/main_layout.dart
import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'app_navigation.dart';

class MainLayout extends StatelessWidget {
  final Widget body;
  final int currentNavIndex;
  final Color? backgroundColor;
  final Function(int index, String routeName)? onNavTap;

  final String? drawerUserName;
  final String? drawerGreeting;
  final String? avatarUrl;

  final bool showTopBar;
  final String? title;
  final List<Widget> actions;
  final VoidCallback? onAvatarTap;
  final bool showTopBarAvatar; // ← ADDED

  const MainLayout({
    super.key,
    required this.body,
    required this.currentNavIndex,
    this.backgroundColor,
    this.onNavTap,
    this.drawerUserName,
    this.drawerGreeting,
    this.avatarUrl,
    this.showTopBar = true,
    this.title,
    this.actions = const [],
    this.onAvatarTap,
    this.showTopBarAvatar = true, // ← ADDED
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isWide = MediaQuery.of(context).size.width >= 900;

    if (isWide) {
      return Scaffold(
        backgroundColor: backgroundColor,
        body: Row(
          children: [
            AppSidebarRail(
              currentIndex: currentNavIndex,
              onTap: (index, routeName) => _handleTap(context, index, routeName),
              userName: drawerUserName,
              greeting: drawerGreeting,
              avatarUrl: avatarUrl,
            ),
            Expanded(
              child: Column(
                children: [
                  if (showTopBar) _buildTopBar(context, isWide: true),
                  Expanded(child: body),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: showTopBar ? _buildTopBar(context, isWide: false) : null,
      drawer: showTopBar
          ? AppNavigationDrawer(
              currentIndex: currentNavIndex,
              onTap: (index, routeName) => _handleTap(context, index, routeName),
              userName: drawerUserName,
              greeting: drawerGreeting,
              avatarUrl: avatarUrl,
            )
          : null,
      body: body,
    );
  }

  void _handleTap(BuildContext context, int index, String routeName) {
    if (index == currentNavIndex) return;

    if (onNavTap != null) {
      onNavTap!(index, routeName);
    } else {
      debugPrint('[MainLayout] Nav tap: $routeName');
    }
  }

  PreferredSizeWidget _buildTopBar(BuildContext context, {required bool isWide}) {
    final l = AppLocalizations.of(context);
    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: AppColors.surfaceContainerLowest.withOpacity(0.96),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      toolbarHeight: 70,
      titleSpacing: 16,
      leading: isWide
          ? null
          : Builder(
              builder: (drawerContext) => IconButton(
                onPressed: () => Scaffold.of(drawerContext).openDrawer(),
                icon: const Icon(LucideIcons.menu),
                color: AppColors.onSurface,
                tooltip: l.t('home.menu'),
              ),
            ),
      title: Text(
        title ?? l.t('app.name'),
        style: AppTypography.labelLg.copyWith(
          fontWeight: FontWeight.w700,
          color: AppColors.onSurface,
        ),
      ),
      actions: [
        ...actions,
        if (avatarUrl != null && showTopBarAvatar) // ← CHANGED
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _TopBarAvatar(
              avatarUrl: avatarUrl!,
              onTap: onAvatarTap,
            ),
          ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(
          height: 1,
          thickness: 1,
          color: AppColors.outlineVariant.withOpacity(0.22),
        ),
      ),
    );
  }
}

class _TopBarAvatar extends StatelessWidget {
  final String avatarUrl;
  final VoidCallback? onTap;

  const _TopBarAvatar({
    required this.avatarUrl,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final imageProvider = avatarUrl.trim().isNotEmpty
        ? NetworkImage(avatarUrl)
        : const AssetImage('assets/images/default_avatar.webp');

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.outlineVariant.withOpacity(0.35),
            width: 1.2,
          ),
        ),
        child: ClipOval(
          child: Image(
            image: imageProvider as ImageProvider,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Image.asset(
              'assets/images/default_avatar.webp',
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}