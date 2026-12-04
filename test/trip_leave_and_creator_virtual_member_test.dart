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
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_members_view.dart';

void main() {
  group('Trip Membership Rules: Leave Trip & Creator-Only Virtual Members', () {
    test(
      'TripRepository.leaveTrip converts leaving member to VIRTUAL with 0-paisa drift and removes trip from local dashboard',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final eventBus = AppEventBus();
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
          eventBus: eventBus,
        );

        final now = DateTime.now();
        final trip = Trip(
          id: 'trip_leave_1',
          name: 'Coorg Trip',
          creatorId: 'usr_creator',
          inviteCode: 'CRG123',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_creator',
              userId: 'usr_creator',
              displayName: 'Creator',
              role: 'creator',
              joinedAt: now,
            ),
            TripMember(
              id: 'm_bob',
              userId: 'usr_bob',
              displayName: 'Bob',
              role: 'member',
              joinedAt: now,
            ),
          ],
        );
        await storage.saveTrips([trip.toJson()]);

        final expense = Expense(
          id: 'exp_1',
          tripId: trip.id,
          title: 'Homestay',
          amountInPaise: 200000,
          paidById: 'm_creator',
          category: ExpenseCategory.stay,
          splits: const [
            ExpenseSplit(memberId: 'm_creator', amountInPaise: 100000),
            ExpenseSplit(memberId: 'm_bob', amountInPaise: 100000),
          ],
          createdAt: now,
          updatedAt: now,
        );

        final convertedTrip = await tripRepo.leaveTrip(
          tripId: trip.id,
          currentUserId: 'usr_bob',
        );

        // Trip removed from leaving user's active local trips
        expect(storage.getSavedTrips(), isEmpty);

        // Bob's member row converted in-place to VIRTUAL_CONVERTED with same ID & displayName
        final bobConverted = convertedTrip.members.firstWhere((m) => m.id == 'm_bob');
        expect(bobConverted.isVirtualMember, isTrue);
        expect(bobConverted.userId, isEmpty);
        expect(bobConverted.status, equals('VIRTUAL_CONVERTED'));
        expect(bobConverted.displayName, equals('Bob'));

        // Ledger integrity: 0-paisa drift
        final net = SettlementEngine.computeTripNetBalances(
          members: convertedTrip.members,
          expenses: [expense],
        );
        expect(net.netBalances['m_creator'], equals(100000));
        expect(net.netBalances['m_bob'], equals(-100000));
        expect(
          net.netBalances.values.fold<int>(0, (a, b) => a + b),
          equals(0),
        );
      },
    );

    testWidgets(
      'TripMembersView hides Add Virtual Member for non-creator and shows it for creator',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final apiClient = ApiClient();
        final authService = AuthService(storage: storage, apiClient: apiClient);
        final userRepo = UserRepository(authService: authService);
        final syncService = SyncService(storage);
        final tripRepo = TripRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );
        final expenseRepo = ExpenseRepository(
          storage: storage,
          syncService: syncService,
          apiClient: apiClient,
        );

        final now = DateTime.now();
        final trip = Trip(
          id: 'trip_perm_1',
          name: 'Ladakh Ride',
          creatorId: 'usr_creator',
          inviteCode: 'LDK999',
          createdAt: now,
          updatedAt: now,
          members: [
            TripMember(
              id: 'm_creator',
              userId: 'usr_creator',
              displayName: 'Creator',
              role: 'creator',
              joinedAt: now,
            ),
            TripMember(
              id: 'm_member',
              userId: 'usr_member',
              displayName: 'Member',
              role: 'member',
              joinedAt: now,
            ),
          ],
        );
        await storage.saveTrips([trip.toJson()]);

        // 1. Logged in as non-creator -> Add Virtual Member MUST be hidden
        final memberUser = GuestUser(
          id: 'usr_member',
          displayName: 'Member',
          recoveryKey: 'KITH-MEMB-1234',
          anonymousToken: 'tok_mem',
          createdAt: now,
        );
        await storage.saveUser(memberUser.toJson());
        final authVm1 = AuthViewModel(userRepo: userRepo);
        final tripDetailVm1 = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        tripDetailVm1.hydrateLocally(trip.id, memberUser.id);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm1),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm1),
            ],
            child: const MaterialApp(
              home: TripMembersView(tripId: 'trip_perm_1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('add_virtual_member_btn')), findsNothing);
        expect(find.text('Add Virtual Member'), findsNothing);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('members_leave_trip_btn')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(const ValueKey('members_leave_trip_btn')), findsOneWidget);

        // 2. Logged in as creator -> Add Virtual Member MUST be visible
        final creatorUser = GuestUser(
          id: 'usr_creator',
          displayName: 'Creator',
          recoveryKey: 'KITH-CREA-1234',
          anonymousToken: 'tok_cre',
          createdAt: now,
        );
        await storage.saveUser(creatorUser.toJson());
        final authVm2 = AuthViewModel(userRepo: userRepo);
        final tripDetailVm2 = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: storage,
        );
        tripDetailVm2.hydrateLocally(trip.id, creatorUser.id);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm2),
              ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm2),
            ],
            child: const MaterialApp(
              home: TripMembersView(tripId: 'trip_perm_1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('add_virtual_member_btn')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(const ValueKey('add_virtual_member_btn')), findsOneWidget);
        expect(find.text('Add Virtual Member'), findsOneWidget);
      },
    );
  });
}
