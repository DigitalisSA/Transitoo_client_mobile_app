// lib/screens/app_update_screen.dart
// Update UI: optional bottom sheet + mandatory full-screen wall.
// NEW: pre-flight blocked state — signature / package / version / parse
// guidance with real recovery actions (download page, re-download,
// check again) instead of a doomed "Install" button.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/app_update_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';

String _mb(int bytes) => AppUpdateService.formatBytes(bytes);

// ═══ OPTIONAL SHEET ═══
class UpdateSheet extends StatelessWidget {
  const UpdateSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomInset = math.max(mq.viewInsets.bottom, mq.viewPadding.bottom);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(
        bottom: bottomInset + 24,
        left: 20,
        right: 20,
        top: 14,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            const UpdatePanel(mandatory: false),
          ],
        ),
      ),
    );
  }
}

// ═══ MANDATORY WALL ═══
class ForceUpdateScreen extends StatelessWidget {
  const ForceUpdateScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
            child: Column(
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppColors.fleetGreen, AppColors.deepNavy],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.fleetGreen.withOpacity(0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: const Icon(LucideIcons.refresh_cw,
                      color: Colors.white, size: 36),
                ),
                const SizedBox(height: 20),
                Text(
                  l.t('update.mandatoryTitle'),
                  textAlign: TextAlign.center,
                  style: AppTypography.headlineLg.copyWith(fontSize: 24),
                ),
                const SizedBox(height: 8),
                Text(
                  l.t('update.mandatorySubtitle'),
                  textAlign: TextAlign.center,
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 24),
                const UpdatePanel(mandatory: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═══ SHARED PANEL ═══
class UpdatePanel extends StatefulWidget {
  final bool mandatory;
  const UpdatePanel({super.key, required this.mandatory});

  @override
  State<UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends State<UpdatePanel> with WidgetsBindingObserver {
  bool _waitingPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingPermission) {
      _tryInstall();
    }
  }

  Future<void> _tryInstall() async {
    final svc = AppUpdateService.instance;
    final can = await svc.ensureInstallPermission();
    if (!mounted) return;
    if (!can) {
      setState(() => _waitingPermission = true);
      return;
    }
    setState(() => _waitingPermission = false);
    await svc.install();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AnimatedBuilder(
      animation: AppUpdateService.instance,
      builder: (context, _) {
        final svc = AppUpdateService.instance;
        final info = svc.info;
        if (info == null) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.mandatory) ...[
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.fleetGreen.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(LucideIcons.refresh_cw,
                        color: AppColors.fleetGreen, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l.t('update.title'),
                      style:
                          AppTypography.headlineMd.copyWith(fontSize: 20),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                l.t('update.subtitle', {'appName': l.t('app.name')}),
                style: AppTypography.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Row(
              children: [
                _chip('${l.t('update.current')}: v${svc.currentVersion}',
                    AppColors.outline),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(LucideIcons.arrow_right,
                      size: 14, color: AppColors.outline),
                ),
                _chip('${l.t('update.latest')}: v${info.versionName}',
                    AppColors.fleetGreen),
              ],
            ),
            if (info.releaseNotes.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.outlineVariant.withOpacity(0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.t('update.whatsNew'),
                        style:
                            AppTypography.labelLg.copyWith(fontSize: 13)),
                    const SizedBox(height: 6),
                    Text(
                      info.releaseNotes,
                      style: AppTypography.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            _buildAction(context, l, svc, info),
          ],
        );
      },
    );
  }

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: AppTypography.labelMd.copyWith(
                color: color, fontWeight: FontWeight.w700)),
      );

  Widget _buildAction(BuildContext context, AppLocalizations l,
      AppUpdateService svc, UpdateInfo info) {
    switch (svc.status) {
      case UpdateStatus.downloading:
        final pct = (svc.progress * 100).toStringAsFixed(0);
        final eta = svc.etaText;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: svc.totalBytes > 0 ? svc.progress : null,
                minHeight: 10,
                backgroundColor: AppColors.surfaceContainerHigh,
                valueColor:
                    const AlwaysStoppedAnimation<Color>(AppColors.fleetGreen),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    svc.totalBytes > 0
                        ? '$pct%  ·  ${_mb(svc.receivedBytes)} / ${_mb(svc.totalBytes)}'
                        : _mb(svc.receivedBytes),
                    style: AppTypography.labelMd.copyWith(
                      color: AppColors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!widget.mandatory)
                  TextButton(
                    onPressed: svc.pauseDownload,
                    child: Text(l.t('update.pause'),
                        style: AppTypography.labelMd
                            .copyWith(color: AppColors.error)),
                  ),
              ],
            ),
            if (svc.speedBps > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  eta != null
                      ? '${AppUpdateService.formatBytes(svc.speedBps)}/s  ·  '
                          '${l.t('update.etaLeft', {'time': eta})}'
                      : '${AppUpdateService.formatBytes(svc.speedBps)}/s',
                  style: AppTypography.labelMd.copyWith(
                    fontSize: 11,
                    color: AppColors.outline,
                  ),
                ),
              ),
          ],
        );

      case UpdateStatus.readyToInstall:
      case UpdateStatus.installing:
        // NEW — pre-flight refused the installer: show recovery guidance.
        if (svc.isInstallBlocked) {
          return _buildInstallBlocked(context, l, svc);
        }
        return Column(
          children: [
            if (_waitingPermission) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.navOrange.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: AppColors.navOrange.withOpacity(0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(LucideIcons.info,
                        size: 16, color: AppColors.navOrange),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(l.t('update.allowHint'),
                          style: AppTypography.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant,
                              height: 1.4)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (svc.installError != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: AppColors.error.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(LucideIcons.circle_alert,
                        size: 16, color: AppColors.error),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(svc.installError!,
                          style: AppTypography.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            _primaryButton(
              label: svc.status == UpdateStatus.installing
                  ? l.t('update.preparing')
                  : _waitingPermission
                      ? l.t('update.allowButton')
                      : l.t('update.install'),
              icon: LucideIcons.check,
              loading: svc.status == UpdateStatus.installing,
              onTap: _tryInstall,
            ),
          ],
        );

      case UpdateStatus.error:
        final offline = svc.errorKind == UpdateErrorKind.offline;
        return Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (offline ? AppColors.navOrange : AppColors.error)
                    .withOpacity(0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: (offline ? AppColors.navOrange : AppColors.error)
                        .withOpacity(0.3)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    offline
                        ? LucideIcons.wifi_off
                        : LucideIcons.circle_alert,
                    size: 16,
                    color: offline ? AppColors.navOrange : AppColors.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      svc.error ?? l.t('update.failed'),
                      style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            if (svc.receivedBytes > 0 && svc.totalBytes > 0) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: svc.progress,
                  minHeight: 8,
                  backgroundColor: AppColors.surfaceContainerHigh,
                  valueColor: AlwaysStoppedAnimation<Color>(
                      AppColors.fleetGreen.withOpacity(0.6)),
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  l.t('update.savedProgress', {
                    'done': _mb(svc.receivedBytes),
                    'total': _mb(svc.totalBytes),
                  }),
                  style: AppTypography.labelMd
                      .copyWith(fontSize: 11, color: AppColors.outline),
                ),
              ),
            ],
            const SizedBox(height: 12),
            _primaryButton(
              label: svc.receivedBytes > 0
                  ? l.t('update.resume')
                  : l.t('common.retry'),
              icon: LucideIcons.rotate_cw,
              onTap: svc.startDownload,
            ),
            if (!widget.mandatory) ...[
              const SizedBox(height: 8),
              _laterButton(context, l, svc),
            ],
          ],
        );

      case UpdateStatus.checking:
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: AppColors.fleetGreen),
            ),
          ),
        );

      default:
        final resumable = svc.receivedBytes > 0;
        return Column(
          children: [
            if (resumable && svc.totalBytes > 0) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: svc.progress,
                  minHeight: 8,
                  backgroundColor: AppColors.surfaceContainerHigh,
                  valueColor: AlwaysStoppedAnimation<Color>(
                      AppColors.fleetGreen.withOpacity(0.6)),
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  l.t('update.savedProgress', {
                    'done': _mb(svc.receivedBytes),
                    'total': _mb(svc.totalBytes),
                  }),
                  style: AppTypography.labelMd
                      .copyWith(fontSize: 11, color: AppColors.outline),
                ),
              ),
              const SizedBox(height: 12),
            ],
            _primaryButton(
              label: resumable
                  ? l.t('update.resume')
                  : (info.apkSize != null && info.apkSize! > 0
                      ? '${l.t('update.updateNow')}  ·  ${_mb(info.apkSize!)}'
                      : l.t('update.updateNow')),
              icon: resumable ? LucideIcons.play : LucideIcons.download,
              onTap: svc.startDownload,
            ),
            if (!widget.mandatory) ...[
              const SizedBox(height: 8),
              _laterButton(context, l, svc),
            ],
          ],
        );
    }
  }

  // NEW — pre-flight blocked: explain WHY and give a real way out.
  Widget _buildInstallBlocked(
      BuildContext context, AppLocalizations l, AppUpdateService svc) {
    final isParse = svc.installBlock == UpdateInstallBlock.parse;
    final isSignature = svc.installBlock == UpdateInstallBlock.signature;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.navOrange.withOpacity(0.07),
            borderRadius: BorderRadius.circular(14),
            border:
                Border.all(color: AppColors.navOrange.withOpacity(0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isSignature
                    ? LucideIcons.shield_alert
                    : LucideIcons.circle_alert,
                size: 18,
                color: AppColors.navOrange,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  svc.installError ?? l.t('update.installFailed'),
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurface,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _primaryButton(
          label: isParse
              ? l.t('update.redownload')
              : l.t('update.openDownloadPage'),
          icon: isParse ? LucideIcons.rotate_cw : LucideIcons.external_link,
          onTap: isParse ? svc.redownload : svc.openDownloadPage,
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          height: 44,
          child: TextButton(
            onPressed: () => svc.checkNow(force: true),
            child: Text(
              l.t('update.checkAgain'),
              style: AppTypography.labelMd.copyWith(
                color: AppColors.fleetGreen,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (!widget.mandatory) _laterButton(context, l, svc),
      ],
    );
  }

  Widget _laterButton(
      BuildContext context, AppLocalizations l, AppUpdateService svc) {
    return SizedBox(
      width: double.infinity,
      height: 46,
      child: TextButton(
        onPressed: () async {
          await svc.dismiss();
          if (context.mounted) Navigator.of(context).pop();
        },
        child: Text(l.t('update.later'),
            style: AppTypography.labelLg
                .copyWith(color: AppColors.onSurfaceVariant)),
      ),
    );
  }

  Widget _primaryButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool loading = false,
  }) {
    return GestureDetector(
      onTap: loading ? null : onTap,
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
              color: AppColors.fleetGreen.withOpacity(0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Center(
          child: loading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Colors.white),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.labelLg.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15)),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}