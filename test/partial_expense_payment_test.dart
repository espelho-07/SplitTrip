import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/partial_payment_ledger_sheet.dart';

void main() {
  final now = DateTime(2026, 12, 1, 10, 30);

  Trip buildTrip() {
    return Trip(
      id: 'trip-1',
      name: 'Goa Expedition',
      currencyCode: 'INR',
      creatorId: 'u1',
      inviteCode: 'GOA123',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(
          id: 'm1',
          userId: 'u1',
          displayName: 'Darpan',
          joinedAt: now,
        ),
        TripMember(
          id: 'm2',
          userId: 'u2',
          displayName: 'Neel',
          joinedAt: now,
        ),
      ],
    );
  }

  Expense buildPartialExpense() {
    return Expense(
      id: 'exp-hotel',
      tripId: 'trip-1',
      title: 'Beachfront Villa',
      amountInPaise: 770000, // ₹7,700
      category: ExpenseCategory.stay,
      paidById: 'm1',
      splitType: SplitType.equal,
      splits: const [
        ExpenseSplit(memberId: 'm1', amountInPaise: 385000),
        ExpenseSplit(memberId: 'm2', amountInPaise: 385000),
      ],
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000, // ₹3,500
      remainingAmountInPaise: 420000, // ₹4,200
      paymentStatus: ExpensePaymentStatus.partiallyPaid,
      partialPayments: [
        ExpensePartialPayment(
          id: 'pp-1',
          expenseId: 'exp-hotel',
          tripId: 'trip-1',
          paidByMemberId: 'm1',
          amountInPaise: 350000,
          note: 'Advance booking',
          paymentMethod: 'upi',
          paidAt: now,
          createdAt: now,
        ),
      ],
    );
  }

  test('PartialLedgerPill.shouldShow distinguishes partial vs full expenses', () {
    final partial = buildPartialExpense();
    final full = Expense(
      id: 'exp-full',
      tripId: 'trip-1',
      title: 'Dinner',
      amountInPaise: 100000,
      category: ExpenseCategory.food,
      paidById: 'm1',
      splits: const [
        ExpenseSplit(memberId: 'm1', amountInPaise: 50000),
        ExpenseSplit(memberId: 'm2', amountInPaise: 50000),
      ],
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: false,
      paidAmountInPaise: 100000,
      remainingAmountInPaise: 0,
    );

    expect(PartialLedgerPill.shouldShow(partial), isTrue);
    expect(PartialLedgerPill.shouldShow(full), isFalse);
  });

  testWidgets(
      'Tapping PartialLedgerPill opens PartialPaymentLedgerSheet and records remaining payment',
      (tester) async {
    final trip = buildTrip();
    var currentExpense = buildPartialExpense();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: PartialLedgerPill(
                expense: currentExpense,
                currencyCode: trip.currencyCode,
                onTap: () => PartialPaymentLedgerSheet.show(
                  context,
                  expense: currentExpense,
                  trip: trip,
                  currentUserId: 'u1',
                  onRecordPartialPayment: ({
                    required String paidByMemberId,
                    required int amountInPaise,
                    String? note,
                    String paymentMethod = 'direct',
                  }) async {
                    final nextPaid =
                        currentExpense.paidAmountInPaise + amountInPaise;
                    final nextRemaining =
                        currentExpense.amountInPaise - nextPaid;
                    currentExpense = currentExpense.copyWith(
                      paidAmountInPaise: nextPaid,
                      remainingAmountInPaise: nextRemaining,
                      paymentStatus: nextRemaining <= 0
                          ? ExpensePaymentStatus.paidFull
                          : ExpensePaymentStatus.partiallyPaid,
                      partialPayments: [
                        ...currentExpense.partialPayments,
                        ExpensePartialPayment(
                          id: 'pp-2',
                          expenseId: currentExpense.id,
                          tripId: trip.id,
                          paidByMemberId: paidByMemberId,
                          amountInPaise: amountInPaise,
                          note: note ?? 'Final checkout',
                          paymentMethod: paymentMethod,
                          paidAt: now.add(const Duration(days: 1)),
                          createdAt: now.add(const Duration(days: 1)),
                        ),
                      ],
                    );
                    return currentExpense;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 1. Pill shows remaining balance and opens ledger sheet on tap
    expect(find.text('Partial Ledger • ₹4,200 left ▸'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('partial_ledger_pill_exp-hotel')));
    await tester.pumpAndSettle();

    // 2. Ledger sheet renders progress header and existing ₹3,500 installment
    expect(find.byKey(const ValueKey('partial_ledger_sheet')), findsOneWidget);
    expect(
      find.text('₹3,500 paid of ₹7,700 • ₹4,200 remaining'),
      findsOneWidget,
    );
    expect(find.text('₹3,500'), findsOneWidget);
    expect(find.text('1 installment'), findsOneWidget);
    expect(find.byKey(const ValueKey('partial_ledger_record_btn')),
        findsOneWidget);

    // 3. Tap "+ Record Remaining Payment" -> opens RecordPartialPaymentDialog
    await tester.tap(find.byKey(const ValueKey('partial_ledger_record_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('confirm_partial_payment_btn')),
        findsOneWidget);

    // 4. Confirm pre-filled ₹4,200 payment
    await tester.tap(find.byKey(const ValueKey('confirm_partial_payment_btn')));
    await tester.pumpAndSettle();

    // 5. Ledger updates to Settled ✓ (remainingAmountInPaise == 0)
    expect(currentExpense.remainingAmountInPaise, 0);
    expect(currentExpense.paidAmountInPaise, 770000);
    expect(find.text('₹7,700 paid of ₹7,700 • Settled ✓'), findsOneWidget);
    expect(find.text('2 installments'), findsOneWidget);
    expect(find.byKey(const ValueKey('partial_ledger_record_btn')),
        findsNothing);
  });
}
