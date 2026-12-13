import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/design_system/kith_responsive.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/services/connectivity_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/beta_badge.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../data/services/local_storage_service.dart';
import '../../../../data/services/sync_service.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../viewmodels/locale_viewmodel.dart';
import '../../viewmodels/theme_viewmodel.dart';
import '../../widgets/progress/progress.dart';
import '../cloud/cloud_sync_sheet.dart';
import '../language/language_select_sheet.dart';
import '../onboarding/interactive_tutorial_sheet.dart';
import '../onboarding/widgets/recovery_key_sheet.dart';
import '../settings/widgets/beta_feedback_sheet.dart';

class ProfileHomeTab extends StatefulWidget {
  const ProfileHomeTab({super.key});

  @override
  State<ProfileHomeTab> createState() => _ProfileHomeTabState();
}

class _ProfileHomeTabState extends State<ProfileHomeTab> {
  int _adminTapCount = 0;

  Future<void> _handleNirniqSignIn(BuildContext context) async {
    final authVm = context.read<AuthViewModel>();
    if (authVm.isLoading) return;

    HapticHelper.medium();
    await AuthProgressDialog.startNirniqSignIn(context);
  }

  void _showConnectedAppsSheet(BuildContext context, bool isDark) {
    final l10n = context.l10n;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.hub_rounded, color: Color(0xFF0D9488), size: 22),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.profileConnectedApps,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      l10n.profileConnectedAppsDesc,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            // Kith Active App Tile
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.emeraldPrimary.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.emeraldPrimary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.flight_takeoff_rounded, color: AppColors.emeraldPrimary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Kith',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          l10n.profileConnectedAppsKith,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.emeraldPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.emeraldPrimary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'CONNECTED',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppColors.emeraldPrimary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Future Nirniq ecosystem apps teaser
            Center(
              child: Text(
                l10n.profileConnectedAppsFuture,
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  void _showSignOutDialog(BuildContext context) async {
    final l10n = context.l10n;
    final authVm = context.read<AuthViewModel>();

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
        title: Text(l10n.authSignOutTitle),
        content: Text(l10n.authSignOutDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(l10n.authSignOutConfirm),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (!context.mounted) return;
      final goRouter = GoRouter.maybeOf(context);
      final activeCtx = AppRouter.navigatorKey.currentContext ?? context;
      BuildContext? loadingDialogCtx;
      NavigatorState? dialogNav;
      var dialogOpen = true;
      showDialog(
        context: activeCtx,
        barrierDismissible: false,
        builder: (dlgCtx) {
          loadingDialogCtx = dlgCtx;
          dialogNav = Navigator.of(dlgCtx);
          return const PopScope(
            canPop: false,
            child: Center(
              child: CircularProgressIndicator(color: AppColors.emeraldPrimary),
            ),
          );
        },
      ).whenComplete(() => dialogOpen = false);

      try {
        await authVm.logout();
      } finally {
        if (dialogOpen &&
            (loadingDialogCtx?.mounted ?? false) &&
            (dialogNav?.mounted ?? false) &&
            dialogNav!.canPop()) {
          dialogNav!.pop();
        }
        AppRouter.goSafely('/onboarding', routerOverride: goRouter);
      }

      final rootCtx = AppRouter.navigatorKey.currentContext;
      if (rootCtx != null && rootCtx.mounted) {
        KithSuccessToast.show(rootCtx, l10n.authSignOutSuccess);
      }
    }
  }

  void _showDeleteAccountDialog(BuildContext context) async {
    final l10n = context.l10n;
    final authVm = context.read<AuthViewModel>();

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
        title: Text(l10n.profileDeleteDialogTitle),
        content: Text(l10n.profileDeleteDialogDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(l10n.profileDeleteConfirmBtn),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (!context.mounted) return;
      final connectivity = ConnectivityService.maybeOf(context);
      if (connectivity != null) {
        final online = await connectivity.ensureOnline(forceProbe: true);
        if (!online) {
          if (!context.mounted) return;
          await showDialog<void>(
            context: context,
            builder: (oCtx) => AlertDialog(
              title: const Text('Internet Required'),
              content: const Text(
                'Connect to the internet so we can permanently erase your account and data from the cloud as well as this device.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(oCtx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
          return;
        }
      }

      if (!context.mounted) return;
      final goRouter = GoRouter.maybeOf(context);
      final activeCtx = AppRouter.navigatorKey.currentContext ?? context;
      BuildContext? loadingDialogCtx;
      NavigatorState? dialogNav;
      var dialogOpen = true;
      showDialog(
        context: activeCtx,
        barrierDismissible: false,
        builder: (dlgCtx) {
          loadingDialogCtx = dlgCtx;
          dialogNav = Navigator.of(dlgCtx);
          return const PopScope(
            canPop: false,
            child: Center(
              child: CircularProgressIndicator(color: AppColors.negativeRedDark),
            ),
          );
        },
      ).whenComplete(() => dialogOpen = false);

      bool deleted = false;
      try {
        deleted = await authVm.deleteAccountAndPurgeData();
      } finally {
        if (dialogOpen &&
            (loadingDialogCtx?.mounted ?? false) &&
            (dialogNav?.mounted ?? false) &&
            dialogNav!.canPop()) {
          dialogNav!.pop();
        }
      }

      if (deleted) {
        AppRouter.goSafely('/account-deleted', routerOverride: goRouter);
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              authVm.errorMessage ??
                  'Could not delete your account from the cloud. Please try again.',
            ),
            backgroundColor: AppColors.negativeRedDark,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authVm = context.watch<AuthViewModel>();
    final homeVm = context.watch<HomeViewModel>();
    final themeVm = context.watch<ThemeViewModel>();

    LocaleViewModel? localeVm;
    try {
      localeVm = context.watch<LocaleViewModel>();
    } catch (_) {}

    final storage = context.watch<LocalStorageService>();
    SyncService? syncService;
    try {
      syncService = context.watch<SyncService>();
    } catch (_) {}

    final l10n = context.l10n;

    final user = authVm.currentUser;
    final displayName = user?.displayName ?? 'Traveler';
    final isNirniqLinked = user?.isNirniqLinked ?? false;
    final pendingCount = syncService?.pendingCount ?? 0;

    final tripsCount = homeVm.trips.length;
    final activeTripsCount = homeVm.trips.where((t) => t.lifecycleState.isActive || t.lifecycleState.isCompleting).length;
    final totalSpentPaise = homeVm.totalSpentOnTripsInPaise;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
      children: [
        // ─── 1. Profile Header & Identity ──────────────────────────────
        Center(
          child: Column(
            children: [
              GestureDetector(
                onTap: () {
                  HapticHelper.light();
                  context.push('/profile/edit');
                },
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    MemberAvatar(
                      name: displayName,
                      avatarUrl: user?.avatarUrl,
                      size: 84,
                    ),
                    Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF14B8A6),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(Icons.edit_rounded, size: 14, color: Colors.white),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                displayName,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                decoration: BoxDecoration(
                  color: (isNirniqLinked ? AppColors.emeraldPrimary : AppColors.indigoAccent)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isNirniqLinked ? l10n.profileNirniqConnected : l10n.profileGuestAccount,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isNirniqLinked ? AppColors.emeraldPrimary : AppColors.indigoAccent,
                  ),
                ),
              ),
              if (AppConfig.isBeta) ...[
                const SizedBox(height: 6),
                const BetaBadge(),
              ],
              if (user != null) ...[
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: user.hasKithId
                      ? () {
                          Clipboard.setData(ClipboardData(text: user.kithId));
                          HapticHelper.success();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Kith ID copied to clipboard'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                      ),
                    ),
                    child: KithSafeTextScale(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Kith ID: ${user.hasKithId ? user.kithId : 'Assigning...'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.copy_rounded,
                            size: 13,
                            color: isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                isNirniqLinked ? (user?.email ?? '') : '@${displayName.toLowerCase().replaceAll(' ', '')}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              // Edit Nirniq Profile Button
              GestureDetector(
                onTap: () {
                  HapticHelper.light();
                  context.push('/profile/edit');
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF161D24) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFF14B8A6).withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF14B8A6)),
                      const SizedBox(width: 6),
                      Text(
                        l10n.profileEditProfileBtn,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF14B8A6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // ─── 2. Stats Bar: Trips | Expenses | Total Spent ──────────────
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 12.0),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F1418) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE2E8F0),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildStatItem('$tripsCount', l10n.profileStatsTrips, isDark),
              _buildStatDivider(isDark),
              _buildStatItem('$activeTripsCount', 'Active Trips', isDark),
              _buildStatDivider(isDark),
              _buildStatItem(
                CurrencyFormatter.formatPaise(totalSpentPaise, currencyCode: 'INR'),
                l10n.profileStatsSpent,
                isDark,
              ),
            ],
          ),
        ),

        const SizedBox(height: 24),

        // ─── 3. SECTION: Account & Cloud ──────────────────────────────
        _buildSectionHeader(l10n.profileSecCloudTitle, isDark),
        _buildMenuSection(
          isDark: isDark,
          children: [
            _buildMenuItem(
              icon: Icons.person_rounded,
              title: isNirniqLinked ? l10n.profileMenuNirniqIdentity : l10n.profileIdentityTitle,
              subtitle: l10n.profileIdentitySub,
              iconColor: const Color(0xFF14B8A6),
              isDark: isDark,
              onTap: () => context.push('/profile/edit'),
            ),
            if (AppConfig.enableGoogleAuth) ...[
              if (!isNirniqLinked)
                _buildMenuItem(
                  icon: Icons.verified_user_rounded,
                  title: l10n.profileConnectNirniq,
                  subtitle: l10n.profileConnectNirniqDesc,
                  iconColor: AppColors.emeraldPrimary,
                  isDark: isDark,
                  onTap: () => _handleNirniqSignIn(context),
                )
              else
                _buildMenuItem(
                  icon: Icons.hub_rounded,
                  title: l10n.profileConnectedApps,
                  subtitle: l10n.profileConnectedAppsDesc,
                  iconColor: const Color(0xFF0D9488),
                  isDark: isDark,
                  onTap: () => _showConnectedAppsSheet(context, isDark),
                ),
            ],
            _buildMenuItem(
              icon: Icons.key_rounded,
              title: l10n.authRecoveryKey,
              subtitle: user?.recoveryKey ?? 'N/A',
              iconColor: AppColors.emeraldPrimary,
              trailing: IconButton(
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () {
                  if (user?.recoveryKey != null) {
                    Clipboard.setData(ClipboardData(text: user!.recoveryKey));
                    HapticHelper.success();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.profileRecoveryCopied), behavior: SnackBarBehavior.floating),
                    );
                  }
                },
              ),
              isDark: isDark,
              showArrow: false,
              onTap: () {
                if (user?.recoveryKey != null) {
                  Clipboard.setData(ClipboardData(text: user!.recoveryKey));
                  HapticHelper.success();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.profileRecoveryCopied), behavior: SnackBarBehavior.floating),
                  );
                }
              },
            ),
            _buildMenuItem(
              icon: Icons.restore_page_rounded,
              title: l10n.onboardingRecoverySheetTitle,
              subtitle: l10n.onboardingRecoverySheetDesc,
              iconColor: const Color(0xFF6366F1),
              isDark: isDark,
              onTap: () => RecoveryKeySheet.show(context),
            ),
            _buildMenuItem(
              icon: Icons.cloud_sync_rounded,
              iconColor: (syncService != null &&
                      syncService.isSessionExpired &&
                      syncService.requiresManualAuthRecovery)
                  ? const Color(0xFFD97706)
                  : null,
              title: l10n.authCloudSync,
              subtitle: (syncService != null &&
                      syncService.isSessionExpired &&
                      syncService.requiresManualAuthRecovery)
                  ? 'Session expired • Tap to restore'
                  : (pendingCount > 0
                      ? '$pendingCount ${l10n.statusPending}'
                      : l10n.cloudStatusSynced),
              isDark: isDark,
              onTap: () => CloudSyncSheet.show(context),
            ),
            _buildMenuItem(
              icon: Icons.dns_outlined,
              title: l10n.profileCloudStorage,
              subtitle: l10n.profileCloudStorageSub,
              isDark: isDark,
              onTap: () => context.push('/cloud-settings'),
            ),
            _buildMenuItem(
              icon: Icons.delete_outline_rounded,
              iconColor: const Color(0xFF0D9488),
              title: 'Deleted Trips',
              subtitle: () {
                final count = storage.getSavedDeletedTrips().length;
                return count > 0
                    ? '$count deleted trip${count == 1 ? '' : 's'} • Reopen or erase'
                    : 'Reopen or permanently erase deleted trips';
              }(),
              isDark: isDark,
              onTap: () => context.push('/deleted-trips'),
            ),
            _buildMenuItem(
              icon: Icons.payment_rounded,
              title: l10n.profilePaymentMethods,
              subtitle: storage.hasPaymentMethodConfigured()
                  ? l10n.profilePaymentMethodsPrimary(storage.getPrimaryUpiId() ?? '')
                  : l10n.profilePaymentMethodsNotSet,
              isDark: isDark,
              onTap: () => context.push('/payment-methods'),
            ),
          ],
        ),

        const SizedBox(height: 24),

        // ─── 4. SECTION: Preferences & Appearance ──────────────────────
        _buildSectionHeader(l10n.profileSecPreferencesTitle, isDark),
        _buildMenuSection(
          isDark: isDark,
          children: [
            _buildMenuItem(
              icon: Icons.translate_rounded,
              title: l10n.profileLanguage,
              subtitle: localeVm != null
                  ? localeVm.currentLanguage.nativeName
                  : 'English',
              isDark: isDark,
              onTap: () => LanguageSelectSheet.show(context),
            ),
_buildMenuItem(
              icon: Icons.notifications_none_rounded,
              title: l10n.profileNotifsTitle,
              subtitle: l10n.profileNotifsSub,
              isDark: isDark,
              onTap: () => context.push('/notifications'),
            ),
            _buildMenuItem(
              icon: Icons.widgets_outlined,
              title: l10n.profileWidgetsTitle,
              subtitle: l10n.profileWidgetsSub,
              isDark: isDark,
              onTap: () => context.push('/widgets'),
            ),
            _buildMenuItem(
              icon: Icons.settings_outlined,
              title: l10n.profileAdvancedSettings,
              subtitle: l10n.profileAdvancedSettingsSub,
              isDark: isDark,
              onTap: () => context.push('/settings'),
            ),
            if (user?.isAdmin == true || storage.isAdminModeEnabled())
              _buildMenuItem(
                icon: Icons.admin_panel_settings_outlined,
                title: 'Admin Console',
                subtitle: 'Platform metrics, user directory & audit logs',
                isDark: isDark,
                onTap: () => context.push('/admin'),
              ),
            // Dark Mode Switch Item
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: (isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5)).withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.dark_mode_outlined,
                      size: 18,
                      color: isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.profileDarkMode,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          isDark ? l10n.profileDarkModeSubDark : l10n.profileDarkModeSubLight,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: isDark,
                    activeTrackColor: const Color(0xFF14B8A6),
                    onChanged: (val) {
                      HapticHelper.selection();
                      themeVm.toggleTheme();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 24),

        // ─── 5. SECTION: Help & Support ─────────────────────────────────
        _buildSectionHeader(l10n.profileSecHelpTitle, isDark),
        _buildMenuSection(
          isDark: isDark,
          children: [
            _buildMenuItem(
              icon: Icons.menu_book_rounded,
              title: l10n.guideTitle,
              subtitle: l10n.guideSubtitle,
              isDark: isDark,
              onTap: () => context.push('/guide'),
            ),
            _buildMenuItem(
              icon: Icons.help_outline_rounded,
              title: l10n.profileHelpFaq,
              subtitle: l10n.profileHelpFaqSub,
              isDark: isDark,
              onTap: () => context.push('/help'),
            ),
            _buildMenuItem(
              icon: Icons.auto_stories_outlined,
              title: l10n.profileTour,
              subtitle: l10n.profileTourDesc,
              isDark: isDark,
              onTap: () => InteractiveTutorialSheet.show(context),
            ),
            _buildMenuItem(
              icon: Icons.shield_outlined,
              title: l10n.profilePrivacyPolicy,
              subtitle: l10n.profilePrivacySub,
              isDark: isDark,
              onTap: () => context.push('/privacy-policy'),
            ),
            _buildMenuItem(
              icon: Icons.feedback_outlined,
              title: l10n.profileFeedback,
              subtitle: l10n.profileFeedbackSub,
              isDark: isDark,
              onTap: () {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const BetaFeedbackSheet(currentScreenContext: 'Profile Tab'),
                );
              },
            ),
          ],
        ),

        const SizedBox(height: 24),

        // ─── 6. SECTION: Danger Zone ────────────────────────────────────
        _buildSectionHeader(l10n.profileSecDangerTitle, isDark),
        _buildMenuSection(
          isDark: isDark,
          children: [
            _buildMenuItem(
              icon: Icons.logout_rounded,
              title: l10n.profileLogoutBtn,
              titleColor: const Color(0xFFEF4444),
              isDark: isDark,
              showArrow: false,
              onTap: () => _showSignOutDialog(context),
            ),
            _buildMenuItem(
              icon: Icons.delete_forever_rounded,
              title: l10n.profileDeleteAccountBtn,
              titleColor: AppColors.negativeRedDark,
              isDark: isDark,
              showArrow: false,
              onTap: () => _showDeleteAccountDialog(context),
            ),
          ],
        ),

        const SizedBox(height: 24),

        Center(
          child: Column(
            children: [
              Text(
                'Kith',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'by Nirniq · Paise-Perfect Split',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.6,
                  color: isDark ? Colors.white24 : Colors.black26,
                ),
              ),
              const SizedBox(height: 2),
              GestureDetector(
                onTap: () async {
                  _adminTapCount++;
                  if (_adminTapCount >= 7) {
                    _adminTapCount = 0;
                    final messenger = ScaffoldMessenger.of(context);
                    final current = storage.isAdminModeEnabled();
                    await storage.setAdminModeEnabled(!current);
                    HapticHelper.heavy();
                    if (mounted) {
                      setState(() {});
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(!current ? 'Admin Console unlocked ✓' : 'Admin Console hidden'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  }
                },
                child: Text(
                  'v2.2.0 (Build 42)',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.4,
                    color: isDark ? Colors.white12 : Colors.black12,
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 90),
      ],
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0, left: 4.0),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
        ),
      ),
    );
  }

  Widget _buildStatItem(String value, String label, bool isDark) {
    return Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildStatDivider(bool isDark) {
    return Container(
      width: 1,
      height: 28,
      color: isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE2E8F0),
    );
  }

  Widget _buildMenuSection({
    required bool isDark,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F1418) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE2E8F0),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: children,
      ),
    );
  }

  Widget _buildMenuItem({
    required IconData icon,
    required String title,
    String? subtitle,
    Color? iconColor,
    Color? titleColor,
    Widget? trailing,
    bool showArrow = true,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final effectiveColor = iconColor ?? (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary);
    return InkWell(
      onTap: () {
        HapticHelper.light();
        onTap();
      },
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: effectiveColor.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Icon(
                icon,
                size: 18,
                color: effectiveColor,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: titleColor ?? (isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A)),
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null)
              trailing
            else if (showArrow)
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
              ),
          ],
        ),
      ),
    );
  }
}
