import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/data/repositories/user_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PaymentVerificationView.resetGuardsForTesting();
  });

  PaymentVerificationRequest buildSampleRequest({
    String id = 'pvr_stl_101',
    String settlementId = 'stl_101',
    String status = 'pending_verification',
    DateTime? respondedAt,
  }) {
    final now = DateTime.utc(2026, 11, 30, 1, 10);
    return PaymentVerificationRequest(
      id: id,
      settlementId: settlementId,
      tripId: 'trip_goa_pay',
      tripName: 'Goa Trip',
      payerMemberId: 'mbr_neel',
      payerUserId: 'usr_neel',
      payerName: 'Neel',
      receiverMemberId: 'mbr_darpan',
      receiverUserId: 'usr_darpan',
      receiverName: 'Darpan',
      amountInPaise: 125000, // ₹1,250
      paymentMethod: 'UPI',
      status: status,
      markedAt: now,
      respondedAt: respondedAt,
    );
  }

  group('Payment Confirmation Deduplication & Already-Paid Handling', () {
    testWidgets(
      '1. Simultaneous WebSocket + notification triggers for same paymentId open ONLY 1 confirmation dialog',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final reqFromWs = buildSampleRequest();
        final reqFromNotif = buildSampleRequest(id: 'stl_101', settlementId: 'stl_101');
        await storage.addPaymentVerification(reqFromWs.toJson());

        await tester.pumpWidget(
          Provider<LocalStorageService>.value(
            value: storage,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    key: const Key('trigger_dual_popups'),
                    onPressed: () {
                      unawaited(PaymentVerificationView.show(ctx, request: reqFromWs));
                      unawaited(PaymentVerificationView.show(ctx, request: reqFromNotif));
                    },
                    child: const Text('Trigger'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('trigger_dual_popups')));
        await tester.pumpAndSettle();

        expect(find.byType(PaymentVerificationView), findsOneWidget);
        expect(find.text('I RECEIVED IT'), findsOneWidget);

        // Dismiss single dialog cleanly
        Navigator.of(tester.element(find.byType(PaymentVerificationView))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(PaymentVerificationView), findsNothing);

        db.dispose();
      },
    );

    testWidgets(
      '2. Confirming receipt marks paid, blocks stale pending overwrites, and reopens as read-only "Already marked as paid ✓"',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDatabaseService.inMemory();
        final storage = await LocalStorageService.init(dbService: db);

        final darpan = GuestUser(
          id: 'usr_darpan',
          kithId: 'KITH-DARP-0001',
          displayName: 'Darpan',
          recoveryKey: 'KITH-REC-DARP',
          anonymousToken: 'tok_darpan',
          createdAt: DateTime.now(),
        );
        await storage.saveUser(darpan.toJson());

        final req = buildSampleRequest();
        await storage.addPaymentVerification(req.toJson());

        final mockClient = MockClient((request) async {
          return http.Response(jsonEncode({'data': {'ok': true}}), 200);
        });
        final apiClient = ApiClient(httpClient: mockClient);
        final syncService = SyncService(storage);
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final notifService = NotificationService(storage);
        final authVm = AuthViewModel(
          userRepo: UserRepository(
            authService: AuthService(storage: storage, apiClient: apiClient),
          ),
        );
        await authVm.initSession();

        BuildContext? rootCtx;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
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
        await tester.pumpAndSettle();

        // 1. Open verification sheet & tap "I RECEIVED IT"
        unawaited(PaymentVerificationView.show(rootCtx!, request: req));
        await tester.pumpAndSettle();
        expect(find.text('I RECEIVED IT'), findsOneWidget);

        final confirmBtn = find.text('I RECEIVED IT');
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pumpAndSettle();

        // Storage must remain confirmed even if a late pending_verification event arrives
        await storage.addPaymentVerification(req.toJson());
        final stored = storage.getSavedPaymentVerifications().first;
        expect(stored['status'], 'confirmed');

        // 2. Automatic background trigger must NOT re-pop dialog for already-confirmed payment
        unawaited(PaymentVerificationView.show(rootCtx!, request: req));
        await tester.pumpAndSettle();
        expect(find.byType(PaymentVerificationView), findsNothing);

        // 3. Explicit notification tap (allowReadOnlyIfResolved: true) opens read-only "Already marked as paid ✓"
        unawaited(
          PaymentVerificationView.show(
            rootCtx!,
            request: req,
            allowReadOnlyIfResolved: true,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(PaymentVerificationView), findsOneWidget);
        expect(find.byKey(const Key('already_marked_paid_card')), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(find.textContaining('Neel'), findsWidgets);
        expect(find.textContaining('₹1,250'), findsWidgets);
        expect(find.byKey(const Key('payment_verification_done_button')), findsOneWidget);
        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);

        final doneBtn = find.byKey(const Key('payment_verification_done_button'));
        await tester.ensureVisible(doneBtn);
        await tester.tap(doneBtn);
        await tester.pumpAndSettle();
        expect(find.byType(PaymentVerificationView), findsNothing);

        authVm.dispose();
        notifService.dispose();
        syncService.dispose();
        db.dispose();
      },
    );
  });
}
