// lib/core/widgets/main_layout.dart
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../localization/app_localizations.dart';
import '../navigation/app_router.dart';
import '../services/user_session_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'app_navigation.dart';

class MainLayout extends StatefulWidget {
  final Widget body;
  final String? currentRoute;
  final Function(int index, String routeName)? onNavTap;
  final Color? backgroundColor;

  // Optional overrides — normally leave all three null and the
  // UserSessionService values are used automatically.
  final String? drawerUserName;
  final String? drawerGreeting;
  final String? avatarUrl;

  final bool showTopBar;
  final String? title;
  final List<Widget> actions;
  final VoidCallback? onAvatarTap;
  final bool showTopBarAvatar;

  const MainLayout({
    super.key,
    required this.body,
    this.currentRoute,
    this.onNavTap,
    this.backgroundColor,
    this.drawerUserName,
    this.drawerGreeting,
    this.avatarUrl,
    this.showTopBar = true,
    this.title,
    this.actions = const [],
    this.onAvatarTap,
    this.showTopBarAvatar = true,
  });

  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> {
  @override
  void initState() {
    super.initState();
    UserSessionService.instance.ensureLoaded(); // fires once app-wide
  }

  String _greeting(AppLocalizations l) {
    final hour = DateTime.now().hour;
    if (hour < 12) return l.t('home.greetingMorning');
    if (hour < 17) return l.t('home.greetingAfternoon');
    return l.t('home.greetingEvening');
  }

  int get _activeIndex {
    final route = widget.currentRoute ?? AppRouter.currentRoute;
    final i = NavItems.indexForRoute(route);
    return i == -1 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: UserSessionService.instance,
      builder: (context, _) {
        final l = AppLocalizations.of(context);
        final session = UserSessionService.instance;

        // Screen override wins; otherwise session data; else fallbacks.
        final userName = widget.drawerUserName ??
            (session.firstName.isEmpty ? l.t('home.welcome') : session.firstName);
        final greeting = widget.drawerGreeting ?? _greeting(l);
        final avatarUrl = widget.avatarUrl ?? session.avatarUrl;

        final isWide = MediaQuery.of(context).size.width >= 900;

        if (isWide) {
          return Scaffold(
            backgroundColor: widget.backgroundColor,
            body: Row(
              children: [
                AppSidebarRail(
                  currentIndex: _activeIndex,
                  onTap: (i, r) => _handleTap(context, i, r),
                  userName: userName,
                  greeting: greeting,
                  avatarUrl: avatarUrl,
                ),
                Expanded(
                  child: Column(
                    children: [
                      if (widget.showTopBar) _buildTopBar(context, avatarUrl, isWide: true),
                      Expanded(child: widget.body),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Scaffold(
          backgroundColor: widget.backgroundColor,
          appBar: widget.showTopBar ? _buildTopBar(context, avatarUrl, isWide: false) : null,
          drawer: widget.showTopBar
              ? AppNavigationDrawer(
                  currentIndex: _activeIndex,
                  onTap: (i, r) => _handleTap(context, i, r),
                  userName: userName,
                  greeting: greeting,
                  avatarUrl: avatarUrl,
                )
              : null,
          body: widget.body,
        );
      },
    );
  }

  void _handleTap(BuildContext context, int index, String routeName) {
    if (widget.onNavTap != null) {
      widget.onNavTap!(index, routeName);
      return;
    }
    AppRouter.goToTab(context, routeName);
  }

  /// NEW: returns true when the top-right avatar should be HIDDEN.
  /// The user asked to remove the avatar from the Home, Messages,
  /// and Rental screens only — the Profile screen (and any other
  /// route that explicitly sets showTopBarAvatar: true) is unaffected.
  /// Centralizing this check here means no screen file needs to change,
  /// so there is zero risk of breaking the screens.
  bool _isAvatarHiddenForCurrentRoute() {
    final route = widget.currentRoute ?? AppRouter.currentRoute;
    return route == AppRoutes.home ||
        route == AppRoutes.messages ||
        route == AppRoutes.rental;
  }

  PreferredSizeWidget _buildTopBar(
    BuildContext context,
    String? avatarUrl, {
    required bool isWide,
  }) {
    final l = AppLocalizations.of(context);
    final avatarTap =
        widget.onAvatarTap ?? () => AppRouter.goToTab(context, AppRoutes.profile);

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
        widget.title ?? l.t('app.name'),
        style: AppTypography.labelLg.copyWith(
          fontWeight: FontWeight.w700,
          color: AppColors.onSurface,
        ),
      ),
      actions: [
        ...widget.actions,
        // NEW: avatar is hidden on Home, Messages, Rental screens
        // (see _isAvatarHiddenForCurrentRoute). It still appears on
        // Profile and any other screen that explicitly opts in via
        // showTopBarAvatar: true AND is not in the hide list.
        if (widget.showTopBarAvatar && !_isAvatarHiddenForCurrentRoute())
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GestureDetector(
              onTap: avatarTap,
              child: Container(
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.outlineVariant.withOpacity(0.35),
                    width: 1.2,
                  ),
                ),
                child: NavAvatar(size: 37, avatarUrl: avatarUrl),
              ),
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