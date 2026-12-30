// lib/screens/account_blocked_screen.dart
// Full-screen gate shown when the account or device is blocked.
// Persisted across restarts; only a live "allowed" response clears it.
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/localization/app_localizations.dart';
import '../core/navigation/app_router.dart';
import '../core/services/access_control_service.dart';
import '../core/services/auth_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import 'splash_screen.dart';
import 'phone_number_screen.dart';

class AccountBlockedScreen extends StatefulWidget {
  const AccountBlockedScreen({super.key});
  @override
  State<AccountBlockedScreen> createState() => _AccountBlockedScreenState();
}

class _AccountBlockedScreenState extends State<AccountBlockedScreen> {
  bool _checking = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _verify());
  }

  Future<void> _verify() async {
    if (_checking) return;
    setState(() { _checking = true; _offline = false; });
    final verdict = await AccessControlService.instance.verifyNow();
    if (!mounted) return;
    setState(() => _checking = false);
    switch (verdict) {
      case AccessVerdict.allowed:
        AccessControlService.instance.screenClosed();
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const SplashScreen()),
          (route) => false,
        );
        break;
      case AccessVerdict.unreachable:
        setState(() => _offline = true);
        break;
      case AccessVerdict.blocked:
        break;
    }
  }

  Future<void> _contactSupport() async {
    final uri = Uri.parse('mailto:support@digitalissa.com?subject=Transitoo%20account%20suspension');
    try { await launchUrl(uri); } catch (_) {}
  }

  Future<void> _signOut() async {
    await AccessControlService.instance.clearLocal();
    AccessControlService.instance.screenClosed();
    await AuthService.logout();
    AppRouter.reset();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const PhoneNumberScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final reason = AccessControlService.instance.blockReason;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
            child: Column(
              children: [
                Container(
                  width: 96, height: 96,
                  decoration: BoxDecoration(
                    color: AppColors.error.withOpacity(0.1),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: AppColors.error.withOpacity(0.25), width: 2),
                  ),
                  child: const Icon(LucideIcons.shield,
                      size: 44, color: AppColors.error),
                ),
                const SizedBox(height: 22),
                Text(l.t('blocked.title'),
                    textAlign: TextAlign.center,
                    style: AppTypography.headlineLg.copyWith(fontSize: 24)),
                const SizedBox(height: 10),
                Text(
                  l.t('blocked.message'),
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyMd.copyWith(
                    color: AppColors.onSurfaceVariant, height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: AppColors.outlineVariant.withOpacity(0.4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.t('blocked.reason'),
                          style: AppTypography.labelMd.copyWith(
                              color: AppColors.outline)),
                      const SizedBox(height: 4),
                      Text(
                        (reason != null && reason.trim().isNotEmpty)
                            ? reason
                            : l.t('blocked.noReason'),
                        style: AppTypography.bodyMd.copyWith(
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                if (_offline) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(LucideIcons.wifi,
                          size: 14, color: AppColors.navOrange),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(l.t('blocked.offline'),
                            style: AppTypography.bodySm.copyWith(
                                color: AppColors.navOrange)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 28),
                GestureDetector(
                  onTap: _checking ? null : _verify,
                  child: Container(
                    width: double.infinity,
                    height: 54,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [AppColors.fleetGreen, AppColors.secondary],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.fleetGreen.withOpacity(0.3),
                          blurRadius: 16, offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Center(
                      child: _checking
                          ? const SizedBox(
                              width: 22, height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.5, color: Colors.white),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(LucideIcons.rotate_cw,
                                    color: Colors.white, size: 18),
                                const SizedBox(width: 8),
                                Text(l.t('blocked.checkAgain'),
                                    style: AppTypography.labelLg.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700)),
                              ],
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: _contactSupport,
                  child: Container(
                    width: double.infinity,
                    height: 50,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: AppColors.outlineVariant.withOpacity(0.5)),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(LucideIcons.mail,
                              size: 16, color: AppColors.deepNavy),
                          const SizedBox(width: 8),
                          Text(l.t('blocked.support'),
                              style: AppTypography.labelLg.copyWith(
                                  color: AppColors.deepNavy)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _signOut,
                  icon: const Icon(LucideIcons.log_out,
                      size: 16, color: AppColors.error),
                  label: Text(l.t('blocked.signOut'),
                      style: AppTypography.labelMd.copyWith(
                          color: AppColors.error,
                          fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}