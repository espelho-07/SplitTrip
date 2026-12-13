import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/relic_primitives.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../data/services/sync_service.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../widgets/progress/kith_success_toast.dart';

class CloudSyncSheet extends StatefulWidget {
  final bool autoSyncOnOpen;
  final VoidCallback? onSignInRestoreTap;

  const CloudSyncSheet({
    super.key,
    this.autoSyncOnOpen = true,
    this.onSignInRestoreTap,
  });

  static Future<void> show(
    BuildContext context, {
    VoidCallback? onSignInRestoreTap,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CloudSyncSheet(onSignInRestoreTap: onSignInRestoreTap),
    );
  }

  @override
  State<CloudSyncSheet> createState() => _CloudSyncSheetState();
}

class _CloudSyncSheetState extends State<CloudSyncSheet> {
  StreamSubscription<SyncStatus>? _statusSub;
  StreamSubscription<int>? _outboxSub;
  StreamSubscription<DateTime?>? _lastSyncSub;
  ConnectivityService? _connectivityService;
  bool _isManualSyncing = false;
  String? _inlineFeedback;
  bool _inlineFeedbackIsError = false;
  bool _listenersAttached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listenersAttached) return;
    _listenersAttached = true;

    final syncService = Provider.of<SyncService>(context, listen: false);
    _connectivityService = Provider.of<ConnectivityService?>(
      context,
      listen: false,
    );

    _statusSub = syncService.statusStream.listen((_) {
      if (mounted) setState(() {});
    });
    _outboxSub = syncService.outboxCountStream.listen((_) {
      if (mounted) setState(() {});
    });
    _lastSyncSub = syncService.lastSyncedAtStream.listen((_) {
      if (mounted) setState(() {});
    });

    if (widget.autoSyncOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final online = _isCurrentlyOnline(syncService);
        if (online) {
          _runSync(silent: true);
        }
      });
    }
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _outboxSub?.cancel();
    _lastSyncSub?.cancel();
    super.dispose();
  }

  bool _isCurrentlyOnline(SyncService syncService) {
    if (_connectivityService != null) {
      return _connectivityService!.isOnline;
    }
    return syncService.currentStatus != SyncStatus.offline;
  }

  Future<void> _runSync({bool silent = false}) async {
    if (_isManualSyncing) return;
    final syncService = context.read<SyncService>();
    setState(() {
      _isManualSyncing = true;
      if (!silent) {
        _inlineFeedback = null;
        _inlineFeedbackIsError = false;
      }
    });

    try {
      final report = await syncService.syncNow(retryQuarantined: !silent);
      if (!mounted) return;

      if (syncService.currentStatus == SyncStatus.offline ||
          (report.errorMessage?.toLowerCase().contains('internet') ?? false)) {
        setState(() {
          _inlineFeedback =
              'Offline • Saved locally. Will auto-sync when back online.';
          _inlineFeedbackIsError = true;
        });
      } else if (report.isFullySynced ||
          report.outcome == SyncOperationOutcome.success ||
          (syncService.pendingCount == 0 &&
              !syncService.isSessionExpired &&
              !syncService.isAuthPaused &&
              syncService.lastErrorMessage == null &&
              report.outcome != SyncOperationOutcome.failed)) {
        setState(() {
          _inlineFeedback = 'Synced all trips & expenses';
          _inlineFeedbackIsError = false;
        });
        if (!silent) {
          KithSuccessToast.show(context, 'Synced all trips & expenses');
        }
      } else if (syncService.isSessionExpired &&
          syncService.requiresManualAuthRecovery) {
        setState(() {
          _inlineFeedback = null;
          _inlineFeedbackIsError = false;
        });
      } else {
        setState(() {
          _inlineFeedback = report.errorMessage ??
              'Some changes could not be synced right now.';
          _inlineFeedbackIsError = true;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _inlineFeedback = 'Sync failed: $e';
        _inlineFeedbackIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isManualSyncing = false);
      }
    }
  }

  void _handleSignInRestoreTap(BuildContext context) {
    final goRouter = GoRouter.maybeOf(context);
    Navigator.of(context).maybePop();
    if (widget.onSignInRestoreTap != null) {
      widget.onSignInRestoreTap!();
      return;
    }
    if (goRouter != null) {
      goRouter.go('/onboarding');
    } else {
      AppRouter.goSafely('/onboarding');
    }
  }

  Future<void> _clearAllStuck() async {
    final syncService = context.read<SyncService>();
    if (syncService.quarantinedCount > 0) {
      await syncService.clearQuarantinedMutations();
    } else {
      await syncService.clearAllPendingMutations();
    }
    if (mounted) {
      setState(() {});
      KithSuccessToast.show(context, 'Stuck changes cleared');
    }
  }

  String _formatLastSync(DateTime? time) {
    if (time == null) return 'Never synced';
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes == 1) return '1 min ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes} mins ago';
    if (diff.inHours < 24 && time.day == now.day) {
      return 'Today, ${DateFormat.jm().format(time)}';
    }
    return DateFormat('MMM d, h:mm a').format(time);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authVm = Provider.of<AuthViewModel?>(context);
    final syncService = Provider.of<SyncService>(context);
    final connectivity = Provider.of<ConnectivityService?>(context);

    final pendingCount = syncService.pendingCount;
    final quarantinedCount = syncService.quarantinedCount;
    final lastSync = syncService.lastSyncedAt ?? authVm?.lastSyncTime;
    final isOnline = connectivity?.isOnline ??
        (syncService.currentStatus != SyncStatus.offline);
    final isSyncing =
        _isManualSyncing || syncService.currentStatus == SyncStatus.syncing;

    final isSessionError = syncService.isSessionExpired ||
        (syncService.lastErrorMessage?.toLowerCase().contains('session') ??
            false) ||
        (syncService.lastErrorMessage?.toLowerCase().contains('sign in') ??
            false);
    final needsAuthRecovery =
        isSessionError && syncService.requiresManualAuthRecovery;
    final hasStuckIssues = quarantinedCount > 0 ||
        needsAuthRecovery ||
        (pendingCount > 0 &&
            (syncService.currentStatus == SyncStatus.error ||
                syncService.lastErrorMessage != null));

    const oceanTeal = Color(0xFF0D9488);
    const emerald = Color(0xFF16A34A);

    return Container(
      key: const ValueKey('cloud_sync_sheet'),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xl,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle bar
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // Header
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: oceanTeal.withValues(alpha: 0.12),
                    borderRadius: AppRadius.mdBorder,
                  ),
                  child: const Icon(
                    Icons.cloud_sync_rounded,
                    color: oceanTeal,
                    size: 24,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cloud Synchronization',
                        style: AppTypography.titleMedium(isDark: isDark),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Keep trips in sync across devices',
                        style: AppTypography.bodySmall(isDark: isDark),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            // Live Backend Connection Status Pill
            Container(
              key: const ValueKey('cloud_sync_connection_pill'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isOnline
                    ? emerald.withValues(alpha: isDark ? 0.14 : 0.08)
                    : AppColors.amberAccent.withValues(alpha: isDark ? 0.14 : 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isOnline
                      ? emerald.withValues(alpha: 0.25)
                      : AppColors.amberAccent.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isOnline ? emerald : AppColors.amberAccent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isOnline
                          ? 'Connected to Cloud • PostgreSQL'
                          : 'Offline • Saved locally',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isOnline
                            ? (isDark ? AppColors.positiveGreenDark : emerald)
                            : (isDark
                                ? AppColors.amberAccent
                                : const Color(0xFFB45309)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Live Status Card
            SurfaceCard(
              backgroundColor: isDark
                  ? AppColors.darkSurfaceSubtle
                  : AppColors.lightSurfaceSubtle,
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSyncing
                          ? oceanTeal.withValues(alpha: 0.15)
                          : (pendingCount > 0
                              ? AppColors.amberAccent.withValues(alpha: 0.15)
                              : emerald.withValues(alpha: 0.15)),
                    ),
                    child: isSyncing
                        ? const Padding(
                            padding: EdgeInsets.all(14),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6,
                              color: oceanTeal,
                            ),
                          )
                        : Icon(
                            pendingCount > 0
                                ? Icons.hourglass_top_rounded
                                : Icons.check_circle_rounded,
                            color:
                                pendingCount > 0 ? AppColors.amberAccent : emerald,
                            size: 32,
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    isSyncing
                        ? 'Syncing with Cloud...'
                        : (pendingCount > 0
                            ? '$pendingCount pending ${pendingCount == 1 ? 'change' : 'changes'} waiting to upload'
                            : '0 pending changes'),
                    key: const ValueKey('cloud_sync_pending_text'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: pendingCount == 0 && !isSyncing
                          ? emerald
                          : (isDark
                              ? AppColors.darkTextPrimary
                              : AppColors.lightTextPrimary),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    pendingCount > 0
                        ? 'Changes are safely stored locally and ready to upload'
                        : "You're all caught up across all devices",
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall(isDark: isDark),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Divider(
                    height: 1,
                    color: isDark ? Colors.white10 : Colors.black12,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Last synced:',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.darkTextMuted
                              : AppColors.lightTextMuted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _formatLastSync(lastSync),
                          key: const ValueKey('cloud_sync_last_synced_text'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.lightTextPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (_inlineFeedback != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                key: const ValueKey('cloud_sync_feedback_banner'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: _inlineFeedbackIsError
                      ? AppColors.amberAccent.withValues(alpha: 0.12)
                      : emerald.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _inlineFeedback!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _inlineFeedbackIsError
                        ? (isDark
                            ? AppColors.amberAccent
                            : const Color(0xFFB45309))
                        : (isDark ? AppColors.positiveGreenDark : emerald),
                  ),
                ),
              ),
            ],

            if (hasStuckIssues) ...[
              const SizedBox(height: AppSpacing.md),
              SurfaceCard(
                key: ValueKey(
                  needsAuthRecovery
                      ? 'cloud_sync_auth_recovery_card'
                      : 'cloud_sync_stuck_card',
                ),
                backgroundColor: needsAuthRecovery
                    ? (isDark
                        ? const Color(0xFF2B2010)
                        : const Color(0xFFFFFBEB))
                    : (isDark
                        ? const Color(0xFF291415)
                        : const Color(0xFFFEF2F2)),
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          needsAuthRecovery
                              ? Icons.lock_clock_rounded
                              : Icons.warning_amber_rounded,
                          color: needsAuthRecovery
                              ? AppColors.amberAccent
                              : const Color(0xFFDC2626),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            needsAuthRecovery
                                ? 'Session Sign-In Required'
                                : (quarantinedCount > 0
                                    ? '$quarantinedCount change${quarantinedCount > 1 ? "s" : ""} need review'
                                    : (isSessionError
                                        ? 'Session refresh needed'
                                        : '$pendingCount change${pendingCount > 1 ? "s" : ""} waiting for network')),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : (needsAuthRecovery
                                      ? const Color(0xFF92400E)
                                      : const Color(0xFF991B1B)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      syncService.lastErrorMessage ??
                          'Offline changes are preserved safely and will auto-upload in the background.',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? Colors.white70
                            : (needsAuthRecovery
                                ? const Color(0xFF78350F)
                                : const Color(0xFF7F1D1D)),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    if (needsAuthRecovery) ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const ValueKey('cloud_sync_sign_in_restore_btn'),
                          onPressed: () => _handleSignInRestoreTap(context),
                          icon: const Icon(Icons.vpn_key_rounded, size: 17),
                          label: const Text(
                            'Sign In / Restore with Kith ID',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: oceanTeal,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _clearAllStuck,
                          child: const Text(
                            'Dismiss',
                            style: TextStyle(
                              color: Color(0xFFDC2626),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ] else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSyncing ? null : () => _runSync(),
                            child: const Text(
                              'Retry Now',
                              style: TextStyle(
                                color: oceanTeal,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _clearAllStuck,
                            child: const Text(
                              'Dismiss',
                              style: TextStyle(
                                color: Color(0xFFDC2626),
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: AppSpacing.lg),

            // Primary Interactive Sync Now CTA
            RelicTactileScale(
              enabled: !isSyncing,
              onTap: isSyncing ? null : () => _runSync(),
              child: Container(
                key: const ValueKey('cloud_sync_now_btn'),
                height: 50,
                decoration: BoxDecoration(
                  color: isSyncing
                      ? oceanTeal.withValues(alpha: 0.7)
                      : oceanTeal,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (isSyncing) ...[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Syncing...',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ] else ...[
                      const Icon(
                        Icons.sync_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Sync Now',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: AppSpacing.sm),

            // Secondary Close Button
            AppButton(
              text: 'Close',
              variant: AppButtonVariant.secondary,
              isFullWidth: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
