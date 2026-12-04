import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/presentation/views/payment/widgets/verification_locked_cartoon.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  setUp(() {
    PaymentVerificationView.resetGuardsForTesting();
  });

  group('Hybrid Payment Verification Lock & Proof Visibility', () {
    testWidgets(
      'Payments tab incoming verification card displays View Proof when proofUrl/proofImageUrl exists and opens viewer',
      (tester) async {
        final now = DateTime.now();
        final trip = Trip(
          id: 'trip_proof_1',
          name: 'Goa Trip',
          creatorId: 'usr_me',
          inviteCode: 'GOA123',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_me',
              userId: 'usr_me',
              displayName: 'Darpan',
              joinedAt: now,
            ),
            TripMember(
              id: 'm_neel',
              userId: 'usr_neel',
              displayName: 'Neel',
              joinedAt: now,
            ),
          ],
        );

        final settlement = SettlementTransaction.fromJson({
          'id': 'stl_proof_1',
          'fromMemberId': 'm_neel',
          'toMemberId': 'm_me',
          'payerName': 'Neel',
          'recipientName': 'Darpan',
          'amountInPaise': 125000,
          'status': 'marked_paid',
          'proofUrl': '/tmp/missing_proof.png',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripPaymentsTab(
                  trip: trip,
                  currentUserId: 'usr_me',
                  simplifiedSettlements: const [],
                  inFlightSettlements: [settlement],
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

        expect(find.text('Verify Incoming Payments'), findsOneWidget);
        expect(find.text('Neel paid you'), findsOneWidget);
        final viewProofBtn = find.byKey(const ValueKey('view_proof_btn_stl_proof_1'));
        expect(viewProofBtn, findsOneWidget);

        await tester.tap(viewProofBtn);
        await tester.pumpAndSettle();

        // Full-screen proof viewer opens cleanly
        expect(find.text('Neel paid ₹1,250'), findsOneWidget);
      },
    );

    testWidgets(
      'Re-opening notification for CONFIRMED_RECEIVED hides CTAs and shows animated cartoon + locked Received state',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final notifService = NotificationService(storage);

        await storage.saveTripSettlements('trip_lock_1', [
          {
            'id': 'stl_lock_1',
            'fromMemberId': 'm_neel',
            'toMemberId': 'm_me',
            'amountInPaise': 80000,
            'status': 'CONFIRMED_RECEIVED',
            'proofUrl': '/tmp/proof_ok.png',
          },
        ]);

        final req = PaymentVerificationRequest(
          id: 'pvr_stl_lock_1',
          settlementId: 'stl_lock_1',
          tripId: 'trip_lock_1',
          tripName: 'Goa Trip',
          payerMemberId: 'm_neel',
          payerName: 'Neel',
          receiverMemberId: 'm_me',
          receiverName: 'Darpan',
          amountInPaise: 80000,
          status: 'pending_verification', // Stale notification payload
          markedAt: DateTime.now(),
        );

        BuildContext? rootCtx;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (ctx) {
                  rootCtx = ctx;
                  return const Scaffold(body: Text('Host'));
                },
              ),
            ),
          ),
        );

        unawaited(
          PaymentVerificationView.show(
            rootCtx!,
            request: req,
            allowReadOnlyIfResolved: true,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(
          find.textContaining("You've already confirmed this payment. This status is locked"),
          findsOneWidget,
        );
        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.byKey(const Key('locked_view_proof_button')), findsOneWidget);
        expect(find.text('Back to Trip'), findsOneWidget);
      },
    );

    testWidgets(
      'Re-opening notification for NOT_RECEIVED_DISPUTED hides CTAs and shows animated cartoon + locked Not Received state',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final notifService = NotificationService(storage);

        await storage.saveTripSettlements('trip_lock_2', [
          {
            'id': 'stl_lock_2',
            'fromMemberId': 'm_neel',
            'toMemberId': 'm_me',
            'amountInPaise': 95000,
            'status': 'NOT_RECEIVED_DISPUTED',
          },
        ]);

        final req = PaymentVerificationRequest(
          id: 'pvr_stl_lock_2',
          settlementId: 'stl_lock_2',
          tripId: 'trip_lock_2',
          tripName: 'Manali Trip',
          payerMemberId: 'm_neel',
          payerName: 'Neel',
          receiverMemberId: 'm_me',
          receiverName: 'Darpan',
          amountInPaise: 95000,
          status: 'pending_verification',
          markedAt: DateTime.now(),
        );

        BuildContext? rootCtx;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (ctx) {
                  rootCtx = ctx;
                  return const Scaffold(body: Text('Host'));
                },
              ),
            ),
          ),
        );

        unawaited(
          PaymentVerificationView.show(
            rootCtx!,
            request: req,
            allowReadOnlyIfResolved: true,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Not Received'), findsOneWidget);
        expect(
          find.textContaining("You've already flagged this payment as not received. This status is locked"),
          findsOneWidget,
        );
        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.text('Back to Trip'), findsOneWidget);
      },
    );

    testWidgets(
      'Pending PaymentVerificationView shows View Proof and opens full-screen viewer with missing-file placeholder',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final notifService = NotificationService(storage);

        final req = PaymentVerificationRequest(
          id: 'pvr_stl_pending_proof',
          settlementId: 'stl_pending_proof',
          tripId: 'trip_proof_pending',
          tripName: 'Goa Trip',
          payerMemberId: 'm_neel',
          payerName: 'Neel',
          receiverMemberId: 'm_me',
          receiverName: 'Darpan',
          amountInPaise: 50000,
          status: 'pending_verification',
          proofImageUrl: '/tmp/non_existent_proof.png',
          markedAt: DateTime.now(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
            ],
            child: MaterialApp(
              home: Scaffold(body: PaymentVerificationView(request: req)),
            ),
          ),
        );

        await tester.pumpAndSettle();
        final viewProofBtn = find.byKey(const Key('verification_view_proof_btn'));
        expect(viewProofBtn, findsOneWidget);

        await tester.tap(viewProofBtn);
        await tester.pumpAndSettle();

        expect(find.text('Neel paid ₹500'), findsOneWidget);
        expect(find.text('Payment proof attached'), findsOneWidget);
      },
    );

    testWidgets(
      'History tab completed settlement card displays View Proof and opens viewer cleanly',
      (tester) async {
        final now = DateTime.now();
        final trip = Trip(
          id: 'trip_hist_proof',
          name: 'Goa Trip',
          creatorId: 'usr_me',
          inviteCode: 'GOA123',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_me',
              userId: 'usr_me',
              displayName: 'Darpan',
              joinedAt: now,
            ),
            TripMember(
              id: 'm_neel',
              userId: 'usr_neel',
              displayName: 'Neel',
              joinedAt: now,
            ),
          ],
        );

        final confirmed = SettlementTransaction.fromJson({
          'id': 'stl_hist_1',
          'fromMemberId': 'm_neel',
          'toMemberId': 'm_me',
          'payerName': 'Neel',
          'recipientName': 'Darpan',
          'amountInPaise': 75000,
          'status': 'confirmed',
          'isSettled': true,
          'proofUrl': '/tmp/missing_hist_proof.png',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TripHistoryTab(
                  trip: trip,
                  settlements: [confirmed],
                  expenses: const [],
                  onViewDetailedHisab: (_, _) {},
                  onTapExpense: (_) {},
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.text('View Proof'), findsOneWidget);

        await tester.tap(find.text('View Proof'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Neel'), findsWidgets);
        expect(find.text('Payment proof attached'), findsOneWidget);
      },
    );
  });
}
