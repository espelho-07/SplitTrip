import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/presentation/views/payment/widgets/verification_locked_cartoon.dart';
import 'package:kith_app/presentation/views/trip/join_trip_code_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_history_tab.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_payments_tab.dart';

void main() {
  setUp(() {
    PaymentVerificationView.resetGuardsForTesting();
  });

  group('Principal Audit Fixes: Host Transfer, Partial Proofs, Cold-Start Lock, Offline Guard', () {
    test('1. Creator leaving auto-transfers host to earliest real member & auto-archives solo trip', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      final apiClient = ApiClient();
      final syncService = SyncService(storage);
      final tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: AppEventBus(),
      );

      final t0 = DateTime(2026, 12, 1);
      final t1 = DateTime(2026, 12, 2);
      final t2 = DateTime(2026, 12, 3);

      final sharedTrip = Trip(
        id: 'trip_host_xfer',
        name: 'Host Transfer Trip',
        creatorId: 'u_host',
        inviteCode: 'HST123',
        createdAt: t0,
        updatedAt: t0,
        members: [
          TripMember(id: 'm_host', userId: 'u_host', displayName: 'Host', role: 'creator', joinedAt: t0),
          TripMember(id: 'm_virt', userId: 'unclaimed_1', displayName: 'Virtual', isVirtualMember: true, joinedAt: t0),
          TripMember(id: 'm_late', userId: 'u_late', displayName: 'Late', role: 'member', joinedAt: t2),
          TripMember(id: 'm_early', userId: 'u_early', displayName: 'Early', role: 'member', joinedAt: t1),
        ],
      );

      final soloTrip = Trip(
        id: 'trip_solo_arch',
        name: 'Solo Trip',
        creatorId: 'u_host',
        inviteCode: 'SOL123',
        createdAt: t0,
        updatedAt: t0,
        members: [
          TripMember(id: 'm_host2', userId: 'u_host', displayName: 'Host', role: 'creator', joinedAt: t0),
          TripMember(id: 'm_v2', userId: 'unclaimed_2', displayName: 'Virtual', isVirtualMember: true, joinedAt: t0),
        ],
      );

      await storage.saveTrips([sharedTrip.toJson(), soloTrip.toJson()]);

      // Creator leaves sharedTrip -> transfers host to m_early (earliest joined non-virtual)
      final xferResult = await tripRepo.leaveTrip(
        tripId: sharedTrip.id,
        currentUserId: 'u_host',
      );
      expect(xferResult.creatorId, equals('u_early'));
      expect(xferResult.members.firstWhere((m) => m.id == 'm_early').role, equals('creator'));
      expect(xferResult.members.firstWhere((m) => m.id == 'm_host').isVirtualMember, isTrue);

      // Creator leaves soloTrip -> auto-archives cleanly
      final archResult = await tripRepo.leaveTrip(
        tripId: soloTrip.id,
        currentUserId: 'u_host',
      );
      expect(archResult.lifecycleState, equals(TripLifecycle.settled));
      expect(archResult.members.firstWhere((m) => m.id == 'm_host2').isVirtualMember, isTrue);
    });

    testWidgets(
      '2. Partial payment (₹600 of ₹1,800) with proof keeps ₹1,200 in Payments and shows ₹600 + View Proof in History',
      (tester) async {
        final now = DateTime(2026, 12, 4);
        final trip = Trip(
          id: 'trip_partial_1',
          name: 'Goa',
          creatorId: 'u_alice',
          inviteCode: 'GOA600',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(id: 'm_alice', userId: 'u_alice', displayName: 'Alice', joinedAt: now),
            TripMember(id: 'm_bob', userId: 'u_bob', displayName: 'Bob', joinedAt: now),
          ],
        );

        final expense = Expense(
          id: 'exp_1800',
          tripId: trip.id,
          title: 'Villa',
          amountInPaise: 360000,
          paidById: 'm_alice',
          category: ExpenseCategory.stay,
          splits: const [
            ExpenseSplit(memberId: 'm_alice', amountInPaise: 180000),
            ExpenseSplit(memberId: 'm_bob', amountInPaise: 180000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        final confirmedPartial = SettlementTransaction.fromJson({
          'id': 'stl_600',
          'fromMemberId': 'm_bob',
          'toMemberId': 'm_alice',
          'payerName': 'Bob',
          'recipientName': 'Alice',
          'amountInPaise': 60000,
          'status': 'confirmed',
          'isSettled': true,
          'proofUrl': '/tmp/missing_partial_proof.png',
        });

        final net = SettlementEngine.computeTripNetBalances(
          members: trip.members,
          expenses: [expense],
          settlements: [confirmedPartial],
        );
        final simplified = SettlementEngine.simplifyDebts(net.netBalances);
        expect(simplified.length, equals(1));
        expect(simplified.first.amountInPaise, equals(120000)); // ₹1,200 remaining

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    TripPaymentsTab(
                      trip: trip,
                      currentUserId: 'u_bob',
                      simplifiedSettlements: simplified,
                      inFlightSettlements: [confirmedPartial],
                      onPayViaUpi: (_) async {},
                      onMarkPaid: (_, _) async {},
                      onConfirmReceived: (_) async {},
                      onMarkNotReceived: (_) async {},
                      onSubmitProof: (_, _) async {},
                    ),
                    TripHistoryTab(
                      trip: trip,
                      settlements: [confirmedPartial],
                      expenses: [expense],
                      onViewDetailedHisab: (_, _) {},
                      onTapExpense: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Remaining ₹1,200 payable in Payments
        expect(find.text('₹1,200'), findsOneWidget);
        // Confirmed ₹600 installment + View Proof in History
        expect(find.textContaining('₹600'), findsWidgets);
        expect(find.text('View Proof'), findsOneWidget);
      },
    );

    testWidgets(
      '3. Cold-start notification open for already-marked payment shows locked cartoon on frame 1 (zero button flash)',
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

        await storage.saveTripSettlements('t_cold', [
          {
            'id': 's_cold',
            'fromMemberId': 'm_bob',
            'toMemberId': 'm_alice',
            'amountInPaise': 60000,
            'status': 'CONFIRMED_RECEIVED',
          },
        ]);

        final req = PaymentVerificationRequest(
          id: 'pvr_s_cold',
          settlementId: 's_cold',
          tripId: 't_cold',
          tripName: 'Cold Trip',
          payerMemberId: 'm_bob',
          payerName: 'Bob',
          receiverMemberId: 'm_alice',
          receiverName: 'Alice',
          amountInPaise: 60000,
          status: 'pending_verification',
          markedAt: DateTime.now(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<NotificationService>.value(value: notifService),
            ],
            child: MaterialApp(home: Scaffold(body: PaymentVerificationView(request: req))),
          ),
        );

        // Assert on VERY FIRST FRAME (zero button flash)
        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
      },
    );

    testWidgets(
      '4. JoinTripCodeView offline guard shows empathetic inline notice without raw socket error',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final offlineConnectivity = _FakeOfflineConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ConnectivityService>.value(
            value: offlineConnectivity,
            child: const MaterialApp(home: JoinTripCodeView()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.enterText(find.byType(TextField), 'MNL123');
        await tester.ensureVisible(find.byKey(const ValueKey('join_trip_submit_btn')));
        await tester.tap(find.byKey(const ValueKey('join_trip_submit_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.text("You're offline — connect to the internet to join a trip."),
          findsOneWidget,
        );
      },
    );
  });
}

class _FakeOfflineConnectivityService extends ConnectivityService {
  _FakeOfflineConnectivityService({
    required super.apiClient,
    required super.syncService,
  });

  @override
  Future<bool> ensureOnline({bool forceProbe = false}) async => false;
}
