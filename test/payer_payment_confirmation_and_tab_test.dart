import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  final now = DateTime(2026, 12, 4, 14, 0);
  const sampleProofDataUri =
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

  final trip = Trip(
    id: 'trip_payer_confirm',
    name: 'Goa Trip',
    currencyCode: 'INR',
    creatorId: 'u_darpan',
    inviteCode: 'GOA777',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(id: 'm_darpan', userId: 'u_darpan', displayName: 'Darpan', joinedAt: now),
      TripMember(id: 'm_rohan', userId: 'u_rohan', displayName: 'Rohan', joinedAt: now),
      TripMember(id: 'm_priya', userId: 'u_priya', displayName: 'Priya', joinedAt: now),
    ],
  );

  testWidgets(
    'Marking a payment as paid shows 1-time Payment Sent! confirmation, renders outgoing pending card with View Proof, and updates badge count',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final simplified = [
        const SettlementTransaction(
          fromMemberId: 'm_rohan',
          toMemberId: 'm_darpan',
          payerName: 'Rohan',
          recipientName: 'Darpan',
          amountInPaise: 108600, // ₹1,086
        ),
      ];

      // Also include an incoming pending verification for Rohan from Priya
      final inFlight = <SettlementTransaction>[
        SettlementTransaction(
          id: 'stl_in_priya',
          fromMemberId: 'm_priya',
          toMemberId: 'm_rohan',
          payerName: 'Priya',
          recipientName: 'Rohan',
          amountInPaise: 50000,
          status: PaymentStatus.fromKey('PENDING_CONFIRMATION'),
          markedPaidAt: now,
        ),
      ];

      expect(
        TripPaymentsTab.countActionableItems(
          trip: trip,
          currentUserId: 'u_rohan',
          simplifiedSettlements: simplified,
          inFlightSettlements: inFlight,
        ),
        1, // 1 incoming pending proof verification (payables live in Settle Up)
      );

      late StateSetter outerSetState;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              final badgeCount = TripPaymentsTab.countActionableItems(
                trip: trip,
                currentUserId: 'u_rohan',
                simplifiedSettlements: simplified,
                inFlightSettlements: inFlight,
              );
              return Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      Text('Payments & History • $badgeCount pending actions'),
                      TripPaymentsTab(
                        trip: trip,
                        currentUserId: 'u_rohan',
                        simplifiedSettlements: simplified,
                        inFlightSettlements: inFlight,
                        onPayViaUpi: (_) async {},
                        onMarkPaid: (payable, submission) async {
                          setState(() {
                            inFlight.add(
                              SettlementTransaction(
                                id: 'stl_out_darpan',
                                fromMemberId: payable.fromMemberId,
                                toMemberId: payable.toMemberId,
                                payerName: 'Rohan',
                                recipientName: 'Darpan',
                                amountInPaise: submission.amountInPaise,
                                status: PaymentStatus.fromKey('PENDING_CONFIRMATION'),
                                proofImageUrl: submission.proofImagePath,
                                transactionRef: submission.transactionRef,
                                markedPaidAt: now,
                              ),
                            );
                          });
                        },
                        onConfirmReceived: (_) async {},
                        onMarkNotReceived: (_) async {},
                        onSubmitProof: (_, _) async {},
                        onPickProofImage: () async => sampleProofDataUri,
                      ),
                      TripHistoryTab(
                        trip: trip,
                        settlements: inFlight,
                        expenses: const [],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Payments & History • 1 pending actions'), findsOneWidget);
      expect(find.text('Priya paid you'), findsOneWidget);
      expect(find.text('You owe Darpan'), findsNothing);

      // Simulate payer marking payable as paid from Settle Up
      final sheetFuture = MarkPaidProofSheet.show(
        tester.element(find.byType(TripPaymentsTab)),
        receiverName: 'Darpan',
        defaultAmountInPaise: 108600,
        currencyCode: trip.currencyCode,
        onPickProofImage: () async => sampleProofDataUri,
      );
      await tester.pumpAndSettle();

      // Attach proof in MarkPaidProofSheet and submit
      await tester.tap(find.byKey(const ValueKey('mark_paid_attach_proof_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mark_paid_confirm_btn')));
      await tester.pumpAndSettle();

      final submission = await sheetFuture;
      expect(submission, isNotNull);
      outerSetState(() {
        inFlight.add(
          SettlementTransaction(
            id: 'stl_out_darpan',
            fromMemberId: 'm_rohan',
            toMemberId: 'm_darpan',
            payerName: 'Rohan',
            recipientName: 'Darpan',
            amountInPaise: submission!.amountInPaise,
            status: PaymentStatus.fromKey('PENDING_CONFIRMATION'),
            proofImageUrl: submission.proofImagePath,
            transactionRef: submission.transactionRef,
            markedPaidAt: now,
          ),
        );
      });
      await tester.pumpAndSettle();

      // Payer's Payments tab now lists BOTH incoming and outgoing pending cards (badge count = 2)
      expect(find.text('Payments & History • 2 pending actions'), findsOneWidget);
      expect(find.text('Priya paid you'), findsOneWidget);
      expect(find.text('Sent ₹1,086 to Darpan'), findsOneWidget);
      expect(
        find.text('Sent ₹1,086 to Darpan • Waiting for confirmation'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('outgoing_view_proof_stl_out_darpan')), findsOneWidget);
    },
  );
}
