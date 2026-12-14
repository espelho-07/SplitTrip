import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/events/app_events.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/trip/trip_members_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Owner merges Meet (Virtual) into Meet -> MembersView removes Meet (Virtual) immediately without leaving screen and consolidates expenses',
    (tester) async {
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final now = DateTime(2026, 12, 14, 10, 0);

      final darpanUser = GuestUser(
        id: 'u_darpan',
        kithId: 'KITH-DARP-0001',
        displayName: 'Darpan',
        recoveryKey: 'KITH-DARP-1111',
        anonymousToken: 'tok_darpan',
        createdAt: now,
      );
      await storage.saveUser(darpanUser.toJson());

      final darpanMember = TripMember(
        id: 'm_darpan',
        userId: darpanUser.id,
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      );
      final meetVirtual = TripMember(
        id: 'm_meet_virtual',
        userId: 'unclaimed_meet',
        displayName: 'Meet Virtual',
        role: 'member',
        status: 'unclaimed',
        isClaimed: false,
        isVirtualMember: true,
        joinedAt: now,
      );
      final meetReal = TripMember(
        id: 'm_meet_real',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        status: 'claimed',
        isClaimed: true,
        isVirtualMember: false,
        joinedAt: now,
      );

      final initialTrip = Trip(
        id: 'trip_merge_ui',
        name: 'Goa Merge Test',
        creatorId: darpanUser.id,
        inviteCode: 'MERGE1',
        currencyCode: 'INR',
        members: [darpanMember, meetVirtual, meetReal],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([initialTrip.toJson()]);

      final exp = Expense(
        id: 'exp_meet_v',
        tripId: initialTrip.id,
        title: 'Scooter Fuel',
        amountInPaise: 50000,
        category: ExpenseCategory.transport,
        paidById: meetVirtual.id,
        splitType: SplitType.equal,
        splits: [
          ExpenseSplit(memberId: darpanMember.id, amountInPaise: 25000),
          ExpenseSplit(memberId: meetVirtual.id, amountInPaise: 25000),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveExpenses(initialTrip.id, [exp.toJson()]);

      // Server returns trip with sourceMemberId removed (authoritative _getMembersForTrip)
      final serverMergedTrip = initialTrip.copyWith(
        members: [darpanMember, meetReal],
        revision: 2,
      );

      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/members/merge')) {
          return http.Response(
            jsonEncode({'data': serverMergedTrip.toJson()}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/trips/${initialTrip.id}')) {
          return http.Response(
            jsonEncode({'data': initialTrip.toJson()}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/expenses')) {
          return http.Response(
            jsonEncode({'data': [exp.toJson()]}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'data': {'ok': true}}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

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
      final authVm = AuthViewModel(userRepo: UserRepository(authService: authService));

      final tripDetailVm = TripDetailViewModel(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        storage: storage,
        eventBus: eventBus,
        enablePeriodicHeartbeat: false,
      );
      await tripDetailVm.loadTrip(initialTrip.id, darpanUser.id);

      final emittedUpdated = <TripUpdatedEvent>[];
      eventBus.on<TripUpdatedEvent>().listen(emittedUpdated.add);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<TripRepository>.value(value: tripRepo),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
            ChangeNotifierProvider<TripDetailViewModel>.value(value: tripDetailVm),
          ],
          child: MaterialApp(
            home: TripMembersView(tripId: initialTrip.id),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Before merge: 3 members including Meet Virtual
      expect(tripDetailVm.trip!.members.where((m) => !m.isMerged).length, 3);
      expect(find.text('Meet Virtual'), findsOneWidget);
      expect(find.text('Meet'), findsOneWidget);

      // Owner executes merge WITHOUT leaving TripMembersView
      await tripDetailVm.mergeMembers(
        sourceMemberId: meetVirtual.id,
        canonicalMemberId: meetReal.id,
        currentUserId: darpanUser.id,
      );
      await tester.pumpAndSettle();

      // Immediately disappears from Owner's UI & member count drops from 3 -> 2
      expect(find.text('Meet Virtual'), findsNothing);
      expect(find.text('Meet'), findsOneWidget);
      expect(tripDetailVm.trip!.members.where((m) => !m.isMerged).length, 2);

      // Repository cache & SQLite have 2 active members, no stale sourceMemberId
      final refreshedTrips = await tripRepo.getTrips();
      final storedTrip = refreshedTrips.firstWhere((t) => t.id == initialTrip.id);
      expect(storedTrip.members.where((m) => !m.isMerged).length, 2);
      expect(storedTrip.members.any((m) => m.id == meetVirtual.id && !m.isMerged), isFalse);

      // Expenses & balances remain consolidated under Meet
      final consolidatedExp = expenseRepo.getCachedExpenses(initialTrip.id).first;
      expect(consolidatedExp.paidById, meetReal.id);
      expect(consolidatedExp.splits.any((s) => s.memberId == meetReal.id && s.amountInPaise == 25000), isTrue);
      expect(emittedUpdated.length, greaterThanOrEqualTo(1));

      tripDetailVm.dispose();
      authVm.dispose();
      syncService.dispose();
      eventBus.dispose();
      db.dispose();
    },
  );
}
