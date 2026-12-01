import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../data/services/sync_service.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../widgets/progress/kith_success_toast.dart';
import 'cloud_sync_sheet.dart';

class CloudSettingsView extends StatelessWidget {
  const CloudSettingsView({super.key});

  String _formatLastSync(DateTime? time, AppLocalizations l10n) {
    if (time == null) return l10n.cloudSyncNever;
    final now = DateTime.now();
    final diff = now.difference(time);

    if (diff.inSeconds < 60) return l10n.cloudSyncJustNow;
    if (diff.inMinutes < 60) return l10n.cloudSyncMinsAgo(diff.inMinutes);
    if (diff.inHours < 24) return l10n.cloudSyncHoursAgo(diff.inHours);
    return DateFormat('dd MMM, hh:mm a').format(time);
  }

  void _showSignOutDialog(BuildContext context) async {
    final authVm = context.read<AuthViewModel>();
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB);

    final confirm = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sCtx) => Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: AppRadius.topSheetBorder,
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.paddingOf(sCtx).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(l10n.profileSignOutTitle, style: AppTypography.titleLarge(isDark: isDark)),
            const SizedBox(height: 8),
            Text(l10n.profileSignOutDesc, style: AppTypography.bodyMedium(isDark: isDark)),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(sCtx, false),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      side: BorderSide(color: border),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(l10n.actionCancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: AppColors.airbnbNegative,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () => Navigator.pop(sCtx, true),
                    child: Text(l10n.profileSignOutConfirm),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (confirm == true) {
      final rootNav = Navigator.of(AppRouter.navigatorKey.currentContext ?? context, rootNavigator: true);
      showDialog(
        context: AppRouter.navigatorKey.currentContext ?? context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: Center(
            child: KithBouncingDotsLoader(),
          ),
        ),
      );

      try {
        await authVm.logout();
      } finally {
        if (rootNav.canPop()) rootNav.pop();
        AppRouter.router.go('/onboarding');
      }

      final rootCtx = AppRouter.navigatorKey.currentContext;
      if (rootCtx != null && rootCtx.mounted) {
        KithSuccessToast.show(rootCtx, l10n.profileSignOutSuccess);
      }
    }
  }


  void _showRotateKeyDialog(BuildContext context) async {
    final authVm = context.read<AuthViewModel>();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
        title: const Text('Rotate Recovery Key?'),
        content: const Text(
          'This will invalidate your old Recovery Key and generate a new one. Your cloud account and trips will remain intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.emeraldPrimary),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Generate New Key'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final newKey = await authVm.rotateRecoveryKey();
      if (context.mounted && newKey != null) {
        Clipboard.setData(ClipboardData(text: newKey));
        KithSuccessToast.show(context, 'New Recovery Key generated and copied!');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authVm = context.watch<AuthViewModel>();
    final syncService = context.watch<SyncService>();
    final l10n = context.l10n;
    final user = authVm.currentUser;
    final pendingCount = syncService.pendingCount;
    final lastSync = authVm.lastSyncTime;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
      appBar: AppBar(
        title: Text(
          l10n.cloudTitle,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
          ),
        ),
        elevation: 0,
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
        leadingWidth: 56,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Center(
            child: KithCircularBackButton(
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        children: [
          // SECTION 1: ACCOUNT
          _buildSectionHeader(l10n.cloudSecAccount, isDark),
          const SizedBox(height: AppSpacing.xs),
          SurfaceCard(
            backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      user?.isGoogleLinked == true && AppConfig.enableGoogleAuth
                          ? Icons.verified_user_rounded
                          : Icons.shield_rounded,
                      size: 24,
                      color: AppColors.airbnbSuccess,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user?.isGoogleLinked == true && AppConfig.enableGoogleAuth
                                ? 'Google Account'
                                : 'Offline-Ready Account',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user?.isGoogleLinked == true && AppConfig.enableGoogleAuth
                                ? (user?.email ?? '')
                                : 'Protected with your Backup Key',
                            style: AppTypography.bodySmall(isDark: isDark),
                          ),
                        ],
                      ),
                    ),
                    if (user?.isGoogleLinked == true && AppConfig.enableGoogleAuth)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.airbnbSuccess.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: const Text(
                          'Connected',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.airbnbSuccess,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  user?.isGoogleLinked == true && AppConfig.enableGoogleAuth
                      ? 'Your account is linked to Google and backed up securely in the cloud.'
                      : 'Your trips and expenses work seamlessly offline and stay backed up across devices using your Backup Key.',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.lg),

          // SECTION 2: SYNC
          _buildSectionHeader(l10n.cloudSecSync, isDark),
          const SizedBox(height: AppSpacing.xs),
          SurfaceCard(
            backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  onTap: () => CloudSyncSheet.show(context),
                  leading: const Icon(Icons.cloud_done_rounded, size: 22, color: AppColors.airbnbSuccess),
                  title: Text(
                    l10n.authCloudSync,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                    ),
                  ),
                  subtitle: Text(
                    pendingCount > 0
                        ? '$pendingCount ${l10n.statusPending}'
                        : 'Up to date (Last: ${_formatLastSync(lastSync, l10n)})',
                    style: AppTypography.bodySmall(isDark: isDark),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.airbnbSuccess.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: const Text(
                      'Auto-Sync On',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.airbnbSuccess,
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: isDark ? Colors.white10 : const Color(0xFFEBEBEB)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeThumbColor: AppColors.rauschPrimary,
                  activeTrackColor: AppColors.rauschPrimary.withValues(alpha: 0.45),
                  title: Text(
                    l10n.cloudAutoSync,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                    ),
                  ),
                  subtitle: Text(
                    l10n.cloudAutoSyncDesc,
                    style: AppTypography.bodySmall(isDark: isDark),
                  ),
                  value: authVm.isAutoSyncEnabled,
                  onChanged: (val) {
                    HapticHelper.selection();
                    authVm.setAutoSyncEnabled(val);
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.lg),

          // SECTION 3: RECOVERY
          _buildSectionHeader(l10n.authRecoveryKey, isDark),
          const SizedBox(height: AppSpacing.xs),
          SurfaceCard(
            backgroundColor: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.key_rounded, size: 20, color: AppColors.emeraldPrimary),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.authRecoveryKey,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                            ),
                          ),
                          Text(
                            user?.recoveryKey ?? 'N/A',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: l10n.cloudCopyKey,
                      onPressed: () {
                        if (user != null) {
                          Clipboard.setData(ClipboardData(text: user.recoveryKey));
                          HapticHelper.success();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(l10n.profileRecoveryCopied),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.cloudRecoveryCardDesc,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Rotate Key', style: TextStyle(fontSize: 12)),
                    onPressed: () => _showRotateKeyDialog(context),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.lg),

          // SECTION 4: PRIVACY & DATA BOUNDARIES
          _buildSectionHeader(l10n.settingsSecData, isDark),
          const SizedBox(height: AppSpacing.xs),
          SurfaceCard(
            backgroundColor: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.lock_outline_rounded, size: 20, color: AppColors.emeraldPrimary),
                    const SizedBox(width: 10),
                    Text(
                      l10n.profilePrivacyPolicy,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  l10n.profilePrivacySub,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.xl),

          // DANGER ZONE: SIGN OUT
          _buildSectionHeader(l10n.profileSecDangerTitle, isDark),
          const SizedBox(height: AppSpacing.xs),
          SurfaceCard(
            backgroundColor: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.logout_rounded, color: Colors.redAccent, size: 22),
              title: Text(
                l10n.profileLogoutBtn,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.redAccent),
              ),
              subtitle: Text(
                l10n.profileSignOutDesc,
                style: AppTypography.bodySmall(isDark: isDark),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, color: Colors.grey, size: 20),
              onTap: () => _showSignOutDialog(context),
            ),
          ),

          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.1,
          color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
        ),
      ),
    );
  }
}
