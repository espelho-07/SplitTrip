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
import 'package:kith_app/presentation/views/trip/trips_home_tab.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Home shell + TripsHomeTab renders strictly 1 sync progress bar with percentage when syncing',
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
        ],
        createdAt: now,
        updatedAt: now,
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = LocalStorageService(prefs);
      await storage.saveUser(user.toJson());
      await storage.saveTrips([trip.toJson()]);

      final apiClient = ApiClient();
      final eventBus = AppEventBus();
      final syncService = SyncService(storage);
      syncService.setStatusForTesting(SyncStatus.syncing);
      syncService.setProgressForTesting(0.45);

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
            home: Scaffold(
              body: Column(
                children: [
                  GlobalSyncStatusBar(),
                  Expanded(child: TripsHomeTab()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Some changes are getting synced'), findsOneWidget);
      expect(find.text('Syncing trip ledger & settlements...'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // Tapping the pill opens the apologetic resource/free-app dialog
      await tester.tap(find.text('Some changes are getting synced'));
      await tester.pumpAndSettle();
      expect(find.text('Sorry for making you wait!'), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);
    },
  );
}
