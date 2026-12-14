import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/design_system/kith_motion.dart';
import '../../../../core/design_system/kith_responsive.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/shimmer_skeleton.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../data/services/local_storage_service.dart';
import '../../../../domain/models/trip.dart';
import '../../../viewmodels/auth_viewmodel.dart';
import '../../../viewmodels/home_viewmodel.dart';
import '../../payment/payment_verification_view.dart';

/// Simple, lightweight Kith Home Screen (`DashboardTab`):
/// - Clean Header: "Hi, [Name]" ("What's the plan today?") + Notifications Bell
/// - Compact dismissible UPI Setup Banner (only if not configured)
/// - Active / Current Trip Card
/// - Simple `My Balances` Row (`YOU ARE OWED` / `YOU OWE`)
/// - Simple 4-icon `Quick Actions` Row (`Add Expense`, `Add Trip`, `Payments & History`, `Join / Scan QR`)
class DashboardTab extends StatelessWidget {
  const DashboardTab({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvasBg = isDark ? const Color(0xFF0B1117) : const Color(0xFFF8FAFC);
    final hPad = context.kithHorizontalPadding;

    final user = context.select<AuthViewModel, ({String id, String firstName})>(
      (vm) {
        final u = vm.currentUser;
        final first = (u?.displayName ?? 'Traveler')
            .trim()
            .split(RegExp(r'\s+'))
            .first;
        return (id: u?.id ?? '', firstName: first.isEmpty ? 'Traveler' : first);
      },
    );

    final homeState = context.select<
        HomeViewModel,
        ({
          bool isLoading,
          List<Trip> trips,
          int owedPaise,
          int owesPaise,
          Trip? currentTrip,
          int currentTripNetPaise,
          int currentTripSpendPaise,
        })>((vm) {
      final trips = vm.trips;
      final activeTrips = trips
          .where(
            (t) =>
                (t.lifecycleState.isActive || t.lifecycleState.isCompleting) &&
                !t.isDeletedByCreator,
          )
          .toList(growable: false);
      final pastTrips = trips
          .where(
            (t) =>
                !t.lifecycleState.isActive &&
                !t.lifecycleState.isCompleting &&
                !t.isDeletedByCreator,
          )
          .toList(growable: false);

      int totalOwed = 0;
      int totalOwes = 0;
      for (final t in trips) {
        final net = vm.tripBalances[t.id]?.currentUserNetBalanceInPaise ?? 0;
        if (net > 0) {
          totalOwed += net;
        } else if (net < 0) {
          totalOwes += net.abs();
        }
      }

      final currentTrip = activeTrips.firstOrNull ?? pastTrips.firstOrNull;
      final currentNet = currentTrip == null
          ? 0
          : (vm.tripBalances[currentTrip.id]?.currentUserNetBalanceInPaise ??
              0);
      final currentSpend = currentTrip == null
          ? 0
          : (vm.tripTotalsPaise[currentTrip.id] ?? 0);

      return (
        isLoading: vm.isLoading,
        trips: trips,
        owedPaise: totalOwed,
        owesPaise: totalOwes,
        currentTrip: currentTrip,
        currentTripNetPaise: currentNet,
        currentTripSpendPaise: currentSpend,
      );
    });

    final storageMeta = context.select<
        LocalStorageService,
        ({
          bool showUpiBanner,
          int unreadNotifs,
          int pendingVerifications,
        })>((storage) {
      final hasUpi = storage.hasPaymentMethodConfigured();
      final dismissed = storage.isPaymentPromptDismissed();
      final unread =
          storage.getSavedNotifications().where((n) => n['isRead'] != true).length;
      final pendingCount = storage.getSavedPaymentVerifications().where((v) {
        final status = (v['status'] ?? '').toString().toLowerCase();
        final receiverUid = v['receiverUserId']?.toString();
        final isForMe = receiverUid == null || receiverUid == user.id;
        return isForMe &&
            (status == 'pending_verification' ||
                status == 'marked_paid' ||
                status == 'proof_submitted');
      }).length;
      return (
        showUpiBanner: !hasUpi && !dismissed,
        unreadNotifs: unread,
        pendingVerifications: pendingCount,
      );
    });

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
              if (user.id.isNotEmpty) {
                await context.read<HomeViewModel>().refresh(user.id);
              }
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 96),
              children: [
                // 1. Clean Header
                _SimpleHomeHeader(
                  firstName: user.firstName,
                  unreadCount: storageMeta.unreadNotifs,
                  isDark: isDark,
                ),
                const SizedBox(height: 16),

                if (homeState.isLoading && homeState.trips.isEmpty) ...[
                  const _SimpleLoadingSkeleton(),
                ] else ...[
                  // 2. Compact UPI Setup Banner
                  if (storageMeta.showUpiBanner) ...[
                    _CompactUpiBanner(isDark: isDark),
                    const SizedBox(height: 14),
                  ],

                  // 3. Active / Current Trip Card
                  if (homeState.currentTrip != null)
                    _SimpleCurrentTripCard(
                      trip: homeState.currentTrip!,
                      netPaise: homeState.currentTripNetPaise,
                      totalSpendPaise: homeState.currentTripSpendPaise,
                      isDark: isDark,
                    )
                  else
                    _SimpleEmptyTripCard(isDark: isDark),

                  const SizedBox(height: 18),

                  // 4. Simple My Balances Row
                  _SimpleMyBalancesRow(
                    owedPaise: homeState.owedPaise,
                    owesPaise: homeState.owesPaise,
                    isDark: isDark,
                  ),

                  const SizedBox(height: 20),

                  // 5. Simple Quick Actions Row (4 Lightweight Icons)
                  _SimpleQuickActionsRow(
                    activeTrip: homeState.currentTrip,
                    pendingVerificationsCount: storageMeta.pendingVerifications,
                    onOpenPaymentsHistory: () => _openPaymentsAndHistorySheet(
                      context: context,
                      userId: user.id,
                      trips: homeState.trips,
                    ),
                    isDark: isDark,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Future<void> _openPaymentsAndHistorySheet({
    required BuildContext context,
    required String userId,
    required List<Trip> trips,
  }) {
    return showKithModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => _PaymentsAndHistorySheet(
        userId: userId,
        trips: trips,
      ),
    );
  }
}

class _SimpleHomeHeader extends StatelessWidget {
  final String firstName;
  final int unreadCount;
  final bool isDark;

  const _SimpleHomeHeader({
    required this.firstName,
    required this.unreadCount,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final btnBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Hi, $firstName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: ink,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                "What's the plan today?",
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
        TactilePressable(
          key: const Key('home_header_notifications_btn'),
          onTap: () => context.push('/notifications'),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: btnBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: border),
                ),
                child: Icon(
                  Icons.notifications_none_rounded,
                  size: 21,
                  color: ink,
                ),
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
                      border: Border.all(color: btnBg, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CompactUpiBanner extends StatelessWidget {
  final bool isDark;

  const _CompactUpiBanner({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? const Color(0xFF132226) : const Color(0xFFF0FDFA);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF0D9488).withValues(alpha: 0.30),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.qr_code_rounded,
            size: 20,
            color: Color(0xFF0D9488),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Set up your UPI ID',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                Text(
                  'Receive trip settlements with 1 tap',
                  style: TextStyle(fontSize: 11.5, color: muted),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => context.push('/payment-methods'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF0D9488),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Set Up',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
          ),
          IconButton(
            onPressed: () =>
                context.read<LocalStorageService>().dismissPaymentPrompt(),
            icon: Icon(Icons.close_rounded, size: 17, color: muted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }
}

class _SimpleCurrentTripCard extends StatelessWidget {
  final Trip trip;
  final int netPaise;
  final int totalSpendPaise;
  final bool isDark;

  const _SimpleCurrentTripCard({
    required this.trip,
    required this.netPaise,
    required this.totalSpendPaise,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final String statusText;
    final Color statusColor;
    final Color statusBg;
    if (netPaise > 0) {
      statusText = 'You get ${CurrencyFormatter.formatPaise(netPaise)}';
      statusColor = const Color(0xFF16A34A);
      statusBg = const Color(0xFFDCFCE7);
    } else if (netPaise < 0) {
      statusText = 'You owe ${CurrencyFormatter.formatPaise(netPaise.abs())}';
      statusColor = const Color(0xFFDC2626);
      statusBg = const Color(0xFFFEE2E2);
    } else {
      statusText = '₹0 • Settled';
      statusColor = const Color(0xFF0D9488);
      statusBg = const Color(0xFFCCFBF1);
    }

    return TactilePressable(
      key: Key('home_current_trip_card_${trip.id}'),
      onTap: () => context.push('/trip/${trip.id}'),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x080F172A),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.luggage_rounded,
                color: Color(0xFF0D9488),
                size: 24,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${trip.members.length} members • Spend ${CurrencyFormatter.formatPaise(totalSpendPaise)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: statusColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: muted),
          ],
        ),
      ),
    );
  }
}

class _SimpleEmptyTripCard extends StatelessWidget {
  final bool isDark;

  const _SimpleEmptyTripCard({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.flight_takeoff_rounded,
            size: 32,
            color: Color(0xFF0D9488),
          ),
          const SizedBox(height: 10),
          Text(
            'No active trip yet',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Start a trip or join with a code to split expenses.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: muted),
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: () => context.push('/create-trip'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0D9488),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            child: const Text(
              'Create Trip',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _SimpleMyBalancesRow extends StatelessWidget {
  final int owedPaise;
  final int owesPaise;
  final bool isDark;

  const _SimpleMyBalancesRow({
    required this.owedPaise,
    required this.owesPaise,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'My Balances',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: ink,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOU ARE OWED',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: muted,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      CurrencyFormatter.formatPaise(owedPaise),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF16A34A),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOU OWE',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: muted,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      CurrencyFormatter.formatPaise(owesPaise),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFDC2626),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SimpleQuickActionsRow extends StatelessWidget {
  final Trip? activeTrip;
  final int pendingVerificationsCount;
  final VoidCallback onOpenPaymentsHistory;
  final bool isDark;

  const _SimpleQuickActionsRow({
    required this.activeTrip,
    required this.pendingVerificationsCount,
    required this.onOpenPaymentsHistory,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final items = [
      _SimpleActionTile(
        tileKey: const Key('home_qa_add_expense'),
        icon: Icons.add_rounded,
        label: 'Add Expense',
        accent: const Color(0xFF0D9488),
        isDark: isDark,
        onTap: () {
          if (activeTrip != null) {
            context.push('/trip/${activeTrip!.id}/add-expense');
          } else {
            _showNoTripForExpenseDialog(context);
          }
        },
      ),
      _SimpleActionTile(
        tileKey: const Key('home_qa_add_trip'),
        icon: Icons.flight_takeoff_rounded,
        label: 'Add Trip',
        accent: const Color(0xFF0F172A),
        isDark: isDark,
        onTap: () => context.push('/create-trip'),
      ),
      _SimpleActionTile(
        tileKey: const Key('home_qa_payments_history'),
        icon: Icons.receipt_long_rounded,
        label: 'Payments &\nHistory',
        accent: const Color(0xFF0D9488),
        badgeCount: pendingVerificationsCount,
        isDark: isDark,
        onTap: onOpenPaymentsHistory,
      ),
      _SimpleActionTile(
        tileKey: const Key('home_qa_join_qr'),
        icon: Icons.qr_code_scanner_rounded,
        label: 'Join /\nScan QR',
        accent: const Color(0xFF0F172A),
        isDark: isDark,
        onTap: () => context.push('/join'),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick Actions',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: ink,
          ),
        ),
        const SizedBox(height: 10),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: items[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showNoTripForExpenseDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        key: const Key('home_no_trip_expense_dialog'),
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.luggage_rounded,
                  size: 34,
                  color: Color(0xFF0D9488),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Uff! No trip yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Create a new trip or join one with an invite code before adding an expense.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: muted,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('home_no_trip_join_btn'),
                      onPressed: () {
                        Navigator.of(dialogCtx).pop();
                        context.push('/join');
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ink,
                        side: BorderSide(
                          color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                        ),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Join Trip',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('home_no_trip_create_btn'),
                      onPressed: () {
                        Navigator.of(dialogCtx).pop();
                        context.push('/create-trip');
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Create Trip',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SimpleActionTile extends StatelessWidget {
  final Key tileKey;
  final IconData icon;
  final String label;
  final Color accent;
  final int badgeCount;
  final bool isDark;
  final VoidCallback onTap;

  const _SimpleActionTile({
    required this.tileKey,
    required this.icon,
    required this.label,
    required this.accent,
    this.badgeCount = 0,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final effectiveAccent =
        isDark && accent == const Color(0xFF0F172A) ? const Color(0xFFE2E8F0) : accent;

    return TactilePressable(
      key: tileKey,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 96),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: effectiveAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: effectiveAccent),
                ),
                if (badgeCount > 0)
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0xFFD97706),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$badgeCount',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: ink,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SimpleLoadingSkeleton extends StatelessWidget {
  const _SimpleLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        ShimmerSkeleton(height: 92, borderRadius: BorderRadius.all(Radius.circular(18))),
        SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: ShimmerSkeleton(
                height: 78,
                borderRadius: BorderRadius.all(Radius.circular(16)),
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ShimmerSkeleton(
                height: 78,
                borderRadius: BorderRadius.all(Radius.circular(16)),
              ),
            ),
          ],
        ),
        SizedBox(height: 16),
        ShimmerSkeleton(height: 88, borderRadius: BorderRadius.all(Radius.circular(16))),
      ],
    );
  }
}

class _PaymentsAndHistorySheet extends StatefulWidget {
  final String userId;
  final List<Trip> trips;

  const _PaymentsAndHistorySheet({
    required this.userId,
    required this.trips,
  });

  @override
  State<_PaymentsAndHistorySheet> createState() =>
      _PaymentsAndHistorySheetState();
}

class _PaymentsAndHistorySheetState extends State<_PaymentsAndHistorySheet> {
  final Set<String> _busyIds = <String>{};

  Future<void> _confirmReceived(Map<String, dynamic> req) async {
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
      if (mounted && homeVm != null && widget.userId.isNotEmpty) {
        await homeVm.loadTrips(widget.userId);
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(settlementId));
    }
  }

  Future<void> _markNotReceived(Map<String, dynamic> req) async {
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
          reason: 'Marked not received in Payments & History',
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
      if (mounted && homeVm != null && widget.userId.isNotEmpty) {
        await homeVm.loadTrips(widget.userId);
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(settlementId));
    }
  }

  Future<void> _resendAlert(String tripId, String settlementId) async {
    if (_busyIds.contains(settlementId)) return;
    setState(() => _busyIds.add(settlementId));
    try {
      final expenseRepo =
          Provider.of<ExpenseRepository?>(context, listen: false);
      if (expenseRepo != null) {
        await expenseRepo.resendSettlementAlert(
          tripId: tripId,
          settlementId: settlementId,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment reminder resent')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(settlementId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final border = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final storage = context.watch<LocalStorageService>();
    final pendingVerifications = storage.getSavedPaymentVerifications().where((v) {
      final status = (v['status'] ?? '').toString().toLowerCase();
      final receiverUid = v['receiverUserId']?.toString();
      final isForMe = receiverUid == null || receiverUid == widget.userId;
      return isForMe &&
          (status == 'pending_verification' ||
              status == 'marked_paid' ||
              status == 'proof_submitted');
    }).toList(growable: false);

    final tripNames = {for (final t in widget.trips) t.id: t.name};
    final memberNamesByTrip = <String, Map<String, String>>{
      for (final t in widget.trips)
        t.id: {
          for (final m in t.members) ...{
            m.id: m.displayName,
            if (m.userId.isNotEmpty) m.userId: m.displayName,
          },
        },
    };

    final allSettlements = <Map<String, dynamic>>[];
    for (final t in widget.trips) {
      for (final s in storage.getSavedTripSettlements(t.id)) {
        allSettlements.add({...s, '_tripId': t.id, '_tripName': t.name});
      }
    }
    allSettlements.sort((a, b) {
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

    final now = DateTime.now();

    return Container(
      key: const Key('payments_and_history_sheet'),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (context, scrollController) {
            return Column(
              children: [
                const KithSheetDragHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Payments & History',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: muted),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: border),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (pendingVerifications.isNotEmpty) ...[
                        Text(
                          'PENDING CONFIRMATIONS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: muted,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final v in pendingVerifications)
                          _buildVerificationCard(v, cardBg, border, ink, muted),
                        const SizedBox(height: 16),
                      ],
                      Text(
                        'SETTLEMENT HISTORY',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: muted,
                          letterSpacing: 0.6,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (allSettlements.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: border),
                          ),
                          child: Text(
                            'No settlements recorded yet.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: muted, fontSize: 13),
                          ),
                        )
                      else
                        for (final s in allSettlements)
                          _buildSettlementRow(
                            s: s,
                            now: now,
                            tripName: (s['_tripName'] ??
                                    tripNames[s['tripId']] ??
                                    'Trip')
                                .toString(),
                            memberNames:
                                memberNamesByTrip[s['_tripId']] ?? const {},
                            cardBg: cardBg,
                            border: border,
                            ink: ink,
                            muted: muted,
                          ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildVerificationCard(
    Map<String, dynamic> v,
    Color cardBg,
    Color border,
    Color ink,
    Color muted,
  ) {
    final settlementId = (v['settlementId'] ?? v['id'] ?? '').toString();
    final isBusy = _busyIds.contains(settlementId);
    final payerName = (v['payerName'] ?? 'A friend').toString();
    final tripName = (v['tripName'] ?? 'Trip').toString();
    final amount = CurrencyFormatter.formatPaise(
      (v['amountInPaise'] as num?)?.toInt() ?? 0,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF0D9488).withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tripName,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: muted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$payerName says they paid you $amount',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: isBusy
                      ? null
                      : () {
                          HapticHelper.light();
                          _confirmReceived(v);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Received ✓',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: isBusy ? null : () => _markNotReceived(v),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Not Received',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettlementRow({
    required Map<String, dynamic> s,
    required DateTime now,
    required String tripName,
    required Map<String, String> memberNames,
    required Color cardBg,
    required Color border,
    required Color ink,
    required Color muted,
  }) {
    final tripId = (s['_tripId'] ?? s['tripId'] ?? '').toString();
    final settlementId = (s['id'] ?? '').toString();
    final fromName =
        (s['payerName'] ?? memberNames[s['fromMemberId']] ?? 'Member')
            .toString();
    final toName =
        (s['receiverName'] ?? memberNames[s['toMemberId']] ?? 'Member')
            .toString();
    final amountPaise = (s['amountInPaise'] as num?)?.toInt() ?? 0;
    final status = (s['status'] ?? '').toString().toLowerCase();
    final isConfirmed = status == 'confirmed' ||
        status == 'confirmed_received' ||
        s['isSettled'] == true;
    final isDisputed = status == 'disputed' || status == 'not_received_disputed';
    final isPending = !isConfirmed && !isDisputed;

    final lastSent = DateTime.tryParse(
      (s['lastAlertSentAt'] ?? s['createdAt'] ?? '').toString(),
    );
    final canResend = isPending &&
        lastSent != null &&
        now.difference(lastSent) >= const Duration(minutes: 10);

    final Color pillColor = isConfirmed
        ? const Color(0xFF16A34A)
        : (isDisputed ? const Color(0xFFDC2626) : const Color(0xFFD97706));
    final String pillText =
        isConfirmed ? 'Confirmed' : (isDisputed ? 'Disputed' : 'Waiting');

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: tripId.isEmpty
                ? null
                : () {
                    Navigator.of(context).pop();
                    context.push(
                      '/trip/$tripId?tab=payments${settlementId.isNotEmpty ? '&settlementId=$settlementId' : ''}',
                    );
                  },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$fromName → $toName',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      Text(
                        tripName,
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      CurrencyFormatter.formatPaise(amountPaise),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: pillColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        pillText,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: pillColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (canResend) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _busyIds.contains(settlementId)
                    ? null
                    : () => _resendAlert(tripId, settlementId),
                icon: const Icon(Icons.notifications_active_outlined, size: 15),
                label: const Text('Resend Alert'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0D9488),
                  side: const BorderSide(color: Color(0xFF0D9488)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
