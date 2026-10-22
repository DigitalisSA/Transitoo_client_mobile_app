// lib/core/widgets/bottom_nav_bar.dart
// Redesigned bottom navigation: pill-shaped active state, Lucide icons.
// Matches the screenshot: green rounded pill for active, icon+label inside.

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Navigation item definition
class NavItem {
  final IconData icon;
  final String label;
  final String routeName;

  const NavItem({
    required this.icon,
    required this.label,
    required this.routeName,
  });
}

/// Centralized nav items for all screens
class NavItems {
  NavItems._();

  static const List<NavItem> all = [
    NavItem(icon: LucideIcons.house, label: 'Home', routeName: '/home'),
    // Note: LucideIcons.route may not exist in flutter package; map is the closest semantic match
    NavItem(icon: LucideIcons.search, label: 'Search', routeName: '/search'),
    NavItem(icon: LucideIcons.clipboard_list, label: 'Book', routeName: '/bookings'),
    NavItem(icon: LucideIcons.message_circle, label: 'Messages', routeName: '/messages'),
    NavItem(icon: LucideIcons.user, label: 'Profile', routeName: '/profile'),
  ];
}

class BottomNavBar extends StatelessWidget {
  final int currentIndex;
  final Function(int index, String routeName) onTap;

  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        border: Border(
          top: BorderSide(
            color: AppColors.outlineVariant.withOpacity(0.3),
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: List.generate(NavItems.all.length, (index) {
            final item = NavItems.all[index];
            final isActive = index == currentIndex;

            return GestureDetector(
              onTap: () => onTap(index, item.routeName),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                padding: isActive
                    ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
                    : const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: BoxDecoration(
                  color: isActive
                      ? AppColors.fleetGreen.withOpacity(0.9)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.icon,
                      color: isActive ? Colors.white : AppColors.onSurfaceVariant,
                      size: isActive ? 22 : 20,
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeInOut,
                      child: isActive
                          ? Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                item.label,
                                style: AppTypography.labelMd.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}