import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../data/services/sync_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../widgets/progress/kith_success_toast.dart';

class CloudSyncSheet extends StatefulWidget {
  const CloudSyncSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const CloudSyncSheet(),
    );
  }

  @override
  State<CloudSyncSheet> createState() => _CloudSyncSheetState();
}

class _CloudSyncSheetState extends State<CloudSyncSheet> {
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
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Today at ${DateFormat.jm().format(time)}';
    return DateFormat('MMM d, h:mm a').format(time);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authVm = context.watch<AuthViewModel>();
    final syncService = context.watch<SyncService>();
    final pendingCount = syncService.pendingCount;
    final quarantinedCount = syncService.quarantinedCount;
    final lastSync = authVm.lastSyncTime;
    final hasStuckIssues = quarantinedCount > 0 ||
        (pendingCount > 0 &&
            (syncService.currentStatus == SyncStatus.error ||
                syncService.lastErrorMessage != null));

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      child: SafeArea(
        top: false,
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
                    color: AppColors.emeraldPrimary.withValues(alpha: 0.12),
                    borderRadius: AppRadius.mdBorder,
                  ),
                  child: const Icon(
                    Icons.cloud_sync_rounded,
                    color: AppColors.emeraldPrimary,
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
            const SizedBox(height: AppSpacing.lg),

            // Status Card (100% Autonomous Sync)
            SurfaceCard(
              backgroundColor: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                    // Status Badge Icon
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: pendingCount > 0
                            ? AppColors.amberAccent.withValues(alpha: 0.15)
                            : AppColors.emeraldPrimary.withValues(alpha: 0.15),
                      ),
                      child: Icon(
                        pendingCount > 0 ? Icons.hourglass_top_rounded : Icons.check_circle_rounded,
                        color: pendingCount > 0 ? AppColors.amberAccent : AppColors.emeraldPrimary,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      pendingCount > 0
                          ? '$pendingCount pending ${pendingCount == 1 ? 'change' : 'changes'}'
                          : 'Up to date',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      pendingCount > 0
                          ? 'Changes are safely stored locally and will push online'
                          : "You're all caught up across all devices",
                      textAlign: TextAlign.center,
                      style: AppTypography.bodySmall(isDark: isDark),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Divider(height: 1, color: isDark ? Colors.white10 : Colors.black12),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Last synced:',
                          style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                        ),
                        Text(
                          _formatLastSync(lastSync),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (hasStuckIssues) ...[
                const SizedBox(height: AppSpacing.md),
                SurfaceCard(
                  backgroundColor: isDark ? const Color(0xFF2B1116) : const Color(0xFFFFF1F2),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: Color(0xFFE11D48), size: 20),
                          const SizedBox(width: 8),
                          Text(
                            quarantinedCount > 0
                                ? '$quarantinedCount change${quarantinedCount > 1 ? "s" : ""} need review'
                                : '$pendingCount change${pendingCount > 1 ? "s" : ""} waiting for network',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF9F1239),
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
                          color: isDark ? Colors.white70 : const Color(0xFF881337),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () async {
                              await syncService.flushOutbox(
                                force: true,
                                retryQuarantined: true,
                              );
                              if (mounted) setState(() {});
                            },
                            child: const Text(
                              'Retry Now',
                              style: TextStyle(
                                color: AppColors.emeraldPrimary,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _clearAllStuck,
                            child: const Text('Dismiss', style: TextStyle(color: Color(0xFFE11D48), fontSize: 13)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

            const SizedBox(height: AppSpacing.lg),

            // Passive Close Button (zero manual sync trigger)
            AppButton(
              text: 'Done',
              isFullWidth: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
