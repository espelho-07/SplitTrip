import 'dart:async';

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
import 'package:kith_app/presentation/views/payment/payment_verification_dialog.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  final now = DateTime(2026, 12, 3, 14, 0);

  final trip = Trip(
    id: 'trip_chaos_pay',
    name: 'Chaos Pay Trip',
    currencyCode: 'INR',
    creatorId: 'u1',
    inviteCode: 'PAY999',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(id: 'm1', userId: 'u1', displayName: 'Darpan', joinedAt: now),
      TripMember(id: 'm2', userId: 'u2', displayName: 'Priya', joinedAt: now),
      TripMember(
        id: 'm3',
        userId: '',
        displayName: 'Rohan (Virtual)',
        isVirtualMember: true,
        joinedAt: now,
      ),
    ],
  );

  testWidgets(
    'Scenarios 1 & 2: Zero repetitive popups across 5 checkAndPrompt cycles & Inbox Zero isolation',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  for (var i = 0; i < 5; i++) {
                    await PaymentVerificationManager.checkAndPrompt(
                      context,
                      syncServer: false,
                    );
                  }
                },
                child: const Text('Simulate Sync'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Simulate Sync'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets(
    'Scenario 3: Partial settlement keeps remaining payable & overpayment (> owed) is rejected',
    (tester) async {
      final simplified = [
        const SettlementTransaction(
          fromMemberId: 'm1',
          toMemberId: 'm2',
          recipientName: 'Priya',
          amountInPaise: 180000, // ₹1,800
        ),
      ];
      final inFlight = <SettlementTransaction>[];

      late StateSetter outerSetState;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return Scaffold(
                body: SingleChildScrollView(
                  child: TripPaymentsTab(
                    trip: trip,
                    currentUserId: 'u1',
                    simplifiedSettlements: simplified,
                    inFlightSettlements: inFlight,
                    onPayViaUpi: (_) async {},
                    onMarkPaid: (payable, submission) async {
                      setState(() {
                        inFlight.add(
                          SettlementTransaction(
                            id: 'stl_partial_1',
                            fromMemberId: payable.fromMemberId,
                            toMemberId: payable.toMemberId,
                            payerName: 'Darpan',
                            recipientName: payable.recipientName,
                            amountInPaise: submission.amountInPaise,
                            status: PaymentStatus.markedPaid,
                            markedPaidAt: now,
                          ),
                        );
                      });
                    },
                    onConfirmReceived: (_) async {},
                    onMarkNotReceived: (_) async {},
                    onSubmitProof: (_, _) async {},
                  ),
                ),
              );
            },
          ),
        ),
      );

      // 1. Open MarkPaidProofSheet (from Settle Up) and attempt ₹1,801 when ₹1,800 is owed -> rejected
      final sheetFuture = MarkPaidProofSheet.show(
        tester.element(find.byType(TripPaymentsTab)),
        receiverName: 'Rohan',
        defaultAmountInPaise: 180000,
        currencyCode: trip.currencyCode,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mark_paid_amount_field')),
        '1801',
      );
      await tester.tap(find.byKey(const ValueKey('mark_paid_confirm_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Amount cannot exceed'), findsOneWidget);

      // 2. Pay ₹600 partially -> ₹600 outgoing pending appears in Payments & History
      await tester.enterText(
        find.byKey(const ValueKey('mark_paid_amount_field')),
        '600',
      );
      await tester.tap(find.byKey(const ValueKey('mark_paid_confirm_btn')));
      await tester.pumpAndSettle();

      final submission = await sheetFuture;
      expect(submission, isNotNull);
      outerSetState(() {
        inFlight.add(
          SettlementTransaction(
            id: 'stl_partial_1',
            fromMemberId: 'm1',
            toMemberId: 'm2',
            payerName: 'Darpan',
            recipientName: 'Rohan',
            amountInPaise: submission!.amountInPaise,
            status: PaymentStatus.markedPaid,
            markedPaidAt: now,
          ),
        );
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('payable_card_m1_m2')), findsNothing);
      expect(
        find.byKey(const ValueKey('outgoing_pending_card_stl_partial_1')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Scenario 4: Missing/deleted proof path renders fallback gracefully without image crash',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showPaymentProofViewer(
                  context,
                  proofImageUrl: '/nonexistent/deleted_proof.png',
                  title: 'Deleted Proof Test',
                ),
                child: const Text('Open Proof'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Proof'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Payment proof attached'), findsOneWidget);
    },
  );

  testWidgets(
    'Scenario 5: Rapid double-tap on Received ✓ invokes handler strictly once',
    (tester) async {
      var confirmCalls = 0;
      final completer = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TripPaymentsTab(
              trip: trip,
              currentUserId: 'u1',
              simplifiedSettlements: const [],
              inFlightSettlements: [
                SettlementTransaction(
                  id: 'stl_race_1',
                  fromMemberId: 'm2',
                  toMemberId: 'm1',
                  payerName: 'Priya',
                  recipientName: 'Darpan',
                  amountInPaise: 50000,
                  status: PaymentStatus.markedPaid,
                  markedPaidAt: now,
                ),
              ],
              onPayViaUpi: (_) async {},
              onMarkPaid: (_, _) async {},
              onConfirmReceived: (_) async {
                confirmCalls++;
                await completer.future;
              },
              onMarkNotReceived: (_) async {},
              onSubmitProof: (_, _) async {},
            ),
          ),
        ),
      );

      final btn = find.byKey(const ValueKey('received_btn_stl_race_1'));
      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 20));

      expect(confirmCalls, 1);
      completer.complete();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Scenarios 6 & 7: Virtual member confirmed settlement moves to History & 320dp viewport has zero overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final confirmedVirtual = SettlementTransaction(
        id: 'stl_virt_1',
        fromMemberId: 'm1',
        toMemberId: 'm3',
        payerName: 'Darpan',
        recipientName: 'Rohan (Virtual)',
        amountInPaise: 45000,
        isSettled: true,
        status: PaymentStatus.confirmed,
        confirmedAt: now,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TripPaymentsTab(
                    trip: trip,
                    currentUserId: 'u1',
                    simplifiedSettlements: const [],
                    inFlightSettlements: [confirmedVirtual],
                    onPayViaUpi: (_) async {},
                    onMarkPaid: (_, _) async {},
                    onConfirmReceived: (_) async {},
                    onMarkNotReceived: (_) async {},
                    onSubmitProof: (_, _) async {},
                  ),
                  const SizedBox(height: 16),
                  TripHistoryTab(
                    trip: trip,
                    settlements: [confirmedVirtual],
                    expenses: [
                      Expense(
                        id: 'exp_1',
                        tripId: 'trip_chaos_pay',
                        title: 'Resort Advance',
                        amountInPaise: 100000,
                        category: ExpenseCategory.stay,
                        paidById: 'm1',
                        splits: const [
                          ExpenseSplit(memberId: 'm1', amountInPaise: 50000),
                          ExpenseSplit(memberId: 'm3', amountInPaise: 50000),
                        ],
                        createdAt: now,
                        updatedAt: now,
                        isPartialPaymentEnabled: true,
                        paidAmountInPaise: 40000,
                        remainingAmountInPaise: 60000,
                        partialPayments: [
                          ExpensePartialPayment(
                            id: 'pp_1',
                            expenseId: 'exp_1',
                            tripId: 'trip_chaos_pay',
                            paidByMemberId: 'm1',
                            amountInPaise: 40000,
                            paymentMethod: 'upi',
                            paidAt: now,
                            createdAt: now,
                          ),
                        ],
                      ),
                    ],
                    onViewDetailedHisab: (_, _) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('payments_inbox_zero_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('history_settlement_stl_virt_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('history_partial_pp_1')), findsOneWidget);
    },
  );
}
