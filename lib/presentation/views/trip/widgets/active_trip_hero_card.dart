import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/design_system/kith_motion.dart';
import '../../../../core/design_system/kith_responsive.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/services/connectivity_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../core/widgets/kith_components.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../core/widgets/trip_cover_background.dart';
import '../../../../domain/models/balance_summary.dart';
import '../../../../domain/models/trip.dart';

/// Featured Hero Card for Active / Ongoing Trips.
/// Prioritized visually at the top of the Trips page.
class ActiveTripHeroCard extends StatelessWidget {
  final Trip trip;
  final BalanceSummary? balance;
  final int totalExpensesCount;
  final int totalExpensesPaise;
  final bool hasPendingSync;

  const ActiveTripHeroCard({
    super.key,
    required this.trip,
    this.balance,
    this.totalExpensesCount = 0,
    this.totalExpensesPaise = 0,
    this.hasPendingSync = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;
    final userNetPaise = balance?.currentUserNetBalanceInPaise ?? 0;

    return KithCard(
      onTap: () {
        context.push('/trip/${trip.id}');
      },
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Cover Scenic Artwork Header Banner
          TripCoverBackground(
            themeIndex: trip.coverGradientIndex,
            borderRadius: 0,
            height: 96,
            padding: EdgeInsets.symmetric(
              horizontal: context.isCompactPhone ? 12 : 18,
              vertical: 14,
            ),
            child: KithSafeTextScale(
              child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Emoji container + Live status badge
                Expanded(
                  flex: 2,
                  child: Row(
                    children: [
                      Hero(
                        tag: 'trip_emoji_${trip.id}',
                        child: Material(
                          type: MaterialType.transparency,
                          child: Container(
                            width: context.isCompactPhone ? 40 : 48,
                            height: context.isCompactPhone ? 40 : 48,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.24),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.45),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.15),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              trip.emoji,
                              style: TextStyle(fontSize: context.isCompactPhone ? 20 : 24),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: context.isCompactPhone ? 8 : 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.2),
                                  width: 0.8,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6.5,
                                      height: 6.5,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF10B981),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5.5),
                                    Text(
                                      l10n.tripCardOngoing.toUpperCase(),
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.7,
                                        color: Colors.white,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (hasPendingSync &&
                                !(ConnectivityService.maybeOf(context)?.isOnline ?? true)) ...[
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A).withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Your device is offline',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFF8FAFC),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),

                // Started Date Chip
                Flexible(
                  flex: 1,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.3),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        DateFormatter.formatTripActiveDate(trip.startedAt),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),

          // 2. Card Content Body
          Padding(
            padding: const EdgeInsets.all(18.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Trip Name & Destination
                Hero(
                  tag: 'trip_title_${trip.id}',
                  child: Material(
                    type: MaterialType.transparency,
                    child: Text(
                      trip.name,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),

                if (trip.description != null && trip.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    trip.description!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],

                const SizedBox(height: 14),

                // Members Avatars & Stats Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Avatars Stack + Count
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            height: 28,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (int i = 0; i < trip.members.take(3).length; i++)
                                  Align(
                                    widthFactor: 0.7,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: isDark ? const Color(0xFF0F1418) : Colors.white,
                                          width: 1.8,
                                        ),
                                      ),
                                      child: MemberAvatar(
                                        name: trip.members[i].displayName,
                                        avatarUrl: trip.members[i].avatarUrl,
                                        size: 26,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              trip.members.length == 1
                                  ? l10n.tripCardPersonSingle
                                  : l10n.tripCardPersonPlural(trip.members.length),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDark ? AppColors.darkTextSecondary : const Color(0xFF475569),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Expenses count & Total
                    Flexible(
                      child: Text(
                        totalExpensesCount > 0
                            ? '$totalExpensesCount exp · ${CurrencyFormatter.formatPaise(totalExpensesPaise, currencyCode: trip.currencyCode)}'
                            : l10n.tripCardNoExpenses,
                        style: TextStyle(
                          fontSize: context.isCompactPhone ? 12 : 13,
                          fontWeight: FontWeight.w600,
                          color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),
                Divider(
                  height: 1,
                  color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFF1F5F9),
                ),
                const SizedBox(height: 14),

                // Bottom Action Row: [ Net Balance Status ]   [ Open Trip → ]
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Balance Pill
                    Expanded(
                      child: userNetPaise > 0
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 15,
                                  color: isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: AnimatedCurrencyText(
                                    l10n.tripCardGetBack(CurrencyFormatter.formatPaise(userNetPaise, currencyCode: trip.currencyCode)),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: isDark ? AppColors.positiveGreenDark : AppColors.positiveGreenLight,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            )
                          : (userNetPaise < 0
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 15,
                                      color: isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: AnimatedCurrencyText(
                                        l10n.tripCardYouOwe(CurrencyFormatter.formatPaise(userNetPaise.abs(), currencyCode: trip.currencyCode)),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: isDark ? AppColors.negativeRedDark : AppColors.negativeRedLight,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.check_circle_outline_rounded,
                                      size: 15,
                                      color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        l10n.tripCardAllSettled,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: isDark ? AppColors.darkTextMuted : const Color(0xFF64748B),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                )),
                    ),
                    const SizedBox(width: 8),

                    // Primary Button: Open Trip
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF161D24) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.tripCardOpenTrip,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 14,
                            color: isDark ? AppColors.emeraldLight : AppColors.emeraldPrimary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
