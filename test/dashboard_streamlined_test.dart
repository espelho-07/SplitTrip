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

  testWidgets(
    'DashboardTab shows current trip, collapsible Payments & History with inline confirm, and bottom Quick Access',
    (tester) async {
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

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      await storage.saveUser(user.toJson());
      await storage.saveTrips([trip.toJson()]);
      await storage.savePaymentVerifications([
        {
          'id': 'pvr_set_1',
          'settlementId': 'set_1',
          'tripId': 'trip_goa',
          'tripName': 'Goa Beach Trip',
          'payerName': 'Meet',
          'receiverName': 'Darpan',
          'receiverUserId': 'u_darpan',
          'amountInPaise': 46667,
          'status': 'pending_verification',
        },
      ]);
      await storage.saveTripSettlements('trip_goa', [
        {
          'id': 'set_hist_1',
          'tripId': 'trip_goa',
          'fromMemberId': 'm_meet',
          'toMemberId': 'm_darpan',
          'payerName': 'Meet',
          'receiverName': 'Darpan',
          'amountInPaise': 50000,
          'status': 'confirmed',
          'isSettled': true,
          'createdAt': now.toIso8601String(),
        },
      ]);

      final apiClient = ApiClient();
      final eventBus = AppEventBus();
      final syncService = SyncService(storage);
      final authService = AuthService(storage: storage, apiClient: apiClient);
      final tripRepo = TripRepository(
        apiClient: apiClient,
        storage: storage,
        syncService: syncService,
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

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DashboardTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Current trip spotlight is visible, bulky list headers are gone
      expect(find.text('CURRENT TRIP'), findsOneWidget);
      expect(find.text('Goa Beach Trip'), findsWidgets);
      expect(find.text('Your Trips'), findsNothing);

      // 2. Collapsible Payments & History bar is expanded with inline confirmation & history
      expect(find.byKey(const Key('home_payments_history_toggle')), findsOneWidget);
      expect(find.text('Payments & History'), findsOneWidget);
      expect(find.text('Received ✓'), findsOneWidget);
      expect(find.text('Not Received'), findsOneWidget);
      expect(find.text('RECENT HISTORY'), findsOneWidget);

      // Collapse Payments & History bar
      await tester.tap(find.byKey(const Key('home_payments_history_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Received ✓'), findsNothing);

      // Re-expand Payments & History bar
      await tester.tap(find.byKey(const Key('home_payments_history_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Received ✓'), findsOneWidget);

      // 3. Bottom Quick Access bar is present
      await tester.scrollUntilVisible(
        find.text('QUICK ACCESS'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('QUICK ACCESS'), findsOneWidget);
      expect(find.byKey(const Key('home_qa_add_expense')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_new_trip')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_scan_qr')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_payments')), findsOneWidget);
    },
  );
}
