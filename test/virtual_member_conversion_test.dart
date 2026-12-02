import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineStubApiClient extends ApiClient {
  @override
  Future<dynamic> post(String path, {dynamic body}) async {
    throw StateError('offline');
  }
}

void main() {
  test('Automatic backend account-deletion payload hydrates member as Virtual Member', () {
    final now = DateTime(2026, 12, 1).toIso8601String();
    final trip = Trip.fromJson({
      'id': 'trip-sync-1',
      'name': 'Spiti Valley',
      'currencyCode': 'INR',
      'creatorId': 'u-owner',
      'inviteCode': 'SPITI1',
      'createdAt': now,
      'updatedAt': now,
      'members': [
        {
          'id': 'm-owner',
          'userId': 'u-owner',
          'displayName': 'Darpan',
          'role': 'creator',
          'joinedAt': now,
          'isVirtual': false,
        },
        {
          'id': 'm-rahul',
          'userId': null,
          'displayName': 'Rahul',
          'role': 'member',
          'joinedAt': now,
          'isVirtual': true,
          'isVirtualMember': true,
          'isClaimed': false,
          'status': 'VIRTUAL_CONVERTED',
        },
      ],
    });

    final rahul = trip.members.firstWhere((m) => m.id == 'm-rahul');
    expect(rahul.isVirtual, isTrue);
    expect(rahul.status, 'VIRTUAL_CONVERTED');
    expect(rahul.userId, isEmpty);
    expect(rahul.displayName, 'Rahul');
  });

  test(
      'TripRepository.convertMemberToVirtual preserves balances and supports later re-merge',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    final syncService = SyncService(storage);
    final repo = TripRepository(
      storage: storage,
      apiClient: _OfflineStubApiClient(),
      syncService: syncService,
    );

    final now = DateTime(2026, 12, 1, 12, 0);
    final initialTrip = Trip(
      id: 'trip-conv-1',
      name: 'Manali Trek',
      currencyCode: 'INR',
      creatorId: 'u-owner',
      inviteCode: 'MNL123',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(
          id: 'm-owner',
          userId: 'u-owner',
          displayName: 'Darpan',
          role: 'creator',
          joinedAt: now,
        ),
        TripMember(
          id: 'm-neel',
          userId: 'u-neel',
          displayName: 'Neel',
          role: 'member',
          joinedAt: now,
        ),
      ],
    );
    await storage.saveTrips([initialTrip.toJson()]);

    final exp = Expense(
      id: 'exp-1',
      tripId: 'trip-conv-1',
      title: 'Campsite',
      amountInPaise: 200000,
      category: ExpenseCategory.stay,
      paidById: 'm-owner',
      splitType: SplitType.equal,
      splits: const [
        ExpenseSplit(memberId: 'm-owner', amountInPaise: 100000),
        ExpenseSplit(memberId: 'm-neel', amountInPaise: 100000),
      ],
      createdAt: now,
      updatedAt: now,
    );
    await storage.saveExpenses('trip-conv-1', [exp.toJson()]);

    // 1. Convert uninstalled member Neel to Virtual Member
    final convertedTrip = await repo.convertMemberToVirtual(
      tripId: 'trip-conv-1',
      memberId: 'm-neel',
    );
    final virtualNeel =
        convertedTrip.members.firstWhere((m) => m.id == 'm-neel');
    expect(virtualNeel.isVirtual, isTrue);
    expect(virtualNeel.status, 'VIRTUAL_CONVERTED');
    expect(virtualNeel.userId, isEmpty);

    // 2. Balance math remains 100% intact (Owner is owed ₹1,000 = 100000 paise)
    final summary = BalanceEngine.calculateBalances(
      members: convertedTrip.members,
      expenses: [exp],
      settlements: const [],
      currentUserId: 'u-owner',
    );
    expect(summary.currentUserNetBalanceInPaise, 100000);

    // 3. Reinstall & re-merge into a newly joined member
    final withReinstalled = await repo.addMember(
      tripId: 'trip-conv-1',
      displayName: 'Neel Reinstalled',
    );
    final newNeel = withReinstalled.members
        .firstWhere((m) => m.displayName == 'Neel Reinstalled');

    final mergedTrip = await repo.mergeVirtualMember(
      tripId: 'trip-conv-1',
      sourceVirtualMemberId: 'm-neel',
      targetMemberId: newNeel.id,
    );
    final activeMembers = mergedTrip.members.where((m) => !m.isMerged).toList();
    expect(activeMembers.any((m) => m.id == newNeel.id), isTrue);
    expect(activeMembers.any((m) => m.id == 'm-neel'), isFalse);

    syncService.dispose();
  });
}
