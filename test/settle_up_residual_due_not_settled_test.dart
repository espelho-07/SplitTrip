import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/settlement_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Residual active due (₹33.33) MUST NOT show Settled badge when an earlier ₹1,333.33 settlement exists in Settlement History',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final now = DateTime(2026, 12, 13, 17, 0);

      final nellUser = GuestUser(
        id: 'u_nell',
        kithId: 'KITH-NELL-0001',
        displayName: 'nell',
        recoveryKey: 'KITH-NELL-1111',
        anonymousToken: 'tok_nell',
        createdAt: now,
      );
      await storage.saveUser(nellUser.toJson());

      final nell = TripMember(
        id: 'm_nell',
        userId: nellUser.id,
        displayName: 'nell',
        role: 'creator',
        joinedAt: now,
      );
      final meet = TripMember(
        id: 'm_meet',
        userId: 'u_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      );
      final trip = Trip(
        id: 'trip_manali_residual',
        name: 'Manali Trip',
        creatorId: nell.userId,
        inviteCode: 'MANALI',
        currencyCode: 'INR',
        members: [nell, meet],
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveTrips([trip.toJson()]);

      // Total Meet share owed to nell = 133333 + 3333 = 136666 paise (₹1,366.66)
      final exp = Expense(
        id: 'exp_manali_1',
        tripId: trip.id,
        title: 'Hotel & Stay',
        amountInPaise: 273332,
        category: ExpenseCategory.stay,
        paidById: nell.id,
        splitType: SplitType.equal,
        splits: [
          ExpenseSplit(memberId: nell.id, amountInPaise: 136666),
          ExpenseSplit(memberId: meet.id, amountInPaise: 136666),
        ],
        createdAt: now,
        updatedAt: now,
      );

      // Earlier confirmed settlement: Meet paid nell ₹1,333.33 -> leaves ₹33.33 residual due!
      final historicalSettlement = <String, dynamic>{
        'id': 'stl_old_1333',
        'tripId': trip.id,
        'fromMemberId': meet.id,
        'toMemberId': nell.id,
        'fromUserId': meet.userId,
        'toUserId': nell.userId,
        'fromName': 'Meet',
        'toName': 'nell',
        'amountInPaise': 133333,
        'status': 'confirmed',
        'isSettled': true,
        'createdAt': now.toIso8601String(),
      };
      await storage.saveTripSettlements(trip.id, [historicalSettlement]);

      final balanceBefore = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: [exp],
        settlements: [historicalSettlement],
        currentUserId: nell.userId,
      );
      expect(balanceBefore.currentUserNetBalanceInPaise, 3333);
      expect(balanceBefore.pairwiseSettlements.length, 1);
      expect(balanceBefore.pairwiseSettlements.first.amountInPaise, 3333);

      final mockHttp = MockClient((req) async => http.Response(jsonEncode({'data': {'ok': true}}), 200));
      final apiClient = ApiClient(httpClient: mockHttp);
      final syncService = SyncService(storage);
      final eventBus = AppEventBus();
      final expenseRepo = ExpenseRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalStorageService>.value(value: storage),
            Provider<ExpenseRepository>.value(value: expenseRepo),
            Provider<SyncService>.value(value: syncService),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SettlementSheet(
                trip: trip,
                balanceSummary: balanceBefore,
                currentUserId: nell.userId,
                onRecordTransfer: (fromId, toId, amt, {fromName, toName, paymentReference, recipientUpiId, paymentStatus}) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active residual ₹33.33 due MUST NOT render the green "Settled" badge!
      expect(find.text('₹33.33'), findsWidgets);
      expect(find.text('Remind'), findsOneWidget);
      expect(find.text('View in detail'), findsOneWidget);
      expect(find.text('Settled'), findsNothing);

      // Once Meet pays the remaining ₹33.33 -> net balance drops to ₹0, My Dues (0)
      final finalSettlement = <String, dynamic>{
        'id': 'stl_final_33',
        'tripId': trip.id,
        'fromMemberId': meet.id,
        'toMemberId': nell.id,
        'fromUserId': meet.userId,
        'toUserId': nell.userId,
        'amountInPaise': 3333,
        'status': 'confirmed',
        'isSettled': true,
        'createdAt': now.toIso8601String(),
      };
      final balanceAfter = BalanceEngine.calculateBalances(
        members: trip.members,
        expenses: [exp],
        settlements: [historicalSettlement, finalSettlement],
        currentUserId: nell.userId,
      );
      expect(balanceAfter.currentUserNetBalanceInPaise, 0);
      expect(balanceAfter.pairwiseSettlements, isEmpty);

      syncService.dispose();
      eventBus.dispose();
      db.dispose();
    },
  );
}
