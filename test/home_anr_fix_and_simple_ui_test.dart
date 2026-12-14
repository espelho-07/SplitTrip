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
    'Restored simple Home UI settles without rebuild loops and opens Payments & History sheet',
    (tester) async {
      final now = DateTime.now().toUtc();
      final user = GuestUser(
        id: 'u_darpan',
        kithId: 'KITH-DARP-0001',
        displayName: 'Darpan',
        recoveryKey: 'KITH-DARP-1111',
        anonymousToken: 'tok_darpan',
        createdAt: now,
      );
      final trips = [
        Trip(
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
        ),
        Trip(
          id: 'trip_manali',
          name: 'Manali Trip',
          creatorId: user.id,
          inviteCode: 'MNL456',
          currencyCode: 'INR',
          members: [
            TripMember(
              id: 'm_darpan2',
              userId: user.id,
              displayName: 'Darpan',
              role: 'creator',
              joinedAt: now,
            ),
          ],
          createdAt: now.subtract(const Duration(days: 5)),
          updatedAt: now.subtract(const Duration(days: 5)),
        ),
      ];

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      await storage.saveUser(user.toJson());
      await storage.saveTrips(trips.map((t) => t.toJson()).toList());
      await storage.savePaymentVerifications([
        {
          'id': 'pvr_1',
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
          'id': 'set_1',
          'tripId': 'trip_goa',
          'fromMemberId': 'm_meet',
          'toMemberId': 'm_darpan',
          'payerName': 'Meet',
          'receiverName': 'Darpan',
          'amountInPaise': 46667,
          'status': 'pending_verification',
          'isSettled': false,
          'createdAt': now.subtract(const Duration(minutes: 15)).toIso8601String(),
        },
      ]);

      final apiClient = ApiClient();
      final eventBus = AppEventBus();
      final syncService = SyncService(storage);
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
      homeVm.hydrateCachedTrips(user.id);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<SyncService>.value(value: syncService),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DashboardTab()),
          ),
        ),
      );

      // Must settle cleanly within 10 frames (zero infinite loops / startup dialogs)
      final frames = await tester.pumpAndSettle();
      expect(frames, lessThanOrEqualTo(10));

      // Simple Home UI checks
      expect(find.text('Hi, Darpan'), findsOneWidget);
      expect(find.text("What's the plan today?"), findsOneWidget);
      expect(find.text('Goa Beach Trip'), findsOneWidget);
      expect(find.text('My Balances'), findsOneWidget);
      expect(find.text('YOU ARE OWED'), findsOneWidget);
      expect(find.text('YOU OWE'), findsOneWidget);
      expect(find.text('Quick Actions'), findsOneWidget);
      expect(find.byKey(const Key('home_qa_add_expense')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_add_trip')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_payments_history')), findsOneWidget);
      expect(find.byKey(const Key('home_qa_join_qr')), findsOneWidget);

      // Tap Payments & History quick action -> opens unified sheet
      await tester.tap(find.byKey(const Key('home_qa_payments_history')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('payments_and_history_sheet')), findsOneWidget);
      expect(find.text('PENDING CONFIRMATIONS'), findsOneWidget);
      expect(find.text('Received ✓'), findsOneWidget);
      expect(find.text('Not Received'), findsOneWidget);
      expect(find.text('SETTLEMENT HISTORY'), findsOneWidget);
      expect(find.text('Resend Alert'), findsOneWidget);
    },
  );
}
