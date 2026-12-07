import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  final now = DateTime(2026, 12, 6, 11, 0);
  const sampleProofDataUri =
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

  Trip buildTrip() => Trip(
        id: 'trip_strict_verify',
        name: 'Goa Trip',
        emoji: '🏝️',
        creatorId: 'u_rohan',
        currencyCode: 'INR',
        inviteCode: 'GOA999',
        lifecycleState: TripLifecycle.active,
        startedAt: now,
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(
            id: 'm_rohan',
            userId: 'u_rohan',
            displayName: 'Rohan',
            role: 'creator',
            joinedAt: now,
          ),
          TripMember(
            id: 'm_priya',
            userId: 'u_priya',
            displayName: 'Priya',
            role: 'member',
            joinedAt: now,
          ),
        ],
      );

  group('Payments & History Strict Verification-Only Separation', () {
    testWidgets(
      '1. Payments tab NEVER renders unpaid "Action Needed • You Owe", "Pay via UPI", or "Mark Paid" buttons and counts only PENDING_CONFIRMATION items',
      (tester) async {
        final trip = buildTrip();
        final unpaidSimplified = [
          const SettlementTransaction(
            fromMemberId: 'm_rohan',
            toMemberId: 'm_priya',
            payerName: 'Rohan',
            recipientName: 'Priya',
            amountInPaise: 50000,
          ),
        ];

        // Unpaid debts must NOT inflate Payments & History pending badge
        expect(
          TripPaymentsTab.countActionableItems(
            trip: trip,
            currentUserId: 'u_rohan',
            simplifiedSettlements: unpaidSimplified,
            inFlightSettlements: const [],
          ),
          0,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripPaymentsTab(
                  trip: trip,
                  currentUserId: 'u_rohan',
                  simplifiedSettlements: unpaidSimplified,
                  inFlightSettlements: const [],
                  onPayViaUpi: (_) async {},
                  onMarkPaid: (_, _) async {},
                  onConfirmReceived: (_) async {},
                  onMarkNotReceived: (_) async {},
                  onSubmitProof: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Action Needed • You Owe'), findsNothing);
        expect(find.textContaining('You owe Priya'), findsNothing);
        expect(find.text('Pay via UPI'), findsNothing);
        expect(find.text('Mark Paid'), findsNothing);
        expect(
          find.text('All caught up — no pending payment proofs to verify'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '2. PENDING_CONFIRMATION proof appears in Payments for both Payer (read-only) and Receiver (Received ✓ / Not Received), and moves to History on resolution',
      (tester) async {
        final trip = buildTrip();
        final settlements = <SettlementTransaction>[
          SettlementTransaction(
            id: 'stl_verify_1',
            fromMemberId: 'm_rohan',
            toMemberId: 'm_priya',
            payerName: 'Rohan',
            recipientName: 'Priya',
            amountInPaise: 50000,
            status: PaymentStatus.markedPaid,
            proofImageUrl: sampleProofDataUri,
            markedPaidAt: now,
          ),
        ];

        // Payer view (Rohan) -> read-only Awaiting Confirmation with View Proof
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripPaymentsTab(
                  trip: trip,
                  currentUserId: 'u_rohan',
                  simplifiedSettlements: const [],
                  inFlightSettlements: settlements,
                  onPayViaUpi: (_) async {},
                  onMarkPaid: (_, _) async {},
                  onConfirmReceived: (_) async {},
                  onMarkNotReceived: (_) async {},
                  onSubmitProof: (_, _) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Awaiting Confirmation'), findsOneWidget);
        expect(
          find.text('Sent ₹500 to Priya • Waiting for confirmation'),
          findsOneWidget,
        );
        expect(find.text('View Proof'), findsOneWidget);
        expect(find.text('Pay via UPI'), findsNothing);

        // Receiver view (Priya) -> Verify Incoming Payments -> tap Received ✓ -> moves to History
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                final badge = TripPaymentsTab.countActionableItems(
                  trip: trip,
                  currentUserId: 'u_priya',
                  simplifiedSettlements: const [],
                  inFlightSettlements: settlements,
                );
                return Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        Text('Badge:$badge'),
                        TripPaymentsTab(
                          trip: trip,
                          currentUserId: 'u_priya',
                          simplifiedSettlements: const [],
                          inFlightSettlements: settlements,
                          onPayViaUpi: (_) async {},
                          onMarkPaid: (_, _) async {},
                          onConfirmReceived: (s) async {
                            setState(() {
                              settlements[0] = s.copyWith(
                                status: PaymentStatus.confirmed,
                                isSettled: true,
                                confirmedAt: now.add(const Duration(minutes: 1)),
                              );
                            });
                          },
                          onMarkNotReceived: (_) async {},
                          onSubmitProof: (_, _) async {},
                        ),
                        TripHistoryTab(
                          trip: trip,
                          settlements: settlements,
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
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Badge:1'), findsOneWidget);
        expect(find.text('Verify Incoming Payments'), findsOneWidget);
        expect(find.text('Rohan paid you'), findsOneWidget);
        expect(find.byKey(const ValueKey('received_btn_stl_verify_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('not_received_btn_stl_verify_1')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('received_btn_stl_verify_1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Badge:0'), findsOneWidget);
        expect(
          find.text('All caught up — no pending payment proofs to verify'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('history_settlement_stl_verify_1')), findsOneWidget);
        expect(find.text('Received ✓'), findsOneWidget);
        expect(find.byKey(const ValueKey('history_view_proof_stl_verify_1')), findsOneWidget);
      },
    );
  });
}
