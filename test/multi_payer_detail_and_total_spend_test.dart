import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/utils/payer_summary_formatter.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/expense_detail_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 13, 17, 0);
  final darpan = TripMember(
    id: 'm_darpan',
    userId: 'u_darpan',
    displayName: 'Darpan',
    role: 'creator',
    joinedAt: now,
  );
  final meet = TripMember(
    id: 'm_meet',
    userId: 'u_meet',
    displayName: 'Meet',
    role: 'member',
    joinedAt: now,
  );
  final rushi = TripMember(
    id: 'm_rushi',
    userId: 'u_rushi',
    displayName: 'Rushi',
    role: 'member',
    joinedAt: now,
  );
  final trip = Trip(
    id: 'trip_mp_200',
    name: 'Road Trip',
    creatorId: darpan.userId,
    inviteCode: 'ROAD20',
    currencyCode: 'INR',
    members: [darpan, meet, rushi],
    createdAt: now,
    updatedAt: now,
  );

  final expense = Expense(
    id: 'exp_mp_200',
    tripId: trip.id,
    title: 'Coffee & Snacks',
    amountInPaise: 20000,
    category: ExpenseCategory.food,
    paidById: darpan.id,
    paidByMap: {
      darpan.id: 10000,
      meet.id: 10000,
    },
    splitType: SplitType.exact,
    splits: [
      ExpenseSplit(memberId: darpan.id, amountInPaise: 10000),
      ExpenseSplit(memberId: meet.id, amountInPaise: 10000),
    ],
    createdAt: now,
    updatedAt: now,
  );

  group('Multi-Payer Summary, Total Trip Spend & Expense Detail Breakdown', () {
    test('1. Net debt is ₹0 while Total Trip Spend includes full ₹200 and JSON preserves paidByMap', () {
      final roundTrip = Expense.fromJson(expense.toJson());
      expect(roundTrip.paidByMap, {darpan.id: 10000, meet.id: 10000});

      final net = SettlementEngine.computeTripNetBalances(
        members: trip.members,
        expenses: [roundTrip],
        settlements: const [],
      );
      expect(net.totalTripSpentInPaise, 20000);
      expect(net.netBalances[darpan.id], 0);
      expect(net.netBalances[meet.id], 0);
      expect(net.netBalances[rushi.id], 0);

      final summary = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: [roundTrip],
        currentUserId: darpan.userId,
      );
      expect(summary.totalTripSpentInPaise, 20000);
      expect(summary.simplifiedSettlements, isEmpty);
      expect(summary.pairwiseSettlements, isEmpty);
      expect(isExpenseNetZero(roundTrip, trip.members), isTrue);
    });

    test('2. formatPayerSummary shows actual names & amounts (never generic Paid by you/them)', () {
      final twoPayerText = formatPayerSummary(
        expense,
        trip.members,
        darpan.userId,
        currencyCode: 'INR',
      );
      expect(twoPayerText, 'Paid by Darpan (₹100) & Meet (₹100)');
      expect(twoPayerText.toLowerCase(), isNot(contains('paid by you')));
      expect(twoPayerText.toLowerCase(), isNot(contains('paid by them')));

      final threePayer = expense.copyWith(
        amountInPaise: 30000,
        paidByMap: {
          darpan.id: 10000,
          meet.id: 10000,
          rushi.id: 10000,
        },
      );
      expect(
        formatPayerSummary(threePayer, trip.members, darpan.userId),
        'Paid by Darpan, Meet & +1 more',
      );
    });

    testWidgets('3. ExpenseDetailSheet renders Paid By Breakdown, Split Between (2), and Settled • Net ₹0', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseDetailSheet(
              expense: expense,
              trip: trip,
              currentUserId: darpan.userId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Paid By Breakdown card
      expect(find.byKey(const Key('expense_detail_paid_by_card')), findsOneWidget);
      expect(find.text('Paid By (2)'), findsOneWidget);
      expect(find.text('Darpan • ₹100'), findsOneWidget);
      expect(find.text('Meet • ₹100'), findsOneWidget);

      // Settled • Net ₹0 pill
      expect(find.byKey(const Key('expense_detail_net_zero_badge')), findsOneWidget);
      expect(find.text('Settled • Net ₹0'), findsOneWidget);

      // Split Breakdown
      expect(find.text('Split Between (2)'), findsOneWidget);
      expect(find.text("Darpan's share (You)"), findsOneWidget);
      expect(find.text("Meet's share"), findsOneWidget);
      expect(find.textContaining('Rushi'), findsNothing);
    });
  });
}
