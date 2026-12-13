import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/events/app_events.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/payment_verification_request.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/payment/payment_verification_view.dart';
import 'package:kith_app/presentation/views/payment/widgets/verification_locked_cartoon.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PaymentVerificationView.resetGuardsForTesting();
  });

  Future<({
    LocalDatabaseService db,
    LocalStorageService storage,
    SyncService syncService,
    AppEventBus eventBus,
    ExpenseRepository expenseRepo,
    NotificationService notifService,
    AuthViewModel authVm,
    TripDetailViewModel tripDetailVm,
    Trip trip,
    PaymentVerificationRequest request,
  })> buildHarness({String initialStatus = 'pending', String? proofImageUrl}) async {
    final db = LocalDatabaseService.inMemory();
    final storage = await LocalStorageService.init(dbService: db);
    final now = DateTime.now();

    final receiver = GuestUser(
      id: 'usr_receiver',
      kithId: 'KITH-RECV-0001',
      displayName: 'Darpan',
      recoveryKey: 'KITH-RECV-1111',
      anonymousToken: 'tok_recv',
      createdAt: now,
    );
    await storage.saveUser(receiver.toJson());

    final trip = Trip(
      id: 'trip_pay_lock',
      name: 'Goa Squad',
      creatorId: 'usr_receiver',
      inviteCode: 'GOA466',
      currencyCode: 'INR',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(id: 'mbr_recv', userId: 'usr_receiver', displayName: 'Darpan', role: 'creator', joinedAt: now),
        TripMember(id: 'mbr_pay', userId: 'usr_payer', displayName: 'Nil', role: 'member', joinedAt: now),
      ],
    );
    await storage.saveTrips([trip.toJson()]);

    final settlementId = 'stl_46667';
    await storage.saveTripSettlements(trip.id, [
      {
        'id': settlementId,
        'tripId': trip.id,
        'fromMemberId': 'mbr_pay',
        'toMemberId': 'mbr_recv',
        'fromUserId': 'usr_payer',
        'toUserId': 'usr_receiver',
        'fromName': 'Nil',
        'toName': 'Darpan',
        'amountInPaise': 46667,
        'status': initialStatus == 'pending' ? 'marked_paid' : initialStatus,
        'isSettled': initialStatus == 'confirmed',
        'createdAt': now.toIso8601String(),
      },
    ]);

    final request = PaymentVerificationRequest(
      id: 'pvr_$settlementId',
      settlementId: settlementId,
      tripId: trip.id,
      tripName: trip.name,
      payerMemberId: 'mbr_pay',
      payerUserId: 'usr_payer',
      payerName: 'Nil',
      receiverMemberId: 'mbr_recv',
      receiverUserId: 'usr_receiver',
      receiverName: 'Darpan',
      amountInPaise: 46667,
      status: initialStatus,
      paymentReference: 'UTR46667REF',
      proofImageUrl: proofImageUrl,
      markedAt: now,
    );
    await storage.savePaymentVerifications([request.toJson()]);

    final mockHttp = MockClient((req) async => http.Response(jsonEncode({'data': {'ok': true}}), 200));
    final apiClient = ApiClient(httpClient: mockHttp);
    final syncService = SyncService(storage);
    final eventBus = AppEventBus();
    final authService = AuthService(storage: storage, apiClient: apiClient);
    final tripRepo = TripRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      eventBus: eventBus,
    );
    final expenseRepo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      eventBus: eventBus,
    );
    final notifService = NotificationService(storage);
    final authVm = AuthViewModel(userRepo: UserRepository(authService: authService));
    final tripDetailVm = TripDetailViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      eventBus: eventBus,
      enablePeriodicHeartbeat: false,
    );
    await tripDetailVm.loadTrip(trip.id, receiver.id);

    return (
      db: db,
      storage: storage,
      syncService: syncService,
      eventBus: eventBus,
      expenseRepo: expenseRepo,
      notifService: notifService,
      authVm: authVm,
      tripDetailVm: tripDetailVm,
      trip: trip,
      request: request,
    );
  }

  group('Payment Verification Notification Pop-up Sync & One-Time Lock', () {
    testWidgets(
      '1. Tapping I RECEIVED IT updates canonical settlement, emits SettlementRecordedEvent, and re-opening shows locked Already Marked as Received pop-up',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = await buildHarness(proofImageUrl: 'https://example.com/proof.png');
        final emittedEvents = <SettlementRecordedEvent>[];
        h.eventBus.on<SettlementRecordedEvent>().listen(emittedEvents.add);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: h.storage),
              Provider<ExpenseRepository>.value(value: h.expenseRepo),
              Provider<NotificationService>.value(value: h.notifService),
              ChangeNotifierProvider<AuthViewModel>.value(value: h.authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: h.tripDetailVm),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => PaymentVerificationView.show(
                      ctx,
                      request: h.request,
                      allowReadOnlyIfResolved: true,
                    ),
                    child: const Text('Open Notification'),
                  ),
                ),
              ),
            ),
          ),
        );

        // First open: pending verification displays action buttons
        await tester.tap(find.text('Open Notification'));
        await tester.pumpAndSettle();
        expect(find.text('PAYMENT VERIFICATION'), findsOneWidget);
        expect(find.text('I RECEIVED IT'), findsOneWidget);
        expect(find.text("I DIDN'T RECEIVE IT"), findsOneWidget);

        // Tap I RECEIVED IT
        await tester.ensureVisible(find.text('I RECEIVED IT'));
        await tester.tap(find.text('I RECEIVED IT'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(find.byType(PaymentVerificationView), findsNothing);

        // Canonical settlement & verification updated + EventBus fired
        final updatedSettlements = h.storage.getSavedTripSettlements(h.trip.id);
        expect(updatedSettlements.first['status'], 'confirmed');
        expect(updatedSettlements.first['isSettled'], isTrue);
        final updatedVerifs = h.storage.getSavedPaymentVerifications();
        expect(updatedVerifs.first['status'], 'confirmed');
        expect(emittedEvents.length, 1);

        // Re-tap the exact same notification -> locked cartoon pop-up, NO voting buttons
        await tester.tap(find.text('Open Notification'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.byType(VerificationLockedCartoon), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(
          find.text('You already marked this payment. Once verified, this status cannot be changed.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('locked_view_proof_button')), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        h.tripDetailVm.dispose();
        h.authVm.dispose();
        h.syncService.dispose();
        h.eventBus.dispose();
        h.db.dispose();
      },
    );

    testWidgets(
      '2. Resolving in Payments & History first locks notification pop-up AND blocks re-voting in ExpenseRepository',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = await buildHarness();

        // Simulate Payments & History confirming first
        await h.expenseRepo.confirmSettlementVerification(
          tripId: h.trip.id,
          verificationId: h.request.settlementId,
          settlementId: h.request.settlementId,
          payerName: 'Nil',
          receiverName: 'Darpan',
          amountInPaise: 46667,
        );
        PaymentVerificationView.markResolvedByIds(
          settlementId: h.request.settlementId,
          status: 'confirmed',
        );

        // Second vote (even disputing) must throw ConflictException
        await expectLater(
          h.expenseRepo.disputeSettlementVerification(
            tripId: h.trip.id,
            verificationId: h.request.id,
            settlementId: h.request.settlementId,
            reason: 'Trying to flip decision',
          ),
          throwsA(isA<ConflictException>()),
        );

        // Open old notification later -> locked state immediately
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: h.storage),
              Provider<ExpenseRepository>.value(value: h.expenseRepo),
              Provider<NotificationService>.value(value: h.notifService),
              ChangeNotifierProvider<AuthViewModel>.value(value: h.authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: h.tripDetailVm),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: PaymentVerificationView(request: h.request),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(find.text('Already Marked as Received ✓'), findsOneWidget);
        expect(
          find.text('You already marked this payment. Once verified, this status cannot be changed.'),
          findsOneWidget,
        );
        expect(find.text('Close'), findsOneWidget);

        h.tripDetailVm.dispose();
        h.authVm.dispose();
        h.syncService.dispose();
        h.eventBus.dispose();
        h.db.dispose();
      },
    );

    testWidgets(
      '3. Marking I DIDN\'T RECEIVE IT locks pop-up as Not Received (NOT overwritten as Received) and blocks confirming afterward',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = await buildHarness();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: h.storage),
              Provider<ExpenseRepository>.value(value: h.expenseRepo),
              Provider<NotificationService>.value(value: h.notifService),
              ChangeNotifierProvider<AuthViewModel>.value(value: h.authVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: h.tripDetailVm),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => PaymentVerificationView.show(
                      ctx,
                      request: h.request,
                      allowReadOnlyIfResolved: true,
                    ),
                    child: const Text('Open Notification'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Notification'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text("I DIDN'T RECEIVE IT"));
        await tester.tap(find.text("I DIDN'T RECEIVE IT"));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(find.byType(PaymentVerificationView), findsNothing);

        expect(h.storage.getSavedTripSettlements(h.trip.id).first['status'], 'disputed');
        expect(h.storage.getSavedPaymentVerifications().first['status'], 'disputed');

        await expectLater(
          h.expenseRepo.confirmSettlementVerification(
            tripId: h.trip.id,
            verificationId: h.request.id,
            settlementId: h.request.settlementId,
          ),
          throwsA(isA<ConflictException>()),
        );

        // Re-open -> MUST show Already Marked as Not Received (never flipped to Received)
        await tester.tap(find.text('Open Notification'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Already Marked as Not Received'), findsOneWidget);
        expect(find.text('Already Marked as Received ✓'), findsNothing);
        expect(find.text('I RECEIVED IT'), findsNothing);
        expect(find.text("I DIDN'T RECEIVE IT"), findsNothing);
        expect(
          find.text('You already marked this payment. Once verified, this status cannot be changed.'),
          findsOneWidget,
        );

        h.tripDetailVm.dispose();
        h.authVm.dispose();
        h.syncService.dispose();
        h.eventBus.dispose();
        h.db.dispose();
      },
    );
  });
}
