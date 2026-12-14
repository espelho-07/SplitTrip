import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  final baseNow = DateTime.utc(2026, 12, 14, 12, 0, 0);
  final testTrip = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    inviteCode: 'GOA123',
    creatorId: 'u_darpan',
    createdAt: baseNow,
    updatedAt: baseNow,
    members: [
      TripMember(
        id: 'm_darpan',
        userId: 'u_darpan',
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: baseNow,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: baseNow,
      ),
    ],
  );

  Widget buildTab({
    required SettlementTransaction settlement,
    required DateTime currentNow,
    required Future<void> Function(SettlementTransaction) onResendAlert,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TripPaymentsTab(
            trip: testTrip,
            currentUserId: 'u_darpan',
            simplifiedSettlements: const [],
            inFlightSettlements: [settlement],
            onPayViaUpi: (_) async {},
            onMarkPaid: (_, __) async {},
            onConfirmReceived: (_) async {},
            onMarkNotReceived: (_) async {},
            onSubmitProof: (_, __) async {},
            onResendAlert: onResendAlert,
            nowProvider: () => currentNow,
          ),
        ),
      ),
    );
  }

  group('10-Minute Manual Resend Alert on Outgoing Pending Card', () {
    testWidgets(
      '1. Hides Resend Alert and shows cooldown caption at 5m elapsed; enables Resend Alert at 11m elapsed and dispatches on tap',
      (tester) async {
        final markedAt = baseNow;
        var currentSettlement = SettlementTransaction(
          id: 'stl_100',
          fromMemberId: 'm_darpan',
          toMemberId: 'm_meet',
          amountInPaise: 50000,
          status: PaymentStatus.markedPaid,
          isSettled: false,
          payerName: 'Darpan',
          recipientName: 'Meet',
          markedPaidAt: markedAt,
          lastAlertSentAt: markedAt,
        );

        int resendCalls = 0;

        // Case A: 5 minutes elapsed -> cooldown active, button disabled/hidden
        await tester.pumpWidget(
          buildTab(
            settlement: currentSettlement,
            currentNow: markedAt.add(const Duration(minutes: 5)),
            onResendAlert: (_) async {},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('resend_cooldown_stl_100')), findsOneWidget);
        expect(find.text('Alert sent • Resend available in 5m'), findsOneWidget);
        expect(find.byKey(const ValueKey('resend_alert_btn_stl_100')), findsNothing);

        // Case B: 11 minutes elapsed -> Resend Alert enabled
        await tester.pumpWidget(
          buildTab(
            settlement: currentSettlement,
            currentNow: markedAt.add(const Duration(minutes: 11)),
            onResendAlert: (s) async {
              resendCalls++;
              currentSettlement = s.copyWith(
                lastAlertSentAt: markedAt.add(const Duration(minutes: 11)),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        final resendBtn = find.byKey(const ValueKey('resend_alert_btn_stl_100'));
        expect(resendBtn, findsOneWidget);
        expect(find.text('Resend Alert'), findsOneWidget);

        await tester.ensureVisible(resendBtn);
        await tester.tap(resendBtn);
        await tester.pumpAndSettle();

        expect(resendCalls, 1);
        expect(find.text('Reminder alert sent to Meet ✓'), findsOneWidget);
      },
    );
  });
}
