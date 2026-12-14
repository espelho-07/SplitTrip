import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/views/home/widgets/dashboard_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 12, 14, 12, 0);
  final user = GuestUser(
    id: 'u_darpan',
    kithId: 'KITH-DARP-0001',
    displayName: 'Darpan',
    recoveryKey: 'KITH-DARP-1111',
    anonymousToken: 'tok_darpan',
    createdAt: now,
  );
  final trip = Trip(
    id: 'trip_goa',
    name: 'Goa Beach Trip',
    creatorId: user.id,
    inviteCode: 'GOA123',
    currencyCode: 'INR',
    members: [
      TripMember(
        id: 'm_darpan',
        userId: user.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );

  Future<({
    LocalStorageService storage,
    SyncService syncService,
    ExpenseRepository expenseRepo,
    AuthViewModel authVm,
    HomeViewModel homeVm,
  })> setupDashboard() async {
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser(user.toJson());
    await storage.saveTrips([trip.toJson()]);

    final apiClient = ApiClient();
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
    final authVm =
        AuthViewModel(userRepo: UserRepository(authService: authService));
    await authVm.initSession();
    final homeVm = HomeViewModel(
      tripRepo: tripRepo,
      expenseRepo: expenseRepo,
      storage: storage,
      eventBus: eventBus,
    );
    await homeVm.loadTrips(user.id);
    return (
      storage: storage,
      syncService: syncService,
      expenseRepo: expenseRepo,
      authVm: authVm,
      homeVm: homeVm,
    );
  }

  Widget wrapDashboard(dynamic d, double width) {
    return MultiProvider(
      providers: [
        Provider<LocalStorageService>.value(value: d.storage),
        Provider<SyncService>.value(value: d.syncService),
        Provider<ExpenseRepository>.value(value: d.expenseRepo),
        ChangeNotifierProvider<AuthViewModel>.value(value: d.authVm),
        ChangeNotifierProvider<HomeViewModel>.value(value: d.homeVm),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 840)),
          child: const Scaffold(body: DashboardTab()),
        ),
      ),
    );
  }

  group('World-Class Home Screen Redesign', () {
    for (final width in [320.0, 360.0, 412.0, 720.0]) {
      testWidgets(
        '1. Renders Header, Unified Net Balance Hero Card, 4 Quick Action pills & Trip Cards with zero overflow on ${width.toInt()}dp',
        (tester) async {
          SharedPreferences.setMockInitialValues({
            'kith_user': jsonEncode(user.toJson()),
            'kith_trips': jsonEncode([trip.toJson()]),
          });
          final d = await setupDashboard();

          await tester.pumpWidget(wrapDashboard(d, width));
          await tester.pumpAndSettle();

          expect(find.text('Hi, Darpan'), findsOneWidget);
          expect(find.byKey(const Key('home_quick_qr_btn')), findsOneWidget);
          expect(find.byKey(const Key('home_notifications_btn')), findsOneWidget);
          expect(find.byKey(const Key('home_overall_balance_card')), findsOneWidget);
          expect(find.text('OVERALL NET BALANCE'), findsOneWidget);
          expect(find.byKey(const Key('home_qa_add_expense')), findsOneWidget);
          expect(find.byKey(const Key('home_qa_new_trip')), findsOneWidget);
          expect(find.byKey(const Key('home_qa_scan_qr')), findsOneWidget);
          expect(find.byKey(const Key('home_qa_payments')), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Your Trips'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.text('Your Trips'), findsOneWidget);
          expect(find.text('Goa Beach Trip'), findsWidgets);
          expect(tester.takeException(), isNull);

          d.homeVm.dispose();
          d.authVm.dispose();
          d.syncService.dispose();
        },
      );
    }

    testWidgets(
      '2. Incoming PENDING_CONFIRMATION surfaces in Action Needed stack and tapping Received ✓ confirms & updates storage immediately',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'kith_user': jsonEncode(user.toJson()),
          'kith_trips': jsonEncode([trip.toJson()]),
        });
        final d = await setupDashboard();
        await d.storage.addPaymentVerification({
          'id': 'pvr_stl_900',
          'settlementId': 'stl_900',
          'tripId': trip.id,
          'tripName': trip.name,
          'payerMemberId': 'm_meet',
          'payerUserId': 'u_meet',
          'payerName': 'Meet',
          'receiverUserId': user.id,
          'receiverName': 'Darpan',
          'amountInPaise': 46667,
          'status': 'pending_verification',
          'markedAt': now.toIso8601String(),
        });

        await tester.pumpWidget(wrapDashboard(d, 412.0));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('home_action_payment_card_stl_900')),
          findsOneWidget,
        );
        expect(find.text('Meet says they paid you ₹466.67'), findsOneWidget);

        await tester.tap(find.byKey(const Key('home_action_received_stl_900')));
        await tester.pumpAndSettle();

        // Card disappears from Action Needed and storage is updated to confirmed
        expect(
          find.byKey(const Key('home_action_payment_card_stl_900')),
          findsNothing,
        );
        final updated = d.storage
            .getSavedPaymentVerifications()
            .firstWhere((v) => v['settlementId'] == 'stl_900');
        expect(updated['status'], 'confirmed');

        d.homeVm.dispose();
        d.authVm.dispose();
        d.syncService.dispose();
      },
    );
  });
}
