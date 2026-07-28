// lib/core/widgets/app_navigation.dart
import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class NavItem {
  final IconData icon;
  final String labelKey; // CHANGED: from String label
  final String routeName;

  const NavItem({
    required this.icon,
    required this.labelKey,
    required this.routeName,
  });
}

class NavItems {
  NavItems._();

  static List<NavItem> all(BuildContext context) {
    final l = AppLocalizations.of(context);
    return [
      NavItem(icon: LucideIcons.home, labelKey: 'navigation.home', routeName: '/home'),
      NavItem(
        icon: LucideIcons.messageCircle,
        labelKey: 'navigation.messages',
        routeName: '/messages',
      ),
      NavItem(icon: LucideIcons.user, labelKey: 'navigation.profile', routeName: '/profile'),
    ];
  }
}

class AppNavigationDrawer extends StatelessWidget {
  final int currentIndex;
  final Function(int index, String routeName) onTap;
  final String? userName;
  final String? greeting;
  final String? avatarUrl;

  const AppNavigationDrawer({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.userName,
    this.greeting,
    this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final navItems = NavItems.all(context);
    final displayName = (userName ?? '').trim().isEmpty ? l.t('home.welcome') : userName!.trim();
    final displayGreeting = (greeting ?? '').trim().isEmpty ? l.t('home.greetingMorning') : greeting!.trim();

    return Drawer(
      width: MediaQuery.of(context).size.width * 0.86,
      backgroundColor: AppColors.surfaceContainerLowest,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppColors.surfaceContainerLowest,
              AppColors.surface,
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _DrawerHeader(
                greeting: displayGreeting,
                userName: displayName,
                avatarUrl: avatarUrl,
                onClose: () => Navigator.of(context).pop(),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
                      child: Text(
                        l.t('navigation.navLabel'),
                        style: AppTypography.labelMd.copyWith(
                          color: AppColors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    ...List.generate(navItems.length, (index) {
                      final item = navItems[index];
                      final isActive = index == currentIndex;

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOut,
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppColors.fleetGreen.withOpacity(0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isActive
                                  ? AppColors.fleetGreen.withOpacity(0.18)
                                  : Colors.transparent,
                            ),
                          ),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: isActive
                                    ? AppColors.fleetGreen.withOpacity(0.16)
                                    : AppColors.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                item.icon,
                                size: 20,
                                color: isActive
                                    ? AppColors.fleetGreen
                                    : AppColors.onSurfaceVariant,
                              ),
                            ),
                            title: Text(
                              l.t(item.labelKey),
                              style: AppTypography.labelLg.copyWith(
                                color: isActive
                                    ? AppColors.deepNavy
                                    : AppColors.onSurface,
                                fontWeight:
                                    isActive ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                            trailing: isActive
                                ? Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppColors.fleetGreen,
                                      shape: BoxShape.circle,
                                    ),
                                  )
                                : null,
                            onTap: () {
                              Navigator.of(context).pop();
                              onTap(index, item.routeName);
                            },
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
              // Padding(
              //   padding: const EdgeInsets.all(16),
              //   child: Container(
              //     width: double.infinity,
              //     padding: const EdgeInsets.all(14),
              //     decoration: BoxDecoration(
              //       color: AppColors.surfaceContainerHigh.withOpacity(0.75),
              //       borderRadius: BorderRadius.circular(18),
              //       border: Border.all(
              //         color: AppColors.outlineVariant.withOpacity(0.25),
              //       ),
              //     ),
              //     child: Row(
              //       children: [
              //         const Icon(
              //           LucideIcons.sparkles,
              //           size: 18,
              //           color: AppColors.fleetGreen,
              //         ),
              //         const SizedBox(width: 10),
              //         Expanded(
              //           child: Text(
              //             l.t('app.tagline'),
              //             style: AppTypography.bodySm.copyWith(
              //               color: AppColors.onSurfaceVariant,
              //             ),
              //           ),
              //         ),
              //       ],
              //     ),
              //   ),
              // ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawerHeader extends StatelessWidget {
  final String greeting;
  final String userName;
  final String? avatarUrl;
  final VoidCallback onClose;

  const _DrawerHeader({
    required this.greeting,
    required this.userName,
    required this.avatarUrl,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final avatarProvider = avatarUrl != null && avatarUrl!.trim().isNotEmpty
        ? NetworkImage(avatarUrl!)
        : const AssetImage('assets/images/default_avatar.webp');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.fleetGreen, AppColors.deepNavy],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(28),
          bottomRight: Radius.circular(28),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.28)),
                  image: DecorationImage(
                    image: avatarProvider as ImageProvider,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      greeting,
                      style: AppTypography.bodySm.copyWith(
                        color: Colors.white.withOpacity(0.85),
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      userName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelLg.copyWith(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ],
          ),
          // const SizedBox(height: 16),
          // Container(
          //   width: double.infinity,
          //   padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          //   decoration: BoxDecoration(
          //     color: Colors.white.withOpacity(0.10),
          //     borderRadius: BorderRadius.circular(16),
          //     border: Border.all(color: Colors.white.withOpacity(0.14)),
          //   ),
          //   child: Row(
          //     children: [
          //       const Icon(
          //         LucideIcons.mapPin,
          //         color: Colors.white,
          //         size: 18,
          //       ),
          //       const SizedBox(width: 10),
          //       Expanded(
          //         child: Text(
          //           l.t('app.clientTag'),
          //           style: AppTypography.labelLg.copyWith(
          //             color: Colors.white,
          //             fontWeight: FontWeight.w700,
          //           ),
          //         ),
          //       ),
          //     ],
          //   ),
          // ),
        ],
      ),
    );
  }
}

class AppSidebarRail extends StatelessWidget {
  final int currentIndex;
  final Function(int index, String routeName) onTap;
  final String? userName;
  final String? greeting;
  final String? avatarUrl;

  const AppSidebarRail({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.userName,
    this.greeting,
    this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final navItems = NavItems.all(context);
    final extended = MediaQuery.of(context).size.width >= 1200;

    return Container(
      width: extended ? 300 : 92,
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        border: Border(
          right: BorderSide(
            color: AppColors.outlineVariant.withOpacity(0.25),
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: _RailHeader(
                extended: extended,
                greeting: greeting,
                userName: userName,
                avatarUrl: avatarUrl,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: NavigationRail(
                selectedIndex: currentIndex,
                extended: extended,
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.selected,
                backgroundColor: Colors.transparent,
                useIndicator: true,
                indicatorColor: AppColors.fleetGreen.withOpacity(0.12),
                selectedIconTheme: const IconThemeData(
                  color: AppColors.fleetGreen,
                ),
                selectedLabelTextStyle: AppTypography.labelMd.copyWith(
                  color: AppColors.deepNavy,
                  fontWeight: FontWeight.w700,
                ),
                unselectedIconTheme: IconThemeData(
                  color: AppColors.onSurfaceVariant.withOpacity(0.85),
                ),
                unselectedLabelTextStyle: AppTypography.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
                destinations: navItems.map((item) {
                  return NavigationRailDestination(
                    icon: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(item.icon, size: 20),
                    ),
                    selectedIcon: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.fleetGreen.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(item.icon, size: 20),
                    ),
                    label: Text(l.t(item.labelKey)),
                  );
                }).toList(),
                onDestinationSelected: (index) {
                  final item = navItems[index];
                  onTap(index, item.routeName);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainerHigh.withOpacity(0.7),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.outlineVariant.withOpacity(0.22),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.zap,
                      size: 18,
                      color: AppColors.fleetGreen,
                    ),
                    if (extended) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l.t('navigation.quickAccess'),
                          style: AppTypography.bodySm.copyWith(
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailHeader extends StatelessWidget {
  final bool extended;
  final String? userName;
  final String? greeting;
  final String? avatarUrl;

  const _RailHeader({
    required this.extended,
    required this.userName,
    required this.greeting,
    required this.avatarUrl,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final avatarProvider = avatarUrl != null && avatarUrl!.trim().isNotEmpty
        ? NetworkImage(avatarUrl!)
        : const AssetImage('assets/images/default_avatar.webp');

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.fleetGreen, AppColors.deepNavy],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          CircleAvatar(
            radius: extended ? 28 : 24,
            backgroundImage: avatarProvider as ImageProvider,
          ),
          const SizedBox(height: 12),
          if (extended) ...[
            Text(
              (greeting ?? l.t('home.greetingMorning')).trim(),
              textAlign: TextAlign.center,
              style: AppTypography.bodySm.copyWith(
                color: Colors.white.withOpacity(0.85),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              (userName ?? l.t('home.welcome')).trim(),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.labelLg.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l.t('navigation.navLabel'),
              style: AppTypography.bodySm.copyWith(
                color: Colors.white.withOpacity(0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }
}