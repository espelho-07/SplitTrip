import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 5 Architecture: LocalDatabaseService Amount Column Precision', () {
    late LocalDatabaseService dbService;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LocalDatabaseService.resetStaticInstance();
      dbService = LocalDatabaseService.inMemory();
    });

    tearDown(() {
      dbService.dispose();
      LocalDatabaseService.resetStaticInstance();
    });

    test('commitAtomicMutationBatch correctly populates amount column from amountInPaise for expenses and settlements', () {
      final tripId = 'trip_alpha_01';
      final success = dbService.commitAtomicMutationBatch(
        updatedExpensesByTrip: {
          tripId: [
            {
              'id': 'exp_001',
              'tripId': tripId,
              'title': 'Base Camp Permit',
              'amountInPaise': 350050, // ₹3,500.50
              'currency': 'INR',
              'paidByMemberId': 'm1',
              'splitType': 'equal',
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
            },
          ],
        },
        updatedSettlementsByTrip: {
          tripId: [
            {
              'id': 'set_001',
              'tripId': tripId,
              'fromMemberId': 'm2',
              'toMemberId': 'm1',
              'amountInPaise': 175025, // ₹1,750.25
              'currency': 'INR',
              'isSettled': false,
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
            },
          ],
        },
      );

      expect(success, isTrue);

      // Verify expenses table has amount populated in rupees
      final expRows = dbService.rawDb.select(
        'SELECT id, title, amount, currency, raw_json FROM expenses WHERE id = ?;',
        ['exp_001'],
      );
      expect(expRows.length, equals(1));
      expect(expRows.first['amount'], equals(3500.50));

      // Verify settlements table has amount populated in rupees
      final setRows = dbService.rawDb.select(
        'SELECT id, from_member_id, to_member_id, amount, currency, is_settled FROM settlements WHERE id = ?;',
        ['set_001'],
      );
      expect(setRows.length, equals(1));
      expect(setRows.first['amount'], equals(1750.25));
    });

    test('migrateFromSharedPreferences correctly populates amount column from amountInPaise during initial import', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'kith_trips',
        jsonEncode([
          {
            'id': 'trip_migrate_01',
            'name': 'Himalayan Trek',
            'currency': 'INR',
            'createdAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
            'members': [
              {'id': 'm1', 'displayName': 'Alice', 'role': 'creator'},
              {'id': 'm2', 'displayName': 'Bob', 'role': 'member'},
            ],
          }
        ]),
      );
      await prefs.setString(
        'kith_expenses_trip_migrate_01',
        jsonEncode([
          {
            'id': 'exp_migrate_001',
            'tripId': 'trip_migrate_01',
            'title': 'Rafting Gear',
            'amountInPaise': 499999, // ₹4,999.99
            'currency': 'INR',
            'paidById': 'm1',
            'createdAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
          }
        ]),
      );
      await prefs.setString(
        'kith_settlements_trip_migrate_01',
        jsonEncode([
          {
            'id': 'set_migrate_001',
            'tripId': 'trip_migrate_01',
            'fromMemberId': 'm2',
            'toMemberId': 'm1',
            'amountInPaise': 249999, // ₹2,499.99
            'currency': 'INR',
            'isSettled': true,
            'createdAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
          }
        ]),
      );

      // Clear pre-seeded inMemory migration flag to test full migration lifecycle
      dbService.rawDb.execute("DELETE FROM migration_metadata WHERE key = 'shared_prefs_migrated_v1';");

      final report = await dbService.migrateFromSharedPreferences(prefs);
      expect(report.isCompleted, isTrue);
      expect(report.alreadyMigrated, isFalse);

      final expRows = dbService.rawDb.select(
        'SELECT id, amount FROM expenses WHERE id = ?;',
        ['exp_migrate_001'],
      );
      expect(expRows.first['amount'], equals(4999.99));

      final setRows = dbService.rawDb.select(
        'SELECT id, amount FROM settlements WHERE id = ?;',
        ['set_migrate_001'],
      );
      expect(setRows.first['amount'], equals(2499.99));
    });
  });

  group('Phase 5 Architecture: TripRepository Security & Financial Authorization Invariants', () {
    late LocalStorageService storage;
    late SyncService syncService;
    late TripRepository tripRepo;

    final creator = GuestUser(
      id: 'usr_creator_01',
      displayName: 'Creator Darpan',
      recoveryKey: 'KEY-001',
      anonymousToken: 'anon_001',
      createdAt: DateTime.now(),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = await LocalStorageService.init();
      await storage.saveUser(creator.toJson());
      syncService = SyncService(storage);
      tripRepo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: ApiClient(),
      );
    });

    test('Trip creator cannot be removed from the trip', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob'],
      );

      final creatorMember = trip.members.firstWhere((m) => m.isCreator);

      expect(
        () => tripRepo.removeMember(
          tripId: trip.id,
          memberId: creatorMember.id,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('The trip creator cannot be removed from the trip.'),
          ),
        ),
      );
    });

    test('Non-creator cannot remove another member', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob', 'Charlie'],
      );

      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob');
      final charlieMember = trip.members.firstWhere((m) => m.displayName == 'Charlie');

      // Impersonate Charlie by using Charlie's trip member userId
      await storage.saveUser({
        'id': charlieMember.userId,
        'displayName': 'Charlie',
      });

      expect(
        () => tripRepo.removeMember(
          tripId: trip.id,
          memberId: bobMember.id,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Only the trip creator or the member themselves can remove this member.'),
          ),
        ),
      );
    });

    test('Member removal is blocked if member has paid expenses', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob'],
      );

      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob');

      // Bob recorded a paid expense
      await storage.saveExpenses(trip.id, [
        {
          'id': 'exp_bob_01',
          'tripId': trip.id,
          'title': 'Dinner at Fisherman Wharf',
          'amountInPaise': 240000,
          'paidById': bobMember.id,
          'paidByMemberId': bobMember.id,
          'splits': [],
        }
      ]);

      expect(
        () => tripRepo.removeMember(
          tripId: trip.id,
          memberId: bobMember.id,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cannot remove a member who has recorded financial activity in this trip.'),
          ),
        ),
      );
    });

    test('Member removal is blocked if member is part of expense splits', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob'],
      );

      final creatorMember = trip.members.firstWhere((m) => m.isCreator);
      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob');

      // Creator paid expense, but Bob has allocated split share
      await storage.saveExpenses(trip.id, [
        {
          'id': 'exp_creator_01',
          'tripId': trip.id,
          'title': 'Beach Villa',
          'amountInPaise': 1000000,
          'paidById': creatorMember.id,
          'splits': [
            {'memberId': creatorMember.id, 'amountInPaise': 500000},
            {'memberId': bobMember.id, 'amountInPaise': 500000},
          ],
        }
      ]);

      expect(
        () => tripRepo.removeMember(
          tripId: trip.id,
          memberId: bobMember.id,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cannot remove a member who has recorded financial activity in this trip.'),
          ),
        ),
      );
    });

    test('Member removal is blocked if member has active settlements', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob'],
      );

      final creatorMember = trip.members.firstWhere((m) => m.isCreator);
      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob');

      // Recorded settlement involving Bob
      await storage.saveTripSettlements(trip.id, [
        {
          'id': 'set_01',
          'tripId': trip.id,
          'fromMemberId': bobMember.id,
          'toMemberId': creatorMember.id,
          'amountInPaise': 50000,
          'isSettled': false,
        }
      ]);

      expect(
        () => tripRepo.removeMember(
          tripId: trip.id,
          memberId: bobMember.id,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cannot remove a member who has recorded financial activity in this trip.'),
          ),
        ),
      );
    });

    test('Eligible member without financial activity is successfully removed and queued in outbox', () async {
      final trip = await tripRepo.createTrip(
        name: 'Goa Holiday',
        creator: creator,
        initialFriendNames: ['Bob'],
      );

      final bobMember = trip.members.firstWhere((m) => m.displayName == 'Bob');
      expect(trip.members.length, equals(2));

      final updatedTrip = await tripRepo.removeMember(
        tripId: trip.id,
        memberId: bobMember.id,
      );

      expect(updatedTrip.members.length, equals(1));
      expect(updatedTrip.members.any((m) => m.id == bobMember.id), isFalse);

      // Verify mutation is queued in sync outbox with MutationType.removeMember
      final outbox = syncService.getAllMutations();
      final removeMutation = outbox.where((m) => m.type == MutationType.removeMember).firstOrNull;
      expect(removeMutation, isNotNull);
      expect(removeMutation!.payload['tripId'], equals(trip.id));
      expect(removeMutation.payload['memberId'], equals(bobMember.id));
    });
  });

  group('Phase 5 Architecture: Financial Precision & Debt Simplification Invariants', () {
    test('calculateEqualSplits distributes remainder paise deterministically with sum invariant', () {
      // Split ₹10.00 (1000 paise) across 3 participants
      final splits = MoneyEngine.calculateEqualSplits(
        totalPaise: 1000,
        participantMemberIds: ['m1', 'm2', 'm3'],
      );

      expect(splits.length, equals(3));
      // 1000 / 3 = 333 remainder 1 paise. First member receives 334.
      expect(splits[0].amountInPaise, equals(334));
      expect(splits[1].amountInPaise, equals(333));
      expect(splits[2].amountInPaise, equals(333));

      final totalDistributed = splits.fold<int>(0, (sum, s) => sum + s.amountInPaise);
      expect(totalDistributed, equals(1000));
    });

    test('SettlementEngine.simplifyDebts eliminates circular debts completely', () {
      // Circular debt:
      // m1 owes m2 ₹100.00 (10000 paise)
      // m2 owes m3 ₹100.00 (10000 paise)
      // m3 owes m1 ₹100.00 (10000 paise)
      final netBalances = {
        'm1': 0, // lent 10000, borrowed 10000 -> 0
        'm2': 0, // lent 10000, borrowed 10000 -> 0
        'm3': 0, // lent 10000, borrowed 10000 -> 0
      };

      final transactions = SettlementEngine.simplifyDebts(netBalances);
      expect(transactions, isEmpty);
    });

    test('SettlementEngine.simplifyDebts resolves multi-party debts with minimal transactions', () {
      // m1 owes m3 ₹50.00 (5000 paise)
      // m2 owes m3 ₹50.00 (5000 paise)
      // Net balances: m1: -5000, m2: -5000, m3: +10000
      final netBalances = {
        'm1': -5000,
        'm2': -5000,
        'm3': 10000,
      };

      final transactions = SettlementEngine.simplifyDebts(netBalances);
      expect(transactions.length, equals(2));

      final totalSettled = transactions.fold<int>(0, (sum, t) => sum + t.amountInPaise);
      expect(totalSettled, equals(10000));
      expect(transactions.every((t) => t.toMemberId == 'm3'), isTrue);
    });
  });
}
