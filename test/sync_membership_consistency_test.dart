import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/expense_merge.dart';
import 'package:kith_app/data/services/sync_service.dart';

void main() {
  group('Sync & Membership Consistency Regression Suite (Manali Trek Scenario)', () {
    test('1. Member Deduplication: Claimed member is NEVER overridden by duplicate virtual member', () {
      final now = DateTime.now();

      // Device A has local trip with creator and a virtual placeholder for Neel
      final localTrip = Trip(
        id: 'trip_manali_trek',
        name: 'Manali Trek',
        emoji: '🏔️',
        currencyCode: 'INR',
        creatorId: 'usr_darpan',
        inviteCode: 'TREK01',
        members: [
          TripMember(
            id: 'mbr_darpan',
            userId: 'usr_darpan',
            displayName: 'Darpan Parmar',
            role: 'creator',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: now.subtract(const Duration(hours: 2)),
          ),
          TripMember(
            id: 'mbr_neel_local_virtual',
            userId: 'unclaimed_usr_neel',
            displayName: 'Neel Vyas',
            role: 'member',
            status: 'unclaimed',
            isClaimed: false,
            isVirtualMember: true,
            joinedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
        createdAt: now.subtract(const Duration(hours: 2)),
        updatedAt: now.subtract(const Duration(hours: 2)),
      );

      // Server returns trip where Neel joined via invite code and is claimed with real UID
      final serverTrip = Trip(
        id: 'trip_manali_trek',
        name: 'Manali Trek',
        emoji: '🏔️',
        currencyCode: 'INR',
        creatorId: 'usr_darpan',
        inviteCode: 'TREK01',
        members: [
          TripMember(
            id: 'mbr_darpan',
            userId: 'usr_darpan',
            displayName: 'Darpan Parmar',
            role: 'creator',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: now.subtract(const Duration(hours: 2)),
          ),
          TripMember(
            id: 'mbr_neel_server_claimed',
            userId: 'usr_neel_real_uid',
            displayName: 'Neel Vyas',
            role: 'member',
            status: 'claimed',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: now.subtract(const Duration(hours: 1)),
          ),
        ],
        createdAt: now.subtract(const Duration(hours: 2)),
        updatedAt: now.subtract(const Duration(hours: 1)),
      );

      // Device A merges remote trip with local trip
      final mergeOutcome = localTrip.mergeWithDetailed(serverTrip);
      final mergedTrip = mergeOutcome.mergedTrip;

      // Assertions
      expect(mergedTrip.members.length, equals(2), reason: 'Should have exactly 2 members, no duplicate virtuals');
      
      final darpanMember = mergedTrip.members.firstWhere((m) => m.userId == 'usr_darpan');
      final neelMember = mergedTrip.members.firstWhere((m) => m.displayName == 'Neel Vyas');

      expect(darpanMember.isVirtual, isFalse);
      expect(neelMember.isVirtual, isFalse, reason: 'Neel Vyas must NOT have [VIRTUAL] badge');
      expect(neelMember.isClaimed, isTrue);
      expect(neelMember.userId, equals('usr_neel_real_uid'));
      expect(neelMember.id, equals('mbr_neel_server_claimed'));

      // Verify that local virtual member ID was remapped to the claimed server member ID
      expect(mergeOutcome.memberIdMap['mbr_neel_local_virtual'], equals('mbr_neel_server_claimed'));
    });

    test('2. Mathematical Balance Accuracy: ₹3,000 spent results in ₹1,000 owed, NOT ₹0', () {
      final now = DateTime.now();

      final members = [
        TripMember(
          id: 'mbr_darpan',
          userId: 'usr_darpan',
          displayName: 'Darpan Parmar',
          role: 'creator',
          isClaimed: true,
          joinedAt: now,
        ),
        TripMember(
          id: 'mbr_neel',
          userId: 'usr_neel',
          displayName: 'Neel Vyas',
          role: 'member',
          isClaimed: true,
          joinedAt: now,
        ),
      ];

      // Stay: Darpan paid ₹2,500 (250,000 paise). Split equally (₹1,250 each).
      final stayExpense = Expense(
        id: 'exp_stay',
        tripId: 'trip_manali_trek',
        title: 'Stay',
        amountInPaise: 250000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_darpan',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 125000),
          ExpenseSplit(memberId: 'mbr_neel', amountInPaise: 125000),
        ],
        createdAt: now.subtract(const Duration(minutes: 5)),
        updatedAt: now.subtract(const Duration(minutes: 5)),
      );

      // General: Neel paid ₹500 (50,000 paise). Split equally (₹250 each).
      final generalExpense = Expense(
        id: 'exp_general',
        tripId: 'trip_manali_trek',
        title: 'General',
        amountInPaise: 50000,
        category: ExpenseCategory.general,
        paidById: 'mbr_neel',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 25000),
          ExpenseSplit(memberId: 'mbr_neel', amountInPaise: 25000),
        ],
        createdAt: now.subtract(const Duration(minutes: 1)),
        updatedAt: now.subtract(const Duration(minutes: 1)),
      );

      final expenses = [stayExpense, generalExpense];

      // Calculate for Device A (Darpan)
      final darpanSummary = BalanceEngine.calculateBalances(
        members: members,
        expenses: expenses,
        settlements: [],
        currentUserId: 'usr_darpan',
      );

      expect(darpanSummary.totalTripSpentInPaise, equals(300000)); // ₹3,000 total spent
      expect(darpanSummary.currentUserNetBalanceInPaise, equals(100000)); // +₹1,000 (Darpan is owed ₹1,000)
      expect(darpanSummary.debtsToReceive.length, equals(1));
      expect(darpanSummary.debtsToReceive.first.fromMemberId, equals('mbr_neel'));
      expect(darpanSummary.debtsToReceive.first.amountInPaise, equals(100000)); // Neel owes Darpan ₹1,000
      expect(darpanSummary.debtsToPay, isEmpty);

      // Calculate for Device B (Neel)
      final neelSummary = BalanceEngine.calculateBalances(
        members: members,
        expenses: expenses,
        settlements: [],
        currentUserId: 'usr_neel',
      );

      expect(neelSummary.totalTripSpentInPaise, equals(300000)); // ₹3,000 total spent
      expect(neelSummary.currentUserNetBalanceInPaise, equals(-100000)); // -₹1,000 (Neel owes ₹1,000)
      expect(neelSummary.debtsToPay.length, equals(1));
      expect(neelSummary.debtsToPay.first.toMemberId, equals('mbr_darpan'));
      expect(neelSummary.debtsToPay.first.amountInPaise, equals(100000)); // Neel owes Darpan ₹1,000
      expect(neelSummary.debtsToReceive, isEmpty);
    });

    test('3. Clock Skew Immunity: Identical expenses do NOT produce spurious localUpdatedIds', () {
      final now = DateTime.now();

      final serverExpense = Expense(
        id: 'exp_stay',
        tripId: 'trip_manali_trek',
        title: 'Stay',
        amountInPaise: 250000,
        category: ExpenseCategory.stay,
        paidById: 'mbr_darpan',
        splits: const [
          ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 125000),
          ExpenseSplit(memberId: 'mbr_neel', amountInPaise: 125000),
        ],
        createdAt: now.subtract(const Duration(minutes: 5)),
        updatedAt: now.subtract(const Duration(minutes: 5)),
      );

      // Local expense has exact same content, but slightly newer timestamp (e.g. 50ms phone clock skew)
      final localCachedExpense = serverExpense.copyWith(
        updatedAt: serverExpense.updatedAt.add(const Duration(milliseconds: 50)),
      );

      final outcome = mergeAuthoritativeExpenses(
        localExpenses: [localCachedExpense],
        serverExpenses: [serverExpense],
        pendingDeletedIds: {},
        pendingUpserts: {}, // No pending edit by user!
        tombstonedIds: {},
      );

      // Must NOT enqueue updateExpense for this expense
      expect(outcome.localUpdatedIds, isEmpty, reason: 'Identical content must never trigger spurious updateExpense');
      expect(outcome.localCreatedIds, isEmpty);
      expect(outcome.expenses.length, equals(1));
    });

    test('4. SyncMutation.toJson serializes tripId and entityId for SQLite consistency', () {
      final now = DateTime.now();
      final mutation = SyncMutation(
        id: 'mut_add_expense_01',
        type: MutationType.addExpense,
        payload: {
          'id': 'exp_01',
          'tripId': 'trip_manali_trek',
          'title': 'Stay',
          'amountInPaise': 250000,
        },
        createdAt: now,
      );

      final json = mutation.toJson();
      expect(json['tripId'], equals('trip_manali_trek'), reason: 'tripId must be serialized in toJson');
      expect(json['entityId'], equals('exp_01'), reason: 'entityId must be serialized in toJson');
    });
  });
}
