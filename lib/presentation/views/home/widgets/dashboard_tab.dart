import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/design_system/kith_responsive.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/shimmer_skeleton.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../data/repositories/trip_repository.dart';
import '../../../../data/services/local_storage_service.dart';
import '../../../../domain/models/trip.dart';
import '../../../viewmodels/auth_viewmodel.dart';
import '../../../viewmodels/home_viewmodel.dart';
import '../../payment/payment_verification_view.dart';
import '../../trip/widgets/trip_payments_tab.dart';

/// World-Class Responsive & Collapsible Kith Home Screen (`DashboardTab`):
/// - Pinned collapsible `SliverAppBar` header with live net balance chip when scrolled
/// - Collapsible `"Action Needed"` stack (1-tap Payment Verification + Reopen Requests)
/// - Editorial Obsidian-Teal Unified Net Balance Hero Card with Receive/Owe ratio bar
/// - Responsive Quick Actions (2x2 on <360dp compact phones, 4-up row on >=360dp)
/// - Active Trip Spotlight with instant `+ Expense`, `Settle`, and `QR Sync` pills
/// - Collapsible `"Your Trips"` & `"Past & Completed"` sections (2-column grid on tablets)
class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  final Set<String> _busyIds = <String>{};
  bool? _paymentsHistoryExpanded;
  bool _actionsExpanded = true;

  Future<void> _handleConfirmReceived(
    Map<String, dynamic> req,
    String userId,
  ) async {
    final settlementId = (req['settlementId'] ?? req['id'] ?? '').toString();
    final verificationId = (req['id'] ?? 'pvr_$settlementId').toString();
    final tripId = (req['tripId'] ?? '').toString();
    if (settlementId.isEmpty || _busyIds.contains(settlementId)) return;

    setState(() => _busyIds.add(settlementId));
    try {
      final expenseRepo =
          Provider.of<ExpenseRepository?>(context, listen: false);
      final storage = Provider.of<LocalStorageService?>(context, listen: false);
      final homeVm = Provider.of<HomeViewModel?>(context, listen: false);

      if (expenseRepo != null && tripId.isNotEmpty) {
        await expenseRepo.confirmSettlementVerification(
          tripId: tripId,
          verificationId: verificationId,
          settlementId: settlementId,
          payerName: req['payerName']?.toString(),
          receiverName: req['receiverName']?.toString(),
          amountInPaise: (req['amountInPaise'] as num?)?.toInt(),
        );
      } else if (storage != null) {
        await storage.updatePaymentVerificationStatus(
          verificationId,
          'confirmed',
        );
      }

      PaymentVerificationView.markResolvedByIds(
        verificationId: verificationId,
        settlementId: settlementId,
        status: 'confirmed',
      );

      if (mounted && homeVm != null) {
        await homeVm.loadTrips(userId);
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(settlementId));
      }
    }
  }

  Future<void> _handleMarkNotReceived(
    Map<String, dynamic> req,
    String userId,
  ) async {
    final settlementId = (req['settlementId'] ?? req['id'] ?? '').toString();
    final verificationId = (req['id'] ?? 'pvr_$settlementId').toString();
    final tripId = (req['tripId'] ?? '').toString();
    if (settlementId.isEmpty || _busyIds.contains(settlementId)) return;

    setState(() => _busyIds.add(settlementId));
    try {
      final expenseRepo =
          Provider.of<ExpenseRepository?>(context, listen: false);
      final storage = Provider.of<LocalStorageService?>(context, listen: false);
      final homeVm = Provider.of<HomeViewModel?>(context, listen: false);

      if (expenseRepo != null && tripId.isNotEmpty) {
        await expenseRepo.disputeSettlementVerification(
          tripId: tripId,
          verificationId: verificationId,
          settlementId: settlementId,
          payerName: req['payerName']?.toString(),
          receiverName: req['receiverName']?.toString(),
          amountInPaise: (req['amountInPaise'] as num?)?.toInt(),
          reason: 'Marked not received on Home',
        );
      } else if (storage != null) {
        await storage.updatePaymentVerificationStatus(
          verificationId,
          'disputed',
        );
      }

      PaymentVerificationView.markResolvedByIds(
        verificationId: verificationId,
        settlementId: settlementId,
        status: 'disputed',
      );

      if (mounted && homeVm != null) {
        await homeVm.loadTrips(userId);
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(settlementId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authVm = context.watch<AuthViewModel>();
    final homeVm = context.watch<HomeViewModel>();
    final storage = context.watch<LocalStorageService>();
    final user = authVm.currentUser;
    final userId = user?.id ?? '';

    final trips = homeVm.trips;
    final activeTrips = trips
        .where(
          (t) =>
              (t.lifecycleState.isActive || t.lifecycleState.isCompleting) &&
              !t.isDeletedByCreator,
        )
        .toList();
    final pastTrips = trips
        .where(
          (t) =>
              !t.lifecycleState.isActive &&
              !t.lifecycleState.isCompleting &&
              !t.isDeletedByCreator,
        )
        .toList();

    int totalOwedToUser = 0;
    int totalUserOwes = 0;
    for (final trip in trips) {
      final bal = homeVm.tripBalances[trip.id];
      final net = bal?.currentUserNetBalanceInPaise ?? 0;
      if (net > 0) {
        totalOwedToUser += net;
      } else if (net < 0) {
        totalUserOwes += net.abs();
      }
    }
    final netBalanceInPaise = totalOwedToUser - totalUserOwes;

    final pendingVerifications = storage.getSavedPaymentVerifications().where((v) {
      final status = (v['status'] ?? '').toString().toLowerCase();
      final receiverUid = v['receiverUserId']?.toString();
      final isForMe = receiverUid == null || receiverUid == userId;
      return isForMe &&
          (status == 'pending_verification' ||
              status == 'marked_paid' ||
              status == 'proof_submitted');
    }).toList();

    final savedNotifications = storage.getSavedNotifications();
    final unreadNotifCount =
        savedNotifications.where((n) => n['isRead'] != true).length;

    final pendingReopenAlerts = savedNotifications.where((n) {
      final subtype =
          (n['subtype'] ?? n['type'] ?? '').toString().toUpperCase();
      return n['isRead'] != true &&
          (subtype.contains('REOPEN') ||
              subtype.contains('COMPLETION_REQUEST'));
    }).toList();

    final hasConfiguredPayment = storage.hasPaymentMethodConfigured();
    final isPromptDismissed = storage.isPaymentPromptDismissed();
    final totalActionCount =
        pendingVerifications.length + pendingReopenAlerts.length;

    final firstName = (user?.displayName ?? 'Traveler')
        .trim()
        .split(RegExp(r'\s+'))
        .first;

    final canvasBg = isDark ? const Color(0xFF0B1117) : const Color(0xFFF8FAFC);
    final hPad = context.kithHorizontalPadding;

    return Container(
      color: canvasBg,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: KithBreakpoints.maxContentWidth,
          ),
          child: RefreshIndicator(
            color: const Color(0xFF0D9488),
            onRefresh: () async {
              if (user != null) {
                await homeVm.refresh(user.id);
              }
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // 1. Pinned Collapsible SliverAppBar Header
                _buildCollapsibleSliverHeader(
                  context: context,
                  canvasBg: canvasBg,
                  hPad: hPad,
                  firstName: firstName,
                  actionCount: totalActionCount,
                  unreadCount: unreadNotifCount,
                  netBalanceInPaise: netBalanceInPaise,
                  isDark: isDark,
                ),

                SliverPadding(
                  padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 96),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      if (homeVm.isLoading && trips.isEmpty) ...[
                        _buildLoadingSkeleton(),
                      ] else ...[
                        // 1. Current / Latest Trip Hero Card
                        if (activeTrips.isNotEmpty || pastTrips.isNotEmpty) ...[
                          Builder(
                            builder: (context) {
                              final latestTrip =
                                  activeTrips.firstOrNull ?? pastTrips.first;
                              return _buildActiveTripSpotlight(
                                context: context,
                                trip: latestTrip,
                                isActiveTrip: activeTrips.isNotEmpty,
                                netPaise: homeVm
                                        .tripBalances[latestTrip.id]
                                        ?.currentUserNetBalanceInPaise ??
                                    0,
                                totalSpendPaise:
                                    homeVm.tripTotalsPaise[latestTrip.id] ?? 0,
                                isDark: isDark,
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                        ] else ...[
                          _buildEmptyTripsCard(context, isDark),
                          const SizedBox(height: 12),
                        ],

                        // 2. Compact Overall Net Balance Strip (replaces bulky balance card)
                        if (trips.isNotEmpty) ...[
                          _buildCompactNetBalanceStrip(
                            context: context,
                            tripCount: trips.length,
                            netBalanceInPaise: netBalanceInPaise,
                            totalOwedToUser: totalOwedToUser,
                            totalUserOwes: totalUserOwes,
                            isDark: isDark,
                          ),
                          const SizedBox(height: 12),
                        ],

                        // 3. Collapsible "Payments & History" Bar (inline confirmations + recent history)
                        _buildCollapsiblePaymentsHistoryBar(
                          context: context,
                          trips: trips,
                          pendingVerifications: pendingVerifications,
                          storage: storage,
                          userId: userId,
                          isDark: isDark,
                        ),
                        const SizedBox(height: 14),

                        // 4. Priority Reopen / Completion Alerts (only when present)
                        if (pendingReopenAlerts.isNotEmpty) ...[
                          _buildCollapsibleActionNeeded(
                            context: context,
                            pendingVerifications: const [],
                            reopenAlerts: pendingReopenAlerts,
                            storage: storage,
                            userId: userId,
                            isDark: isDark,
                          ),
                          const SizedBox(height: 12),
                        ],

                        if (!hasConfiguredPayment && !isPromptDismissed) ...[
                          _buildCompactUpiStrip(context, storage, isDark),
                          const SizedBox(height: 14),
                        ],

                        // 5. Bottom Quick Access Bar
                        _buildQuickAccessSection(
                          context: context,
                          activeTrip: activeTrips.firstOrNull ?? trips.firstOrNull,
                          hasPendingPayments: pendingVerifications.isNotEmpty,
                          isDark: isDark,
                        ),
                      ],
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsibleSliverHeader({
    required BuildContext context,
    required Color canvasBg,
    required double hPad,
    required String firstName,
    required int actionCount,
    required int unreadCount,
    required int netBalanceInPaise,
    required bool isDark,
  }) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final String miniChipText;
    final Color miniChipColor;
    if (netBalanceInPaise > 0) {
      miniChipText = '+${CurrencyFormatter.formatPaise(netBalanceInPaise)}';
      miniChipColor = const Color(0xFF16A34A);
    } else if (netBalanceInPaise < 0) {
      miniChipText =
          '-${CurrencyFormatter.formatPaise(netBalanceInPaise.abs())}';
      miniChipColor = const Color(0xFFDC2626);
    } else {
      miniChipText = 'Settled';
      miniChipColor = const Color(0xFF0D9488);
    }

    return SliverAppBar(
      pinned: true,
      floating: false,
      elevation: 0,
      scrolledUnderElevation: 1.5,
      surfaceTintColor: Colors.transparent,
      backgroundColor: canvasBg,
      automaticallyImplyLeading: false,
      expandedHeight: 84,
      toolbarHeight: 62,
      titleSpacing: hPad,
      title: LayoutBuilder(
        builder: (context, constraints) {
          return Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Hi, $firstName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: context.isCompactPhone ? 22 : 26,
                              fontWeight: FontWeight.w800,
                              color: ink,
                              letterSpacing: -0.6,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: miniChipColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            miniChipText,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: miniChipColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      actionCount == 0
                          ? 'Everything settled'
                          : '$actionCount pending ${actionCount == 1 ? 'action needs' : 'actions need'} your review',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: actionCount > 0 ? const Color(0xFF0D9488) : muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _CircleHeaderButton(
                buttonKey: const Key('home_quick_qr_btn'),
                icon: Icons.qr_code_scanner_rounded,
                isDark: isDark,
                onTap: () {
                  HapticHelper.light();
                  context.push('/join');
                },
              ),
              const SizedBox(width: 8),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _CircleHeaderButton(
                    buttonKey: const Key('home_notifications_btn'),
                    icon: Icons.notifications_none_rounded,
                    isDark: isDark,
                    onTap: () {
                      HapticHelper.light();
                      context.push('/notifications');
                    },
                  ),
                  if (unreadCount > 0)
                    Positioned(
                      right: 2,
                      top: 2,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D9488),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCollapsibleActionNeeded({
    required BuildContext context,
    required List<Map<String, dynamic>> pendingVerifications,
    required List<Map<String, dynamic>> reopenAlerts,
    required LocalStorageService storage,
    required String userId,
    required bool isDark,
  }) {
    final total = pendingVerifications.length + reopenAlerts.length;
    final cards = <Widget>[];

    for (final v in pendingVerifications.take(2)) {
      cards.add(
        _buildPaymentConfirmationActionCard(
          context: context,
          v: v,
          userId: userId,
          isDark: isDark,
        ),
      );
    }

    if (cards.length < 2) {
      for (final alert in reopenAlerts.take(2 - cards.length)) {
        cards.add(
          _buildReopenAlertActionCard(
            context: context,
            alert: alert,
            storage: storage,
            isDark: isDark,
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCollapsibleSectionHeader(
          toggleKey: const Key('home_action_needed_toggle'),
          title: 'Action Needed',
          count: total,
          isExpanded: _actionsExpanded,
          trailingLabel: total > 2 ? 'View all ($total)' : null,
          onTrailingTap: () => context.push('/notifications'),
          onToggle: () => setState(() => _actionsExpanded = !_actionsExpanded),
          isDark: isDark,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: !_actionsExpanded
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    children: cards
                        .map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: c,
                          ),
                        )
                        .toList(),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCollapsibleSectionHeader({
    required Key toggleKey,
    required String title,
    required int count,
    required bool isExpanded,
    String? trailingLabel,
    VoidCallback? onTrailingTap,
    required VoidCallback onToggle,
    required bool isDark,
  }) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            key: toggleKey,
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0D9488),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: isExpanded ? 0.0 : -0.25,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (trailingLabel != null && onTrailingTap != null)
          GestureDetector(
            onTap: onTrailingTap,
            child: Text(
              trailingLabel,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0D9488),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPaymentConfirmationActionCard({
    required BuildContext context,
    required Map<String, dynamic> v,
    required String userId,
    required bool isDark,
  }) {
    final settlementId = (v['settlementId'] ?? v['id'] ?? '').toString();
    final payerName = (v['payerName'] ?? 'A friend').toString();
    final tripName = (v['tripName'] ?? 'Trip').toString();
    final amountInPaise = (v['amountInPaise'] as num?)?.toInt() ?? 0;
    final formatted = CurrencyFormatter.formatPaise(amountInPaise);
    final proofUrl = v['proofImageUrl']?.toString();
    final isBusy = _busyIds.contains(settlementId);

    return Container(
      key: Key('home_action_payment_card_$settlementId'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF0D9488), width: 1.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'PAYMENT CONFIRMATION',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0D9488),
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  tripName,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$payerName says they paid you $formatted',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  key: Key('home_action_received_$settlementId'),
                  onPressed: isBusy
                      ? null
                      : () => _handleConfirmReceived(v, userId),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Received ✓',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: Key('home_action_not_received_$settlementId'),
                  onPressed: isBusy
                      ? null
                      : () => _handleMarkNotReceived(v, userId),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFEF2F2),
                    foregroundColor: const Color(0xFFDC2626),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Not Received',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (proofUrl != null && proofUrl.isNotEmpty) ...[
                const SizedBox(width: 6),
                IconButton(
                  key: Key('home_action_proof_$settlementId'),
                  tooltip: 'Proof',
                  onPressed: () => showPaymentProofViewer(
                    context,
                    proofImageUrl: proofUrl,
                    title: '$payerName paid $formatted',
                  ),
                  icon: const Icon(
                    Icons.receipt_long_rounded,
                    color: Color(0xFF0D9488),
                    size: 20,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReopenAlertActionCard({
    required BuildContext context,
    required Map<String, dynamic> alert,
    required LocalStorageService storage,
    required bool isDark,
  }) {
    final title = (alert['title'] ?? 'Trip Reopen Request').toString();
    final desc = (alert['description'] ?? '').toString();
    final tripId = alert['tripId']?.toString();
    final notifId = alert['id']?.toString();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2B2314) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD97706), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
            ),
          ),
          if (desc.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              desc,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              ElevatedButton(
                onPressed: () async {
                  if (tripId != null && tripId.isNotEmpty) {
                    try {
                      final tripRepo = context.read<TripRepository>();
                      await tripRepo.reopenTrip(tripId);
                    } catch (_) {}
                  }
                  if (notifId != null) {
                    await storage.markNotificationAsRead(notifId);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0D9488),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Approve / Reopen',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () async {
                  if (notifId != null) {
                    await storage.markNotificationAsRead(notifId);
                  }
                },
                child: const Text(
                  'Dismiss',
                  style: TextStyle(color: Color(0xFF64748B)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCompactUpiStrip(
    BuildContext context,
    LocalStorageService storage,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.bolt_rounded, size: 18, color: Color(0xFF0D9488)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Add UPI ID for 1-tap payouts',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
              ),
            ),
          ),
          GestureDetector(
            onTap: () => context.push('/payment-methods'),
            child: const Text(
              'Set up ->',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0D9488),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => storage.dismissPaymentPrompt(),
            child: const Icon(
              Icons.close_rounded,
              size: 16,
              color: Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactNetBalanceStrip({
    required BuildContext context,
    required int tripCount,
    required int netBalanceInPaise,
    required int totalOwedToUser,
    required int totalUserOwes,
    required bool isDark,
  }) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final Color netColor;
    final String netLabel;
    if (netBalanceInPaise > 0) {
      netColor = const Color(0xFF16A34A);
      netLabel = '+${CurrencyFormatter.formatPaise(netBalanceInPaise)}';
    } else if (netBalanceInPaise < 0) {
      netColor = const Color(0xFFDC2626);
      netLabel = '-${CurrencyFormatter.formatPaise(netBalanceInPaise.abs())}';
    } else {
      netColor = const Color(0xFF0D9488);
      netLabel = 'Settled';
    }

    return Container(
      key: const Key('home_compact_net_strip'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(Icons.account_balance_wallet_outlined, size: 17, color: netColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Overall across $tripCount ${tripCount == 1 ? 'trip' : 'trips'}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'Get ${CurrencyFormatter.formatPaise(totalOwedToUser)} • Owe ${CurrencyFormatter.formatPaise(totalUserOwes)}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: netColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              netLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: netColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsiblePaymentsHistoryBar({
    required BuildContext context,
    required List<Trip> trips,
    required List<Map<String, dynamic>> pendingVerifications,
    required LocalStorageService storage,
    required String userId,
    required bool isDark,
  }) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final tripNames = <String, String>{
      for (final t in trips) t.id: t.name,
    };
    final memberNamesByTrip = <String, Map<String, String>>{
      for (final t in trips)
        t.id: {
          for (final m in t.members) ...{
            m.id: m.displayName,
            if (m.userId.isNotEmpty) m.userId: m.displayName,
          },
        },
    };

    final historyItems = <Map<String, dynamic>>[];
    for (final trip in trips) {
      final settlements = storage.getSavedTripSettlements(trip.id);
      for (final s in settlements) {
        historyItems.add({
          ...s,
          '_tripId': trip.id,
          '_tripName': trip.name,
        });
      }
    }
    historyItems.sort((a, b) {
      final aDate = DateTime.tryParse(
            (a['confirmedAt'] ?? a['createdAt'] ?? '').toString(),
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final bDate = DateTime.tryParse(
            (b['confirmedAt'] ?? b['createdAt'] ?? '').toString(),
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return bDate.compareTo(aDate);
    });
    final recentHistory = historyItems.take(5).toList();
    final isExpanded =
        _paymentsHistoryExpanded ?? pendingVerifications.isNotEmpty;
    final pendingCount = pendingVerifications.length;
    final totalBadgeCount = pendingCount + recentHistory.length;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: pendingCount > 0
              ? const Color(0xFF0D9488).withValues(alpha: 0.45)
              : border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('home_payments_history_toggle'),
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              HapticHelper.light();
              setState(() {
                _paymentsHistoryExpanded = !isExpanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.receipt_long_rounded,
                      size: 17,
                      color: Color(0xFF0D9488),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Payments & History',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                        Text(
                          pendingCount > 0
                              ? '$pendingCount payment${pendingCount == 1 ? '' : 's'} waiting for your confirmation'
                              : (recentHistory.isEmpty
                                  ? 'Confirmations & recent settlements'
                                  : '${recentHistory.length} recent settlement${recentHistory.length == 1 ? '' : 's'}'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: pendingCount > 0
                                ? const Color(0xFFD97706)
                                : muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (pendingCount > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD97706).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$pendingCount to confirm',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFD97706),
                        ),
                      ),
                    )
                  else if (totalBadgeCount > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$totalBadgeCount',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0D9488),
                        ),
                      ),
                    ),
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0.0,
                    duration: reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: !isExpanded
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Divider(height: 1, color: border),
                        const SizedBox(height: 10),
                        if (pendingVerifications.isNotEmpty) ...[
                          for (final v in pendingVerifications.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _buildPaymentConfirmationActionCard(
                                context: context,
                                v: v,
                                userId: userId,
                                isDark: isDark,
                              ),
                            ),
                        ],
                        if (recentHistory.isNotEmpty) ...[
                          if (pendingVerifications.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2, bottom: 6),
                              child: Text(
                                'RECENT HISTORY',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: muted,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          for (final s in recentHistory)
                            _buildCompactHistoryRow(
                              context: context,
                              settlement: s,
                              tripName: (s['_tripName'] ??
                                      tripNames[s['tripId']] ??
                                      'Trip')
                                  .toString(),
                              memberNames:
                                  memberNamesByTrip[s['_tripId']] ?? const {},
                              isDark: isDark,
                            ),
                        ] else if (pendingVerifications.isEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'No pending confirmations or payment history yet.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: muted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactHistoryRow({
    required BuildContext context,
    required Map<String, dynamic> settlement,
    required String tripName,
    required Map<String, String> memberNames,
    required bool isDark,
  }) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final fromId = (settlement['fromMemberId'] ?? '').toString();
    final toId = (settlement['toMemberId'] ?? '').toString();
    final fromName = (settlement['payerName'] ?? memberNames[fromId] ?? 'Member')
        .toString();
    final toName =
        (settlement['receiverName'] ?? memberNames[toId] ?? 'Member')
            .toString();
    final amountPaise = (settlement['amountInPaise'] as num?)?.toInt() ?? 0;
    final status = (settlement['status'] ?? '').toString().toLowerCase();
    final tripId =
        (settlement['_tripId'] ?? settlement['tripId'] ?? '').toString();
    final settlementId = (settlement['id'] ?? '').toString();

    final String statusLabel;
    final Color statusColor;
    if (status == 'confirmed' ||
        status == 'confirmed_received' ||
        settlement['isSettled'] == true) {
      statusLabel = 'Confirmed';
      statusColor = const Color(0xFF16A34A);
    } else if (status == 'disputed' || status == 'not_received_disputed') {
      statusLabel = 'Disputed';
      statusColor = const Color(0xFFDC2626);
    } else {
      statusLabel = 'Pending';
      statusColor = const Color(0xFFD97706);
    }

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: tripId.isEmpty
          ? null
          : () => context.push(
                '/trip/$tripId?tab=payments${settlementId.isNotEmpty ? '&settlementId=$settlementId' : ''}',
              ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$fromName → $toName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  Text(
                    tripName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  CurrencyFormatter.formatPaise(amountPaise),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: statusColor,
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

  Widget _buildQuickAccessSection({
    required BuildContext context,
    required Trip? activeTrip,
    required bool hasPendingPayments,
    required bool isDark,
  }) {
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            'QUICK ACCESS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: muted,
              letterSpacing: 0.7,
            ),
          ),
        ),
        _buildResponsiveQuickActions(
          context: context,
          activeTrip: activeTrip,
          hasPendingPayments: hasPendingPayments,
          isDark: isDark,
        ),
      ],
    );
  }

  Widget _buildResponsiveQuickActions({
    required BuildContext context,
    required Trip? activeTrip,
    required bool hasPendingPayments,
    required bool isDark,
  }) {
    final pills = [
      _QuickActionPill(
        pillKey: const Key('home_qa_add_expense'),
        icon: Icons.add_rounded,
        label: '+ Expense',
        isPrimary: true,
        isDark: isDark,
        onTap: () {
          if (activeTrip != null) {
            context.push('/trip/${activeTrip.id}/add-expense');
          } else {
            context.push('/create-trip');
          }
        },
      ),
      _QuickActionPill(
        pillKey: const Key('home_qa_new_trip'),
        icon: Icons.flight_takeoff_rounded,
        label: '+ New Trip',
        isDark: isDark,
        onTap: () => context.push('/create-trip'),
      ),
      _QuickActionPill(
        pillKey: const Key('home_qa_scan_qr'),
        icon: Icons.tag_rounded,
        label: 'Join Code',
        isDark: isDark,
        onTap: () => context.push('/join'),
      ),
      _QuickActionPill(
        pillKey: const Key('home_qa_payments'),
        icon: Icons.qr_code_scanner_rounded,
        label: 'Scan QR',
        showBadgeDot: hasPendingPayments,
        isDark: isDark,
        onTap: () => context.push('/qr-scanner'),
      ),
    ];

    if (context.isCompactPhone) {
      return Column(
        children: [
          Row(
            children: [
              Expanded(child: pills[0]),
              const SizedBox(width: 8),
              Expanded(child: pills[1]),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: pills[2]),
              const SizedBox(width: 8),
              Expanded(child: pills[3]),
            ],
          ),
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: pills[0]),
        const SizedBox(width: 8),
        Expanded(child: pills[1]),
        const SizedBox(width: 8),
        Expanded(child: pills[2]),
        const SizedBox(width: 8),
        Expanded(child: pills[3]),
      ],
    );
  }

  Widget _buildActiveTripSpotlight({
    required BuildContext context,
    required Trip trip,
    bool isActiveTrip = true,
    required int netPaise,
    required int totalSpendPaise,
    required bool isDark,
  }) {
    final cardBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    return Container(
      key: Key('home_active_spotlight_${trip.id}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF0D9488).withValues(alpha: 0.35),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isActiveTrip ? 'CURRENT TRIP' : 'LATEST TRIP',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0D9488),
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${trip.members.length} members',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: () => context.push('/trip/${trip.id}'),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    trip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF94A3B8),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Total spend ${CurrencyFormatter.formatPaise(totalSpendPaise)}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: border),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _SpotlightMiniBtn(
                icon: Icons.add_rounded,
                label: 'Add Expense',
                accent: const Color(0xFF0D9488),
                onTap: () => context.push('/trip/${trip.id}/add-expense'),
              ),
              _SpotlightMiniBtn(
                icon: Icons.account_balance_wallet_outlined,
                label: 'Settle',
                accent: const Color(0xFF0F172A),
                onTap: () => context.push('/trip/${trip.id}'),
              ),
              _SpotlightMiniBtn(
                icon: Icons.qr_code_scanner_rounded,
                label: 'QR Sync',
                accent: const Color(0xFF0D9488),
                onTap: () => context.push('/trip/${trip.id}'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyTripsCard(BuildContext context, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.explore_outlined,
            size: 36,
            color: Color(0xFF0D9488),
          ),
          const SizedBox(height: 10),
          Text(
            'No trips yet',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Start a new trip or scan a friend QR to join.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingSkeleton() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ShimmerSkeleton(
          height: 152,
          borderRadius: BorderRadius.all(Radius.circular(22)),
        ),
        SizedBox(height: 14),
        ShimmerSkeleton(
          height: 68,
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        SizedBox(height: 18),
        ShimmerSkeleton(
          height: 124,
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
      ],
    );
  }
}

class _SpotlightMiniBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  const _SpotlightMiniBtn({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactilePressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: accent),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleHeaderButton extends StatelessWidget {
  final Key buttonKey;
  final IconData icon;
  final bool isDark;
  final VoidCallback onTap;

  const _CircleHeaderButton({
    required this.buttonKey,
    required this.icon,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactilePressable(
      key: buttonKey,
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF),
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          ),
        ),
        child: Icon(
          icon,
          size: 20,
          color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  final Key pillKey;
  final IconData icon;
  final String label;
  final bool isPrimary;
  final bool showBadgeDot;
  final bool isDark;
  final VoidCallback onTap;

  const _QuickActionPill({
    required this.pillKey,
    required this.icon,
    required this.label,
    this.isPrimary = false,
    this.showBadgeDot = false,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isPrimary
        ? const Color(0xFF0D9488)
        : (isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF));
    final fg = isPrimary
        ? Colors.white
        : (isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A));

    return TactilePressable(
      key: pillKey,
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(16),
              border: isPrimary
                  ? null
                  : Border.all(
                      color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                    ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 19, color: fg),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (showBadgeDot)
            Positioned(
              right: 6,
              top: 6,
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFF0D9488),
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
