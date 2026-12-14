import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../data/repositories/trip_repository.dart';
import '../../../../data/services/local_storage_service.dart';
import '../../../../domain/models/trip.dart';
import '../../../viewmodels/auth_viewmodel.dart';
import '../../../viewmodels/home_viewmodel.dart';
import '../../payment/payment_verification_view.dart';
import '../../trip/widgets/trip_payments_tab.dart';

/// Redesigned Kith Home Screen (`DashboardTab`) with Wise / Apple HIG / Airbnb craft:
/// 1. Clean Top Header Bar (`Hi, [FirstName]` + Quick QR + Notifications Bell)
/// 2. Priority `"Action Needed"` Stack (1-tap Payment Verification + Reopen Requests + UPI Strip)
/// 3. Unified Cross-Trip Net Balance Hero Card
/// 4. 4 Thumb-Friendly Quick Action Pills (`+ Expense`, `+ New Trip`, `Scan QR`, `Payments`)
/// 5. Active & Recent Trips List (`Your Trips` + `Past & Deleted`)
class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  final Set<String> _busyIds = <String>{};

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
      final expenseRepo = Provider.of<ExpenseRepository?>(context, listen: false);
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
      final expenseRepo = Provider.of<ExpenseRepository?>(context, listen: false);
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
    final visibleTrips = trips
        .where(
          (t) =>
              t.lifecycleState.isActive ||
              t.lifecycleState.isCompleting ||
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

    final pendingVerifications = storage
        .getSavedPaymentVerifications()
        .where((v) {
          final status = (v['status'] ?? '').toString().toLowerCase();
          final receiverUid = v['receiverUserId']?.toString();
          final isForMe = receiverUid == null || receiverUid == userId;
          return isForMe &&
              (status == 'pending_verification' ||
                  status == 'marked_paid' ||
                  status == 'proof_submitted');
        })
        .toList();

    final savedNotifications = storage.getSavedNotifications();
    final unreadNotifCount =
        savedNotifications.where((n) => n['isRead'] != true).length;

    final pendingReopenAlerts = savedNotifications.where((n) {
      final subtype = (n['subtype'] ?? n['type'] ?? '').toString().toUpperCase();
      return n['isRead'] != true &&
          (subtype.contains('REOPEN') || subtype.contains('COMPLETION_REQUEST'));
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

    return Container(
      color: canvasBg,
      child: RefreshIndicator(
        color: const Color(0xFF0D9488),
        onRefresh: () async {
          if (user != null) {
            await homeVm.refresh(user.id);
          }
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            // 1. Clean Top Header Bar
            _buildTopHeader(
              context: context,
              firstName: firstName,
              actionCount: totalActionCount,
              unreadCount: unreadNotifCount,
              isDark: isDark,
            ),

            // 2. Priority "Action Needed" Stack
            if (pendingVerifications.isNotEmpty ||
                pendingReopenAlerts.isNotEmpty) ...[
              const SizedBox(height: 16),
              _buildActionNeededSection(
                context: context,
                pendingVerifications: pendingVerifications,
                reopenAlerts: pendingReopenAlerts,
                storage: storage,
                userId: userId,
                isDark: isDark,
              ),
            ],

            if (!hasConfiguredPayment && !isPromptDismissed) ...[
              const SizedBox(height: 12),
              _buildCompactUpiStrip(context, storage, isDark),
            ],

            const SizedBox(height: 16),

            // 3. Unified Cross-Trip Net Balance Hero Card (Wise / Revolut style)
            _buildUnifiedBalanceCard(
              context: context,
              netBalanceInPaise: netBalanceInPaise,
              totalOwedToUser: totalOwedToUser,
              totalUserOwes: totalUserOwes,
              isDark: isDark,
            ),

            const SizedBox(height: 14),

            // 4. Thumb-Friendly Quick Actions Row (4 Crisp Pills)
            _buildQuickActionsRow(
              context: context,
              activeTrip: visibleTrips.firstOrNull,
              hasPendingPayments: pendingVerifications.isNotEmpty,
              isDark: isDark,
            ),

            const SizedBox(height: 22),

            // 5. Active & Recent Trips List
            _buildYourTripsHeader(context, isDark),
            const SizedBox(height: 10),
            if (visibleTrips.isEmpty)
              _buildEmptyTripsCard(context, isDark)
            else
              ...visibleTrips.take(8).map((trip) {
                final bal = homeVm.tripBalances[trip.id];
                final totalSpend = homeVm.tripTotalsPaise[trip.id] ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildTripSummaryCard(
                    context: context,
                    trip: trip,
                    netPaise: bal?.currentUserNetBalanceInPaise ?? 0,
                    totalSpendPaise: totalSpend,
                    isDark: isDark,
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildTopHeader({
    required BuildContext context,
    required String firstName,
    required int actionCount,
    required int unreadCount,
    required bool isDark,
  }) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hi, $firstName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: ink,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                actionCount == 0
                    ? 'Everything settled'
                    : '$actionCount pending ${actionCount == 1 ? 'action needs' : 'actions need'} your review',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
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
  }

  Widget _buildActionNeededSection({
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
        Row(
          children: [
            const Text(
              'Action Needed',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const Spacer(),
            if (total > 2)
              GestureDetector(
                onTap: () => context.push('/notifications'),
                child: Text(
                  'View all ($total)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0D9488),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ...cards.map(
          (c) => Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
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

  Widget _buildUnifiedBalanceCard({
    required BuildContext context,
    required int netBalanceInPaise,
    required int totalOwedToUser,
    required int totalUserOwes,
    required bool isDark,
  }) {
    final cardBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);

    final String heroLabel;
    final Color heroColor;
    if (netBalanceInPaise > 0) {
      heroLabel = '+${CurrencyFormatter.formatPaise(netBalanceInPaise)}';
      heroColor = const Color(0xFF16A34A);
    } else if (netBalanceInPaise < 0) {
      heroLabel = '-${CurrencyFormatter.formatPaise(netBalanceInPaise.abs())}';
      heroColor = const Color(0xFFDC2626);
    } else {
      heroLabel = '₹0 • All Settled';
      heroColor = ink;
    }

    return Container(
      key: const Key('home_overall_balance_card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'OVERALL NET BALANCE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                  letterSpacing: 0.8,
                ),
              ),
              const Spacer(),
              TactilePressable(
                key: const Key('home_settle_up_pill'),
                onTap: () => context.push('/balances'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Settle Up ->',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              heroLabel,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                color: heroColor,
                fontFeatures: const [FontFeature.tabularFigures()],
                letterSpacing: -0.8,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Divider(height: 1, thickness: 1, color: border),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "You'll receive",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      CurrencyFormatter.formatPaise(totalOwedToUser),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF16A34A),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'You owe',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      CurrencyFormatter.formatPaise(totalUserOwes),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFDC2626),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsRow({
    required BuildContext context,
    required Trip? activeTrip,
    required bool hasPendingPayments,
    required bool isDark,
  }) {
    return Row(
      children: [
        Expanded(
          child: _QuickActionPill(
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
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickActionPill(
            pillKey: const Key('home_qa_new_trip'),
            icon: Icons.flight_takeoff_rounded,
            label: '+ New Trip',
            isDark: isDark,
            onTap: () => context.push('/create-trip'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickActionPill(
            pillKey: const Key('home_qa_scan_qr'),
            icon: Icons.qr_code_scanner_rounded,
            label: 'Scan QR',
            isDark: isDark,
            onTap: () => context.push('/join'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickActionPill(
            pillKey: const Key('home_qa_payments'),
            icon: Icons.payments_outlined,
            label: 'Payments',
            showBadgeDot: hasPendingPayments,
            isDark: isDark,
            onTap: () => context.push('/payment-verification'),
          ),
        ),
      ],
    );
  }

  Widget _buildYourTripsHeader(BuildContext context, bool isDark) {
    return Row(
      children: [
        Text(
          'Your Trips',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
          ),
        ),
        const Spacer(),
        GestureDetector(
          onTap: () => context.push('/trips'),
          child: const Text(
            'Past & Deleted',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF0D9488),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTripSummaryCard({
    required BuildContext context,
    required Trip trip,
    required int netPaise,
    required int totalSpendPaise,
    required bool isDark,
  }) {
    final cardBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final dateStr = DateFormat('MMM d').format(trip.createdAt.toLocal());

    final String pillText;
    final Color pillBg;
    final Color pillColor;
    if (netPaise > 0) {
      pillText = 'You get ${CurrencyFormatter.formatPaise(netPaise)}';
      pillBg = const Color(0xFFDCFCE7);
      pillColor = const Color(0xFF16A34A);
    } else if (netPaise < 0) {
      pillText = 'You owe ${CurrencyFormatter.formatPaise(netPaise.abs())}';
      pillBg = const Color(0xFFFEE2E2);
      pillColor = const Color(0xFFDC2626);
    } else {
      pillText = '✓ Settled';
      pillBg = const Color(0xFFE2E8F0);
      pillColor = const Color(0xFF0F172A);
    }

    return TactilePressable(
      onTap: () => context.push('/trip/${trip.id}'),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x06000000),
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.luggage_rounded,
                    color: Color(0xFF0D9488),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        trip.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$dateStr • ${trip.members.length} members',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF94A3B8),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Total spend ${CurrencyFormatter.formatPaise(totalSpendPaise)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      pillText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: pillColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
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
