import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';

/// Minimal cloud-backup status indicator rendered inside [TripDetailView]
/// when the active trip has only 1 real user/device (solo or local virtual
/// placeholders only — `hasOtherRealDevices == false`).
///
/// Uses crisp teal-emerald (`#0F766E`) when online and calm slate ink when
/// offline, bypassing all P2P/BLE/Hotspot prompts.
class CloudBackupStatusPill extends StatelessWidget {
  final bool isOnline;
  final bool isDark;

  const CloudBackupStatusPill({
    super.key,
    required this.isOnline,
    this.isDark = false,
  });

  static const String offlineMessage =
      'Offline • Saved locally, will back up to cloud when online';
  static const String onlineMessage = 'Synced to cloud';
  static const String onlineBadgeLabel = 'Cloud backup active';

  @override
  Widget build(BuildContext context) {
    final cardColor = isDark
        ? AppColors.darkSurfaceCard
        : AppColors.lightSurfaceCard;
    final borderColor = isOnline
        ? AppColors.emeraldPrimary.withValues(alpha: 0.25)
        : (isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle);
    final iconColor = isOnline
        ? (isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary)
        : (isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary);
    final textColor = isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;

    return Container(
      key: const Key('cloud_backup_status_pill'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(
            isOnline ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
            size: 16,
            color: iconColor,
          ),
          const SizedBox(width: AppSpacing.xs + 2),
          Expanded(
            child: Text(
              isOnline ? onlineMessage : offlineMessage,
              style: AppTypography.bodySmall(isDark: isDark).copyWith(
                color: isOnline ? iconColor : textColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (isOnline) ...[
            const SizedBox(width: AppSpacing.xs),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.emeraldPrimary.withValues(alpha: 0.1),
                borderRadius: AppRadius.smBorder,
              ),
              child: Text(
                onlineBadgeLabel,
                style: AppTypography.bodySmall(isDark: isDark).copyWith(
                  fontSize: 10.5,
                  color: iconColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
