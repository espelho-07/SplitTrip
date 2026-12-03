import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  final now = DateTime(2026, 12, 3, 10, 0);
  // 1x1 transparent PNG data URI for proof preview testing
  const sampleProofDataUri =
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

  final trip = Trip(
    id: 'trip_goa',
    name: 'Goa Getaway',
    currencyCode: 'INR',
    creatorId: 'u1',
    inviteCode: 'GOA123',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(id: 'm1', userId: 'u1', displayName: 'Darpan', joinedAt: now),
      TripMember(id: 'm2', userId: 'u2', displayName: 'Priya', joinedAt: now),
      TripMember(id: 'm3', userId: 'u3', displayName: 'Rohan', joinedAt: now),
    ],
  );

  testWidgets(
    'Payments tab shows only actionable items, Not Received updates inline without modal popup, and Received moves item to History',
    (tester) async {
      final simplified = [
        const SettlementTransaction(
          fromMemberId: 'm1',
          toMemberId: 'm2',
          recipientName: 'Priya',
          amountInPaise: 50000,
        ),
      ];

      var inFlight = [
        SettlementTransaction(
          id: 'stl_in_1',
          fromMemberId: 'm3',
          toMemberId: 'm1',
          payerName: 'Rohan',
          recipientName: 'Darpan',
          amountInPaise: 30000,
          status: PaymentStatus.markedPaid,
          proofImageUrl: sampleProofDataUri,
          markedPaidAt: now,
        ),
      ];

      final confirmedHistory = <SettlementTransaction>[];

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      TripPaymentsTab(
                        trip: trip,
                        currentUserId: 'u1',
                        simplifiedSettlements: simplified,
                        inFlightSettlements: [...inFlight, ...confirmedHistory],
                        onPayViaUpi: (_) async {},
                        onMarkPaid: (payable, submission) async {
                          setState(() {
                            inFlight.add(
                              SettlementTransaction(
                                id: 'stl_out_1',
                                fromMemberId: payable.fromMemberId,
                                toMemberId: payable.toMemberId,
                                payerName: 'Darpan',
                                recipientName: payable.recipientName,
                                amountInPaise: submission.amountInPaise,
                                status: PaymentStatus.proofSubmitted,
                                proofImageUrl: submission.proofImagePath,
                                transactionRef: submission.transactionRef,
                                markedPaidAt: now,
                              ),
                            );
                          });
                        },
                        onConfirmReceived: (s) async {
                          setState(() {
                            inFlight.removeWhere((x) => x.id == s.id);
                            confirmedHistory.add(
                              s.copyWith(
                                isSettled: true,
                                status: PaymentStatus.confirmed,
                                confirmedAt: now,
                              ),
                            );
                          });
                        },
                        onMarkNotReceived: (s) async {
                          setState(() {
                            final idx = inFlight.indexWhere((x) => x.id == s.id);
                            if (idx != -1) {
                              inFlight[idx] = inFlight[idx].copyWith(
                                status: PaymentStatus.disputed,
                                disputedAt: now,
                              );
                            }
                          });
                        },
                        onSubmitProof: (_, _) async {},
                        onPickProofImage: () async => sampleProofDataUri,
                      ),
                      const SizedBox(height: 24),
                      TripHistoryTab(
                        trip: trip,
                        settlements: confirmedHistory,
                        expenses: [
                          Expense(
                            id: 'exp_hostel',
                            tripId: 'trip_goa',
                            title: 'Hostel',
                            amountInPaise: 770000,
                            category: ExpenseCategory.stay,
                            paidById: 'm1',
                            splits: const [
                              ExpenseSplit(memberId: 'm1', amountInPaise: 385000),
                              ExpenseSplit(memberId: 'm2', amountInPaise: 385000),
                            ],
                            createdAt: now,
                            updatedAt: now,
                            isPartialPaymentEnabled: true,
                            paidAmountInPaise: 350000,
                            remainingAmountInPaise: 420000,
                            partialPayments: [
                              ExpensePartialPayment(
                                id: 'pp_1',
                                expenseId: 'exp_hostel',
                                tripId: 'trip_goa',
                                paidByMemberId: 'm1',
                                amountInPaise: 350000,
                                paymentMethod: 'upi',
                                paidAt: now,
                                createdAt: now,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );

      // 1. Both payable and incoming verification cards appear in Payments
      expect(find.text('You owe Priya'), findsOneWidget);
      expect(find.text('Rohan paid you'), findsOneWidget);
      expect(find.byKey(const ValueKey('view_proof_btn_stl_in_1')), findsOneWidget);

      // 2. Tapping Not Received updates inline with ZERO modal AlertDialog
      await tester.tap(find.byKey(const ValueKey('not_received_btn_stl_in_1')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Marked Not Received • Waiting for proof re-check'),
        findsOneWidget,
      );

      // 3. Tapping Received ✓ moves item out of Payments and into History (with View Proof)
      await tester.tap(find.byKey(const ValueKey('received_btn_stl_in_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('incoming_card_stl_in_1')), findsNothing);
      expect(find.byKey(const ValueKey('history_settlement_stl_in_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('history_view_proof_stl_in_1')), findsOneWidget);

      // 4. Tapping View Proof in History opens proof viewer dialog
      await tester.tap(find.byKey(const ValueKey('history_view_proof_stl_in_1')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      // 5. Mark Paid with attached screenshot proof moves payable into Outgoing Pending with View Proof
      await tester.tap(find.byKey(const ValueKey('mark_paid_btn_m2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mark_paid_attach_proof_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Screenshot Proof Attached'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mark_paid_confirm_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('payable_card_m1_m2')), findsNothing);
      expect(find.byKey(const ValueKey('outgoing_pending_card_stl_out_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('outgoing_view_proof_stl_out_1')), findsOneWidget);
    },
  );

  testWidgets('Payments tab renders Inbox Zero card when no actionable items exist', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripPaymentsTab(
            trip: trip,
            currentUserId: 'u1',
            simplifiedSettlements: const [],
            inFlightSettlements: const [],
            onPayViaUpi: (_) async {},
            onMarkPaid: (_, _) async {},
            onConfirmReceived: (_) async {},
            onMarkNotReceived: (_) async {},
            onSubmitProof: (_, _) async {},
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('payments_inbox_zero_card')), findsOneWidget);
    expect(find.text('All payments settled • Inbox zero'), findsOneWidget);
  });
}
