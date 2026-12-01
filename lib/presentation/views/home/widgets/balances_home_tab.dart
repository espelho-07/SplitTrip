import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/design_system/motion.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_elevation.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../domain/models/balance_summary.dart';
import '../../../../domain/models/settlement_transaction.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import '../../../viewmodels/auth_viewmodel.dart';
import '../../../viewmodels/home_viewmodel.dart';
import '../../trip/widgets/settlement_sheet.dart';

/// Calm, plain-language cross-trip balances tab (`Tab 2` of [HomeView]).
/// Shows overall net position ("You're owed" / "You owe") and 1-tap settle cards.
class BalancesHomeTab extends StatelessWidget {
  const BalancesHomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final homeVm = context.watch<HomeViewModel>();
    final authVm = context.watch<AuthViewModel>();
    final userId = authVm.currentUser?.id ?? '';

    int totalOwedToUser = 0;
    int totalUserOwes = 0;
    final items = <_CrossTripBalanceItem>[];

    for (final trip in homeVm.trips) {
      final summary = homeVm.tripBalances[trip.id];
      if (summary == null) continue;

      final tripNet = summary.currentUserNetBalanceInPaise;
      if (tripNet > 0) {
        totalOwedToUser += tripNet;
      } else if (tripNet < 0) {
        totalUserOwes += tripNet.abs();
      }

      if (userId.isEmpty) continue;
      final userMemberIds = _resolveUserMemberIds(trip, userId);

      bool matchedTransfer = false;
      for (final transfer in summary.simplifiedSettlements) {
        if (transfer.isSettled || transfer.amountInPaise <= 0) continue;
        final isPayer = userMemberIds.contains(transfer.fromMemberId);
        final isRecipient = userMemberIds.contains(transfer.toMemberId);
        if (!isPayer && !isRecipient) continue;

        matchedTransfer = true;
        final otherMemberId = isPayer ? transfer.toMemberId : transfer.fromMemberId;
        final otherMember = _findMember(trip, otherMemberId);
        final fallbackName = isPayer
            ? (transfer.recipientName ?? 'Trip Member')
            : (transfer.payerName ?? 'Trip Member');

        items.add(
          _CrossTripBalanceItem(
            trip: trip,
            summary: summary,
            transfer: transfer,
            otherName: otherMember?.displayName ?? fallbackName,
            otherAvatarUrl: otherMember?.avatarUrl,
            amountInPaise: transfer.amountInPaise,
            userOwesOther: isPayer,
          ),
        );
      }

      if (!matchedTransfer && tripNet != 0) {
        items.add(
          _CrossTripBalanceItem(
            trip: trip,
            summary: summary,
            transfer: null,
            otherName: trip.name,
            otherAvatarUrl: null,
            amountInPaise: tripNet.abs(),
            userOwesOther: tripNet < 0,
          ),
        );
      }
    }

    // Show things you owe first so one-tap settling is immediate, then largest amounts.
    items.sort((a, b) {
      if (a.userOwesOther != b.userOwesOther) {
        return a.userOwesOther ? -1 : 1;
      }
      return b.amountInPaise.compareTo(a.amountInPaise);
    });

    final netPaise = totalOwedToUser - totalUserOwes;
    final defaultCurrency =
        homeVm.trips.isNotEmpty ? homeVm.trips.first.currencyCode : 'INR';
    final bg = isDark ? AppColors.darkBackground : AppColors.canvasBackground;
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkSecondary =
        isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    return Container(
      color: bg,
      child: RefreshIndicator(
        color: AppColors.rauschPrimary,
        onRefresh: () async {
          if (userId.isNotEmpty) {
            await homeVm.refresh(userId);
          }
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
          children: [
            Text(
              'Balances',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Your summary across all active and past trips',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 20),

            // Hero Net Summary Card
            _buildHeroNetCard(
              isDark: isDark,
              netPaise: netPaise,
              totalOwedToUser: totalOwedToUser,
              totalUserOwes: totalUserOwes,
              currencyCode: defaultCurrency,
            ),

            const SizedBox(height: 24),

            if (items.isEmpty)
              _buildAllSettledEmptyState(isDark: isDark)
            else ...[
              Text(
                items.length == 1
                    ? '1 pending balance'
                    : '${items.length} pending balances',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: inkSecondary,
                ),
              ),
              const SizedBox(height: 12),
              for (int i = 0; i < items.length; i++) ...[
                _buildBalanceItemCard(
                  context,
                  item: items[i],
                  userId: userId,
                  homeVm: homeVm,
                  isDark: isDark,
                ),
                const SizedBox(height: 14),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeroNetCard({
    required bool isDark,
    required int netPaise,
    required int totalOwedToUser,
    required int totalUserOwes,
    required String currencyCode,
  }) {
    final surface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkMuted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    final String headlineLabel;
    final Color headlineColor;
    if (netPaise > 0) {
      headlineLabel = "You're owed overall";
      headlineColor =
          isDark ? AppColors.positiveGreenDark : AppColors.airbnbSuccess;
    } else if (netPaise < 0) {
      headlineLabel = 'You owe overall';
      headlineColor = AppColors.rauschPrimary;
    } else {
      headlineLabel = 'All settled up';
      headlineColor =
          isDark ? AppColors.positiveGreenDark : AppColors.airbnbSuccess;
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border, width: 1),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headlineLabel,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: inkMuted,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: KithRollingCurrencyText(
              netPaise == 0
                  ? CurrencyFormatter.formatPaise(0, currencyCode: currencyCode)
                  : '${netPaise > 0 ? '+' : '-'}${CurrencyFormatter.formatPaise(netPaise.abs(), currencyCode: currencyCode)}',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.8,
                color: headlineColor,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Divider(
            height: 1,
            color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Owed to you',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: inkMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      CurrencyFormatter.formatPaise(
                        totalOwedToUser,
                        currencyCode: currencyCode,
                      ),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: totalOwedToUser > 0
                            ? (isDark
                                ? AppColors.positiveGreenDark
                                : AppColors.airbnbSuccess)
                            : inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 1,
                height: 32,
                color:
                    isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'You owe',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: inkMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        CurrencyFormatter.formatPaise(
                          totalUserOwes,
                          currencyCode: currencyCode,
                        ),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: totalUserOwes > 0
                              ? AppColors.rauschPrimary
                              : inkPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceItemCard(
    BuildContext context, {
    required _CrossTripBalanceItem item,
    required String userId,
    required HomeViewModel homeVm,
    required bool isDark,
  }) {
    final surface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkMuted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;
    final green = isDark ? AppColors.positiveGreenDark : AppColors.airbnbSuccess;

    final formattedAmount = CurrencyFormatter.formatPaise(
      item.amountInPaise,
      currencyCode: item.trip.currencyCode,
    );

    final String titleText = item.transfer == null
        ? (item.userOwesOther ? 'You owe in ${item.trip.name}' : "You're owed in ${item.trip.name}")
        : (item.userOwesOther
            ? 'You owe ${item.otherName}'
            : '${item.otherName} owes you');

    return TactilePressable(
      pressedScale: 0.98,
      onTap: () => context.push('/trip/${item.trip.id}'),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: border, width: 1),
          boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
        ),
        child: Row(
          children: [
            item.transfer != null
                ? MemberAvatar(
                    name: item.otherName,
                    avatarUrl: item.otherAvatarUrl,
                    size: 44,
                  )
                : Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkSurfaceSubtle
                          : AppColors.canvasBackground,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      item.trip.emoji.isNotEmpty ? item.trip.emoji : '🏝️',
                      style: const TextStyle(fontSize: 20),
                    ),
                  ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titleText,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                      letterSpacing: -0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceSubtle
                                : AppColors.canvasBackground,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            '${item.trip.emoji} ${item.trip.name}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: inkMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formattedAmount,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: item.userOwesOther ? AppColors.rauschPrimary : green,
                  ),
                ),
                const SizedBox(height: 6),
                if (item.userOwesOther)
                  TactilePressable(
                    pressedScale: 0.95,
                    semanticsLabel: 'Settle up',
                    onTap: () => _openSettleSheet(
                      context,
                      trip: item.trip,
                      summary: item.summary,
                      userId: userId,
                      homeVm: homeVm,
                    ),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.rauschPrimary,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: const Text(
                        'Settle up',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkSurfaceSubtle
                          : AppColors.canvasBackground,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      'View trip',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: inkMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAllSettledEmptyState({required bool isDark}) {
    final surface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkMuted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border, width: 1),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isDark
                  ? AppColors.darkSurfaceSubtle
                  : const Color(0xFFE8F5E9),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.check_rounded,
              size: 28,
              color:
                  isDark ? AppColors.positiveGreenDark : AppColors.airbnbSuccess,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'All squared up',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: inkPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'No pending balances across any of your trips.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: inkMuted,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSettleSheet(
    BuildContext context, {
    required Trip trip,
    required BalanceSummary summary,
    required String userId,
    required HomeViewModel homeVm,
  }) async {
    HapticHelper.light();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    ExpenseRepository? expenseRepo;
    try {
      expenseRepo = context.read<ExpenseRepository>();
    } catch (_) {}

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
        child: Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkBackground : AppColors.cardSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: SettlementSheet(
              trip: trip,
              balanceSummary: summary,
              currentUserId: userId,
              onRecordTransfer: (
                fromId,
                toId,
                amountPaise, {
                paymentReference,
                recipientUpiId,
                fromName,
                toName,
                paymentStatus,
              }) async {
                if (expenseRepo == null) return;
                await expenseRepo.recordSettlement(
                  tripId: trip.id,
                  fromMemberId: fromId,
                  toMemberId: toId,
                  amountInPaise: amountPaise,
                  paymentReference: paymentReference,
                  recipientUpiId: recipientUpiId,
                  fromName: fromName,
                  toName: toName,
                  paymentStatus: paymentStatus ?? 'marked_paid',
                  tripName: trip.name,
                );
                if (userId.isNotEmpty) {
                  await homeVm.refresh(userId);
                }
              },
              onMarkSettled: () {
                if (userId.isNotEmpty) {
                  homeVm.refresh(userId);
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  static Set<String> _resolveUserMemberIds(Trip trip, String userId) {
    final ids = <String>{userId};
    for (final m in trip.members) {
      if (m.userId == userId || m.id == userId) {
        ids.add(m.id);
        if (m.userId.isNotEmpty) ids.add(m.userId);
        if (m.mergedIntoMemberId != null && m.mergedIntoMemberId!.isNotEmpty) {
          ids.add(m.mergedIntoMemberId!);
        }
      }
    }
    for (final m in trip.members) {
      if (m.mergedIntoMemberId != null && ids.contains(m.mergedIntoMemberId)) {
        ids.add(m.id);
        if (m.userId.isNotEmpty) ids.add(m.userId);
      }
    }
    return ids;
  }

  static TripMember? _findMember(Trip trip, String memberId) {
    for (final m in trip.members) {
      if (m.id == memberId || m.userId == memberId) {
        return m;
      }
    }
    return null;
  }
}

class _CrossTripBalanceItem {
  final Trip trip;
  final BalanceSummary summary;
  final SettlementTransaction? transfer;
  final String otherName;
  final String? otherAvatarUrl;
  final int amountInPaise;
  final bool userOwesOther;

  const _CrossTripBalanceItem({
    required this.trip,
    required this.summary,
    required this.transfer,
    required this.otherName,
    required this.otherAvatarUrl,
    required this.amountInPaise,
    required this.userOwesOther,
  });
}
