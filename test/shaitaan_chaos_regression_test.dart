import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/widgets/wax_seal_button.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/balance_engine.dart';
import 'package:kith_app/domain/engine/hisab_reconciliation.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:kith_app/domain/engine/settlement_engine.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/cloud/cloud_sync_sheet.dart';
import 'package:kith_app/presentation/views/profile/account_deleted_farewell_view.dart';
import 'package:kith_app/presentation/views/trip/join_trip_code_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/partial_payment_ledger_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_refresh_dialogs.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 2, 12, 0);

  test('Workflow 3: MoneyEngine boundary conditions & zero 1-paisa leak', () {
    // 1 paisa across 3 members
    final onePaisaSplits = MoneyEngine.calculateEqualSplits(
      totalPaise: 1,
      participantMemberIds: const ['m1', 'm2', 'm3'],
    );
    expect(onePaisaSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 1);

    // ₹99,99,999.99 (999999999 paise) across 7 members
    final hugeSplits = MoneyEngine.calculateEqualSplits(
      totalPaise: 999999999,
      participantMemberIds: const ['m1', 'm2', 'm3', 'm4', 'm5', 'm6', 'm7'],
    );
    expect(
      hugeSplits.fold<int>(0, (s, e) => s + e.amountInPaise),
      999999999,
    );
    expect(MoneyEngine.validateSplits(999999999, hugeSplits), isTrue);

    // 100000 paise / 3
    final threeWay = MoneyEngine.calculateEqualSplits(
      totalPaise: 100000,
      participantMemberIds: const ['m1', 'm2', 'm3'],
    );
    expect(threeWay.fold<int>(0, (s, e) => s + e.amountInPaise), 100000);

    // Shares with 0-share member
    final shareSplits = MoneyEngine.calculateSharesSplits(
      totalPaise: 10000,
      shares: const {'m1': 2, 'm2': 1, 'm3': 0},
    );
    expect(shareSplits.firstWhere((s) => s.memberId == 'm3').amountInPaise, 0);
    expect(shareSplits.fold<int>(0, (s, e) => s + e.amountInPaise), 10000);

    // Percentage mismatch or >100% throws ArgumentError (prevents negative last-member remainder)
    expect(
      () => MoneyEngine.calculatePercentageSplits(
        totalPaise: 10000,
        percentages: const {'m1': 50.0, 'm2': 49.99},
      ),
      throwsArgumentError,
    );
    expect(
      () => MoneyEngine.calculatePercentageSplits(
        totalPaise: 10000,
        percentages: const {'m1': 80.0, 'm2': 40.0},
      ),
      throwsArgumentError,
    );
  });

  test('Workflow 4 & 6: Partial payment Hisab reconciliation & circular debt zero-sum', () {
    final members = [
      TripMember(id: 'm1', userId: 'u1', displayName: 'A', joinedAt: now),
      TripMember(id: 'm2', userId: 'u2', displayName: 'B', joinedAt: now),
      TripMember(
        id: 'm3',
        userId: '',
        displayName: 'C (Virtual)',
        isVirtualMember: true,
        joinedAt: now,
      ),
    ];

    final expPartial = Expense(
      id: 'exp-partial',
      tripId: 't1',
      title: 'Hotel',
      amountInPaise: 770000,
      category: ExpenseCategory.stay,
      paidById: 'm1',
      splitType: SplitType.equal,
      splits: const [
        ExpenseSplit(memberId: 'm1', amountInPaise: 385000),
        ExpenseSplit(memberId: 'm2', amountInPaise: 385000),
      ],
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      remainingAmountInPaise: 420000,
      paymentStatus: ExpensePaymentStatus.partiallyPaid,
      partialPayments: [
        ExpensePartialPayment(
          id: 'pp-1',
          expenseId: 'exp-partial',
          tripId: 't1',
          paidByMemberId: 'm1',
          amountInPaise: 350000,
          paymentMethod: 'upi',
          note: 'Advance',
          paidAt: now,
          createdAt: now,
        ),
      ],
    );

    final expCircular1 = Expense(
      id: 'exp-c1',
      tripId: 't1',
      title: 'Cab',
      amountInPaise: 30000,
      category: ExpenseCategory.transport,
      paidById: 'm2',
      splits: const [
        ExpenseSplit(memberId: 'm2', amountInPaise: 15000),
        ExpenseSplit(memberId: 'm3', amountInPaise: 15000),
      ],
      createdAt: now,
      updatedAt: now,
    );

    final expCircular2 = Expense(
      id: 'exp-c2',
      tripId: 't1',
      title: 'Snacks',
      amountInPaise: 30000,
      category: ExpenseCategory.food,
      paidById: 'm3',
      splits: const [
        ExpenseSplit(memberId: 'm1', amountInPaise: 15000),
        ExpenseSplit(memberId: 'm3', amountInPaise: 15000),
      ],
      createdAt: now,
      updatedAt: now,
    );

    final hisab = computeHisabReconciliation(
      fromMemberId: 'm1',
      toMemberId: 'm2',
      expenses: [expPartial],
    );
    expect(
      hisab.totalPartialPaidInPaise + hisab.totalPartialRemainingInPaise,
      hisab.totalPartialExpenseBillInPaise,
    );
    expect(hisab.totalPartialPaidInPaise, 350000);
    expect(hisab.totalPartialRemainingInPaise, 420000);

    final summary = BalanceEngine.calculateBalances(
      members: members,
      expenses: [expPartial, expCircular1, expCircular2],
      settlements: const [],
      currentUserId: 'u1',
    );
    final algebraicSum = summary.memberNetBalances.values.fold<int>(0, (a, b) => a + b);
    expect(algebraicSum, 0, reason: 'Net balances across all members must sum to 0 paise');

    final simplified = SettlementEngine.simplifyDebts(summary.memberNetBalances);
    expect(simplified.every((t) => t.amountInPaise > 0), isTrue);
  });

  test('Workflow 8: TripSyncSecurityGuard rejects tampered HMAC & wrong-trip payloads', () {
    final secretA = List<int>.generate(32, (i) => i + 1);
    final secretB = List<int>.generate(32, (i) => i + 101);
    final mutation = SyncMutation(
      id: 'mut-1',
      type: MutationType.addExpense,
      payload: const {'id': 'exp-1', 'tripId': 'trip-A', 'amountInPaise': 10000},
      createdAt: now,
      clientMutationId: 'mut-1',
    );

    final envelope = TripSyncSecurityGuard.signEnvelopeWithSecret(
      tripSyncSecret: secretA,
      tripId: 'trip-A',
      senderId: 'u1',
      layer: 'lan',
      senderDeviceId: 'dev-1',
      mutations: [mutation],
    );

    // Wrong trip secret rejected
    expect(
      () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
        tripSyncSecret: secretB,
        envelope: envelope,
      ),
      throwsA(anything),
    );

    // Tampered signature rejected
    final tampered = TripSignedSyncEnvelope(
      version: envelope.version,
      layer: envelope.layer,
      tripId: envelope.tripId,
      senderId: envelope.senderId,
      senderDeviceId: envelope.senderDeviceId,
      clientMutationIds: envelope.clientMutationIds,
      payloadHash: envelope.payloadHash,
      nonceBase64: envelope.nonceBase64,
      ciphertextBase64: envelope.ciphertextBase64,
      signature: 'deadbeef' * 8,
      timestampMs: envelope.timestampMs,
    );
    expect(
      () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
        tripSyncSecret: secretA,
        envelope: tampered,
      ),
      throwsA(anything),
    );
  });

  testWidgets('Workflow 12: Compact 320dp viewport renders key views without RenderFlex overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    final syncService = SyncService(storage);
    final connectivity = ConnectivityService(
      syncService: syncService,
      initialOnline: true,
      overrideOnlineForTesting: true,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => true,
    );

    final trip = Trip(
      id: 't1',
      name: 'Compact Screen Stress Trip',
      currencyCode: 'INR',
      creatorId: 'u1',
      inviteCode: 'CMP123',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(id: 'm1', userId: 'u1', displayName: 'Darpan', joinedAt: now),
      ],
    );
    final exp = Expense(
      id: 'e1',
      tripId: 't1',
      title: 'Hotel Advance',
      amountInPaise: 770000,
      category: ExpenseCategory.stay,
      paidById: 'm1',
      splits: const [ExpenseSplit(memberId: 'm1', amountInPaise: 770000)],
      createdAt: now,
      updatedAt: now,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      remainingAmountInPaise: 420000,
    );

    // 1. JoinTripCodeView at 320dp
    await tester.pumpWidget(const MaterialApp(home: JoinTripCodeView()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    // 2. AccountDeletedFarewellView at 320dp
    await tester.pumpWidget(const MaterialApp(home: AccountDeletedFarewellView()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    // 3. PartialPaymentLedgerSheet at 320dp
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PartialPaymentLedgerSheet(
            expense: exp,
            trip: trip,
            currentUserId: 'u1',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    // 4. CloudSyncSheet at 320dp
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SyncService>.value(value: syncService),
          ChangeNotifierProvider<ConnectivityService>.value(value: connectivity),
        ],
        child: const MaterialApp(
          home: Scaffold(body: CloudSyncSheet(autoSyncOnOpen: false)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    // 5. WaxSealButton & OfflineTravelerDialog at 320dp
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: WaxSealButton(onStamped: () {})),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfflineTravelerDialog(onScanQr: () {}),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    connectivity.dispose();
    syncService.dispose();
  });
}
