// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/payment/payment_models.dart';
import 'package:kith_app/core/payment/payment_service.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/core/services/kith_widget_service.dart';
import 'package:kith_app/core/services/security_lock_service.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/repositories/user_repository.dart';
import 'package:kith_app/data/services/auth_service.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/deterministic_ledger_reconciler.dart';
import 'package:kith_app/domain/engine/expense_merge.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_partial_payment.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/settlement_transaction.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/domain/services/notification_service.dart';
import 'package:kith_app/presentation/viewmodels/auth_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/currency_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/home_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/theme_viewmodel.dart';
import 'package:kith_app/presentation/viewmodels/trip_detail_viewmodel.dart';
import 'package:kith_app/presentation/views/sync/offline_synchronization_sheet.dart';
import 'package:kith_app/presentation/views/trip/trip_detail_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';

class _IsolatedPrefs extends Fake implements SharedPreferences {
  final Map<String, Object> _store = {};

  @override
  String? getString(String key) => _store[key] as String?;

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }

  @override
  List<String>? getStringList(String key) {
    final val = _store[key];
    return val is List<String> ? List<String>.from(val) : null;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    _store[key] = List<String>.from(value);
    return true;
  }

  @override
  bool? getBool(String key) => _store[key] as bool?;

  @override
  Future<bool> setBool(String key, bool value) async {
    _store[key] = value;
    return true;
  }

  @override
  int? getInt(String key) => _store[key] as int?;

  @override
  Future<bool> setInt(String key, int value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _store.remove(key);
    return true;
  }

  @override
  bool containsKey(String key) => _store.containsKey(key);

  @override
  Set<String> getKeys() => _store.keys.toSet();

  @override
  Future<bool> clear() async {
    _store.clear();
    return true;
  }
}

class _DeviceHarness {
  final LocalStorageService storage;
  final SyncService syncService;
  final ExpenseRepository expenseRepo;
  final MutualQrReconciliationService mutualQr;
  final CascadeOfflineSyncOrchestrator orchestrator;
  final ConnectivityService connectivity;
  final AppEventBus eventBus;

  _DeviceHarness._({
    required this.storage,
    required this.syncService,
    required this.expenseRepo,
    required this.mutualQr,
    required this.orchestrator,
    required this.connectivity,
    required this.eventBus,
  });

  static Future<_DeviceHarness> create({
    required String deviceId,
    required String userId,
    required String displayName,
    required Map<String, dynamic> tripJson,
  }) async {
    final storage = LocalStorageService(_IsolatedPrefs());
    await storage.saveDeviceId(deviceId);
    await storage.saveUser({'id': userId, 'displayName': displayName});
    await storage.saveTrips([Map<String, dynamic>.from(tripJson)]);

    final eventBus = AppEventBus();
    final syncService = SyncService(storage);
    final connectivity = ConnectivityService(
      overrideOnlineForTesting: false,
      enableNativeNetworkEvents: false,
    );
    final apiClient = ApiClient();
    final expenseRepo = ExpenseRepository(
      storage: storage,
      syncService: syncService,
      apiClient: apiClient,
      eventBus: eventBus,
      connectivityService: connectivity,
    );
    final mutualQr = MutualQrReconciliationService(
      storage: storage,
      syncService: syncService,
      eventBus: eventBus,
    );
    final bleService = BleDiscoveryService();
    final p2p = P2PSyncService(storage, syncService, bleService: bleService);
    final orchestrator = CascadeOfflineSyncOrchestrator(
      bleLayer: BleGattSyncLayer(
        bleService: bleService,
        syncService: syncService,
        storage: storage,
      ),
      lanLayer: NearbyLanAutoLayer(
        p2pService: p2p,
        syncService: syncService,
        storage: storage,
      ),
      syncService: syncService,
      connectivity: connectivity,
      storage: storage,
      eventBus: eventBus,
      mutualQrService: mutualQr,
    );

    return _DeviceHarness._(
      storage: storage,
      syncService: syncService,
      expenseRepo: expenseRepo,
      mutualQr: mutualQr,
      orchestrator: orchestrator,
      connectivity: connectivity,
      eventBus: eventBus,
    );
  }

  void dispose() {
    connectivity.dispose();
  }
}

Map<String, dynamic> _sharedTripJson({
  String tripId = 'trip-goa-recon',
  String inviteCode = 'GOA999',
  String secret = '00112233445566778899aabbccddeeff',
}) => {
  'id': tripId,
  'name': 'Goa Mutual Sync Trip',
  'inviteCode': inviteCode,
  'p2pTripSecret': secret,
  'creatorId': 'u1',
  'createdAt': '2026-11-29T08:00:00.000Z',
  'updatedAt': '2026-11-29T08:00:00.000Z',
  'members': [
    {
      'id': 'mbr_1',
      'userId': 'u1',
      'displayName': 'Darpan',
      'role': 'creator',
      'status': 'claimed',
      'isClaimed': true,
      'isVirtual': false,
    },
    {
      'id': 'mbr_2',
      'userId': 'u2',
      'displayName': 'Rohan',
      'role': 'member',
      'status': 'claimed',
      'isClaimed': true,
      'isVirtual': false,
    },
    {
      'id': 'mbr_3',
      'userId': 'u3',
      'displayName': 'Meera',
      'role': 'member',
      'status': 'claimed',
      'isClaimed': true,
      'isVirtual': false,
    },
  ],
};

List<TripMember> _sharedMembers() {
  final trip = Trip.fromJson(_sharedTripJson());
  return trip.members;
}

Expense _makeExpense({
  required String id,
  required String title,
  required int amountInPaise,
  required String paidById,
  required DateTime createdAt,
  DateTime? updatedAt,
  bool isPartialPaymentEnabled = false,
  int? paidAmountInPaise,
  List<ExpensePartialPayment> partialPayments = const [],
}) {
  final memberShare = amountInPaise ~/ 3;
  final remainder = amountInPaise - (memberShare * 3);
  return Expense(
    id: id,
    tripId: 'trip-goa-recon',
    title: title,
    amountInPaise: amountInPaise,
    category: ExpenseCategory.food,
    paidById: paidById,
    paidByMap: {
      paidById: isPartialPaymentEnabled
          ? (paidAmountInPaise ?? 0)
          : amountInPaise,
    },
    splitType: SplitType.equal,
    splits: [
      ExpenseSplit(memberId: 'mbr_1', amountInPaise: memberShare + remainder),
      ExpenseSplit(memberId: 'mbr_2', amountInPaise: memberShare),
      ExpenseSplit(memberId: 'mbr_3', amountInPaise: memberShare),
    ],
    createdAt: createdAt,
    updatedAt: updatedAt ?? createdAt,
    isPartialPaymentEnabled: isPartialPaymentEnabled,
    paidAmountInPaise: paidAmountInPaise ?? amountInPaise,
    remainingAmountInPaise:
        amountInPaise - (paidAmountInPaise ?? amountInPaise),
    paymentStatus: isPartialPaymentEnabled
        ? ((paidAmountInPaise ?? 0) >= amountInPaise
            ? ExpensePaymentStatus.paidFull
            : ExpensePaymentStatus.partiallyPaid)
        : ExpensePaymentStatus.paidFull,
    partialPayments: partialPayments,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeterministicLedgerReconciler', () {
    test(
      '1. Strictly orders expenses, partial payments, and settlements by (logicalTimestamp ASC, createdAtMs ASC, id ASC)',
      () {
        final members = _sharedMembers();
        final t1 = DateTime.utc(2026, 11, 29, 10, 0, 0);
        final t2 = DateTime.utc(2026, 11, 29, 10, 5, 0);

        // Same timestamps for exp_b and exp_a -> must tie-break strictly by id ASC
        final expA = _makeExpense(
          id: 'exp_a',
          title: 'Breakfast',
          amountInPaise: 90000,
          paidById: 'mbr_1',
          createdAt: t1,
        );
        final expB = _makeExpense(
          id: 'exp_b',
          title: 'Scooter Fuel',
          amountInPaise: 60000,
          paidById: 'mbr_2',
          createdAt: t1,
        );
        final expC = _makeExpense(
          id: 'exp_c',
          title: 'Dinner',
          amountInPaise: 30000,
          paidById: 'mbr_3',
          createdAt: t2,
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 30000,
          partialPayments: [
            ExpensePartialPayment(
              id: 'pp_2',
              expenseId: 'exp_c',
              tripId: 'trip-goa-recon',
              paidByMemberId: 'mbr_3',
              amountInPaise: 20000,
              paidAt: t2,
              createdAt: t2,
            ),
            ExpensePartialPayment(
              id: 'pp_1',
              expenseId: 'exp_c',
              tripId: 'trip-goa-recon',
              paidByMemberId: 'mbr_3',
              amountInPaise: 10000,
              paidAt: t1,
              createdAt: t1,
            ),
          ],
        );

        final stl2 = SettlementTransaction(
          id: 'stl_2',
          fromMemberId: 'mbr_3',
          toMemberId: 'mbr_1',
          amountInPaise: 10000,
          isSettled: true,
          status: PaymentStatus.confirmed,
          settledAt: t2,
        );
        final stl1 = SettlementTransaction(
          id: 'stl_1',
          fromMemberId: 'mbr_2',
          toMemberId: 'mbr_1',
          amountInPaise: 5000,
          isSettled: true,
          status: PaymentStatus.confirmed,
          settledAt: t1,
        );

        // Provide scrambled input order on Device A vs Device B
        final snapA = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [expC, expB, expA],
          settlements: [stl2, stl1],
        );
        final snapB = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [expB, expA, expC],
          settlements: [stl1, stl2],
        );

        expect(
          snapA.sortedExpenses.map((e) => e.id).toList(),
          equals(['exp_a', 'exp_b', 'exp_c']),
        );
        expect(
          snapB.sortedExpenses.map((e) => e.id).toList(),
          equals(['exp_a', 'exp_b', 'exp_c']),
        );
        expect(
          snapA.sortedExpenses.last.partialPayments.map((p) => p.id).toList(),
          equals(['pp_1', 'pp_2']),
        );
        expect(
          snapA.sortedSettlements.map((s) => s.id).toList(),
          equals(['stl_1', 'stl_2']),
        );
        expect(
          snapA.fingerprint,
          matches(RegExp(r'^LEDGER-[0-9A-F]{6}$')),
        );
        expect(snapA.fingerprint, equals(snapB.fingerprint));
        expect(snapA.netBalancesInPaise, equals(snapB.netBalancesInPaise));

        // Explicit logicalTimestamp overrides wall-clock createdAt ordering
        final overrideSnap = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [expA, expB, expC],
          logicalTimestampsById: {'exp_c': 1, 'exp_b': 2, 'exp_a': 3},
        );
        expect(
          overrideSnap.sortedExpenses.map((e) => e.id).toList(),
          equals(['exp_c', 'exp_b', 'exp_a']),
        );
      },
    );

    test(
      '2. Fingerprint changes deterministically on amount, paidAmount, deletion, settlement, or versionVector mutation',
      () {
        final members = _sharedMembers();
        final t1 = DateTime.utc(2026, 11, 29, 10, 0, 0);

        final baseExpense = _makeExpense(
          id: 'exp_1',
          title: 'Hotel',
          amountInPaise: 90000,
          paidById: 'mbr_1',
          createdAt: t1,
        );

        final baseSnap = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [baseExpense],
        );
        final diffAmountSnap = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [baseExpense.copyWith(amountInPaise: 90003, paidAmountInPaise: 90003)],
        );
        final deletedSnap = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [baseExpense.copyWith(isDeleted: true)],
        );
        final versionBumpSnap = DeterministicLedgerReconciler.reconcile(
          members: members,
          expenses: [baseExpense],
          versionVectorsById: {'exp_1': {'dev-a': 2}},
        );

        expect(diffAmountSnap.fingerprint, isNot(equals(baseSnap.fingerprint)));
        expect(deletedSnap.fingerprint, isNot(equals(baseSnap.fingerprint)));
        expect(versionBumpSnap.fingerprint, isNot(equals(baseSnap.fingerprint)));
      },
    );
  });

  group('MutualQrReconciliationService (2-Step Offline Protocol)', () {
    test(
      '3. Offline Device A (Exp 1 & 2) + Device B (Exp 3) converge via Step 1 + Delta QR Step 2 to identical ordered list, balances, and LEDGER-XXXXXX',
      () async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        final t1 = DateTime.utc(2026, 11, 29, 10, 0);
        final t2 = DateTime.utc(2026, 11, 29, 10, 5);
        final t3 = DateTime.utc(2026, 11, 29, 10, 10);

        // Device A adds Exp 1 & Exp 2 offline (plus later Expense added in reverse timestamp to prove ordering)
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_2',
            title: 'Lunch Shack',
            amountInPaise: 60000,
            paidById: 'mbr_2',
            createdAt: t2,
          ),
        );
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_1',
            title: 'Airport Cab',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: t1,
          ),
        );

        // Device B adds Exp 3 offline
        await devB.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_3',
            title: 'Sunset Kayaking',
            amountInPaise: 30000,
            paidById: 'mbr_3',
            createdAt: t3,
          ),
        );

        // Phase 1: Device A builds QR -> Device B scans
        final phase1Qr = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );
        expect(phase1Qr.qrString, startsWith(MutualQrReconciliationService.envelopePrefix));
        expect(phase1Qr.includedMutationCount, equals(2));

        final outcomeOnB = await devB.mutualQr.importAndReconcileQrPayload(
          phase1Qr.qrString,
          expectedTripId: 'trip-goa-recon',
        );

        // Device B has offline Exp 3 that A lacks -> Step 2 Delta QR with ONLY 1 mutation!
        expect(outcomeOnB.status, equals(MutualQrSyncStatus.needsReturnScan));
        expect(outcomeOnB.appliedCount, equals(2));
        expect(outcomeOnB.missingCountForPeer, equals(1));
        expect(outcomeOnB.statusBanner, contains('Step 2: Let Friend Scan Back (1 item)'));
        expect(outcomeOnB.returnDeltaQr, isNotNull);
        expect(outcomeOnB.returnDeltaQr!.phase, equals(2));
        expect(outcomeOnB.returnDeltaQr!.includedMutationCount, equals(1));
        expect(
          outcomeOnB.snapshot.sortedExpenses.map((e) => e.id).toList(),
          equals(['exp_1', 'exp_2', 'exp_3']),
        );

        // Phase 2: Device A scans Device B's compact Delta QR
        final outcomeOnA = await devA.mutualQr.importAndReconcileQrPayload(
          outcomeOnB.returnDeltaQr!.qrString,
          expectedTripId: 'trip-goa-recon',
        );

        expect(outcomeOnA.status, equals(MutualQrSyncStatus.verifiedIdentical));
        expect(outcomeOnA.appliedCount, equals(1));
        expect(outcomeOnA.missingCountForPeer, equals(0));
        expect(
          outcomeOnA.statusBanner,
          contains('Verified: Both Phones Identical (A = B) • Code: ${outcomeOnA.localFingerprint}'),
        );

        // Both devices converge to exact same ordered expenses, exact net balances, and exact fingerprint!
        final finalExpA = devA.expenseRepo.getCachedExpenses('trip-goa-recon');
        final finalExpB = devB.expenseRepo.getCachedExpenses('trip-goa-recon');
        expect(
          finalExpA.map((e) => '${e.id}:${e.amountInPaise}').toList(),
          equals(finalExpB.map((e) => '${e.id}:${e.amountInPaise}').toList()),
        );
        expect(
          finalExpA.map((e) => e.id).toList(),
          equals(['exp_3', 'exp_2', 'exp_1']),
        );
        expect(
          outcomeOnA.localFingerprint,
          equals(outcomeOnB.localFingerprint),
        );
        // Net balances across ₹900 (paid mbr_1) + ₹600 (paid mbr_2) + ₹300 (paid mbr_3), ₹600 each share:
        // mbr_1: +30000, mbr_2: 0, mbr_3: -30000
        expect(
          outcomeOnA.snapshot.netBalancesInPaise,
          equals({'mbr_1': 30000, 'mbr_2': 0, 'mbr_3': -30000}),
        );
        expect(
          outcomeOnB.snapshot.netBalancesInPaise,
          equals(outcomeOnA.snapshot.netBalancesInPaise),
        );

        // Rescanning an already processed QR is 100% idempotent with zero duplication
        final replayOutcome = await devA.mutualQr.importAndReconcileQrPayload(
          outcomeOnB.returnDeltaQr!.qrString,
          expectedTripId: 'trip-goa-recon',
        );
        expect(replayOutcome.appliedCount, equals(0));
        expect(replayOutcome.status, equals(MutualQrSyncStatus.verifiedIdentical));
        expect(
          devA.expenseRepo.getCachedExpenses('trip-goa-recon').length,
          equals(3),
        );
      },
    );

    test(
      '4. Security & pagination: rejects tampered/non-member QR packets and reassembles multi-page chunks out of order',
      () async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final outsider = await _DeviceHarness.create(
          deviceId: 'dev-evil',
          userId: 'u_outsider',
          displayName: 'Attacker',
          tripJson: _sharedTripJson(
            tripId: 'other-trip',
            secret: 'ffffffffffffffffffffffffffffffff',
          ),
        );
        addTearDown(() {
          devA.dispose();
          outsider.dispose();
        });

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_sec_1',
            title: 'Private Villa',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 12, 0),
          ),
        );

        final qrA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );

        // Non-member cannot import A's trip QR even on the same physical device range
        await expectLater(
          () => outsider.mutualQr.importAndReconcileQrPayload(
            qrA.qrString,
            expectedTripId: 'trip-goa-recon',
          ),
          throwsA(isA<InvalidTripSyncSignatureException>()),
        );
        expect(outsider.storage.getSavedExpenses('trip-goa-recon'), isEmpty);

        // Tampering even 1 character inside Mutual QR envelope is rejected
        final mid = qrA.qrString.length ~/ 2;
        final flipChar = qrA.qrString[mid] == 'A' ? 'B' : 'A';
        final tamperedQr =
            '${qrA.qrString.substring(0, mid)}$flipChar${qrA.qrString.substring(mid + 1)}';
        await expectLater(
          () => devA.mutualQr.importAndReconcileQrPayload(
            tamperedQr,
            expectedTripId: 'trip-goa-recon',
          ),
          throwsA(isA<InvalidTripSyncSignatureException>()),
        );

        // Multi-page splitting & out-of-order reassembly
        final longSynthetic = 'kith_mqr:${'X' * 2500}';
        final pages = MutualQrReconciliationService.splitQrPages(longSynthetic);
        expect(pages.length, equals(3));

        final assembler = QrPageAssembler();
        expect(assembler.addScannedCode(pages[2]), isNull);
        expect(assembler.addScannedCode(pages[0]), isNull);
        final reassembled = assembler.addScannedCode(pages[1]);
        expect(reassembled, equals(longSynthetic));
      },
    );

    test(
      '4b. Partial payments and settlements added across independent offline phones converge with zero clock drift',
      () async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        final t0 = DateTime.utc(2026, 11, 29, 8, 30);
        // Device A creates a partial-payment expense + records an installment
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_partial_1',
            title: 'Beach Resort',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: t0,
            isPartialPaymentEnabled: true,
            paidAmountInPaise: 30000,
            partialPayments: [
              ExpensePartialPayment(
                id: 'pp_advance',
                expenseId: 'exp_partial_1',
                tripId: 'trip-goa-recon',
                paidByMemberId: 'mbr_1',
                amountInPaise: 30000,
                paidAt: t0,
                createdAt: t0,
              ),
            ],
          ),
        );
        // Step 1 sync so both phones know exp_partial_1
        final initialQrA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );
        final step1OnB = await devB.mutualQr.importAndReconcileQrPayload(
          initialQrA.qrString,
          expectedTripId: 'trip-goa-recon',
        );
        expect(step1OnB.status, equals(MutualQrSyncStatus.verifiedIdentical));

        // Now Device A records second installment while offline, Device B records a settlement while offline
        await devA.expenseRepo.recordPartialPayment(
          tripId: 'trip-goa-recon',
          expenseId: 'exp_partial_1',
          amountInPaise: 30000,
          paidByMemberId: 'mbr_2',
          paymentMethod: 'upi',
        );
        await devB.expenseRepo.recordSettlement(
          tripId: 'trip-goa-recon',
          fromMemberId: 'mbr_3',
          toMemberId: 'mbr_1',
          amountInPaise: 15000,
          settlementId: 'stl_offline_1',
          paymentStatus: 'confirmed',
        );

        // Exchange A -> B -> A via Mutual QR
        final q1A = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );
        final bOutcome = await devB.mutualQr.importAndReconcileQrPayload(
          q1A.qrString,
          expectedTripId: 'trip-goa-recon',
        );
        expect(bOutcome.status, equals(MutualQrSyncStatus.needsReturnScan));
        expect(bOutcome.returnDeltaQr, isNotNull);

        final aOutcome = await devA.mutualQr.importAndReconcileQrPayload(
          bOutcome.returnDeltaQr!.qrString,
          expectedTripId: 'trip-goa-recon',
        );
        expect(aOutcome.status, equals(MutualQrSyncStatus.verifiedIdentical));

        final snapA = devA.mutualQr.computeTripReconciliationSnapshot('trip-goa-recon');
        final snapB = devB.mutualQr.computeTripReconciliationSnapshot('trip-goa-recon');
        expect(snapA.fingerprint, equals(snapB.fingerprint));
        expect(snapA.netBalancesInPaise, equals(snapB.netBalancesInPaise));
        expect(
          snapA.sortedPartialPayments.map((p) => '${p.id}:${p.amountInPaise}').toList(),
          equals(snapB.sortedPartialPayments.map((p) => '${p.id}:${p.amountInPaise}').toList()),
        );
        expect(
          snapA.sortedSettlements.map((s) => '${s.id}:${s.amountInPaise}').toList(),
          equals(snapB.sortedSettlements.map((s) => '${s.id}:${s.amountInPaise}').toList()),
        );
      },
    );
  });

  group('OfflineQrSyncSheet Guided 2-Step Widget Flow', () {
    testWidgets(
      '5. Displays Step 2 banner on Device B after scanning A, and identical LEDGER-XXXXXX Verified ✓ badge on both screens',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_ui_1',
            title: 'Ferry Tickets',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 9, 0),
          ),
        );
        await devB.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_ui_2',
            title: 'Beach Umbrellas',
            amountInPaise: 30000,
            paidById: 'mbr_2',
            createdAt: DateTime.utc(2026, 11, 29, 9, 30),
          ),
        );

        final phase1OnA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );

        Future<void> Function(String rawCode)? detectedOnB;
        Future<void> Function(String rawCode)? detectedOnA;

        // ── Render Device B Sheet ────────────────────────────────────────────
        await tester.pumpWidget(
          ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
            value: devB.orchestrator,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: OfflineQrSyncSheet(
                  key: const ValueKey('sheet_dev_b'),
                  showResultCartoonDialogs: false,
                  tripId: 'trip-goa-recon',
                  orchestrator: devB.orchestrator,
                  mutualQrService: devB.mutualQr,
                  scannerBuilder: (_, onDetect) {
                    detectedOnB = onDetect;
                    return const Center(child: Text('Mock Scanner B'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap "Scan Friend's QR" tab on Device B & scan Device A's Phase 1 QR
        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        expect(detectedOnB, isNotNull);

        await detectedOnB!(phase1OnA.qrString);
        await tester.pumpAndSettle();

        // Device B switches to "Step 2: Let Friend Scan Back (1 missing item)"
        expect(find.byKey(const Key('mutual_qr_step2_banner')), findsOneWidget);
        expect(
          find.textContaining('Step 2: Let Friend Scan Back (1 missing item)'),
          findsOneWidget,
        );
        final convergedSnapshotB = devB.mutualQr.computeTripReconciliationSnapshot(
          'trip-goa-recon',
        );
        final expectedFp = convergedSnapshotB.fingerprint;
        expect(
          find.textContaining(expectedFp),
          findsWidgets,
        );

        // Capture B's Step 2 Delta QR string before confirming on B
        final deltaOutcomeB = await devB.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
          excludeMutationIds: phase1OnA.knownMutationIds.toSet(),
        );
        expect(deltaOutcomeB.includedMutationCount, equals(1));

        // Friend scanned back -> confirm on Device B
        final confirmBtnFinder = find.byKey(
          const Key('mutual_qr_confirm_step2_button'),
        );
        await tester.ensureVisible(confirmBtnFinder);
        await tester.pumpAndSettle();
        await tester.tap(confirmBtnFinder);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('mutual_qr_verified_banner')), findsOneWidget);
        expect(
          find.text('$expectedFp • A = B Verified ✓'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // ── Render Device A Sheet & Scan B's Delta QR ────────────────────────
        await tester.pumpWidget(
          ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
            value: devA.orchestrator,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: OfflineQrSyncSheet(
                  key: const ValueKey('sheet_dev_a'),
                  showResultCartoonDialogs: false,
                  tripId: 'trip-goa-recon',
                  orchestrator: devA.orchestrator,
                  mutualQrService: devA.mutualQr,
                  scannerBuilder: (_, onDetect) {
                    detectedOnA = onDetect;
                    return const Center(child: Text('Mock Scanner A'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        await detectedOnA!(deltaOutcomeB.qrString);
        await tester.pumpAndSettle();

        // Device A automatically converges and shows matching LEDGER-XXXXXX • A = B Verified ✓!
        expect(find.byKey(const Key('mutual_qr_verified_banner')), findsOneWidget);
        expect(
          find.text('$expectedFp • A = B Verified ✓'),
          findsOneWidget,
        );
        expect(
          find.text('Verified: Both Phones Identical (A = B) • Code: $expectedFp'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '6. Shows security rejection banner inside OfflineQrSyncSheet on tampered QR payload',
      (tester) async {
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: _sharedTripJson(),
        );
        addTearDown(devA.dispose);

        Future<void> Function(String rawCode)? onDetect;

        await tester.pumpWidget(
          ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
            value: devA.orchestrator,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: OfflineQrSyncSheet(
                  key: const ValueKey('sheet_tamper_test'),
                  showResultCartoonDialogs: false,
                  tripId: 'trip-goa-recon',
                  orchestrator: devA.orchestrator,
                  mutualQrService: devA.mutualQr,
                  scannerBuilder: (_, cb) {
                    onDetect = cb;
                    return const Center(child: Text('Mock Scanner'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        await onDetect!('kith_mqr:INVALID_TAMPERED_DATA');
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('mutual_qr_error_banner')), findsOneWidget);
        expect(
          find.textContaining('Security Check Rejected'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Cross-Layer Convergence (BLE, LAN/Hotspot, TripDetailView Badge)', () {
    test(
      '7. BLE GATT and Hotspot signed offline sync layers expose matching LEDGER-XXXXXX fingerprints and canonical ordering',
      () async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-a',
          userId: 'u1',
        );
        await devB.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-b',
          userId: 'u2',
        );

        final t1 = DateTime.utc(2026, 11, 29, 10, 0);
        final t2 = DateTime.utc(2026, 11, 29, 10, 5);
        final t3 = DateTime.utc(2026, 11, 29, 10, 10);

        // Device A adds Exp 1 & Exp 2 offline; sends via Layer 1 BLE GATT to Device B
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_1',
            title: 'Bus Tickets',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: t1,
          ),
        );
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_2',
            title: 'Snack Stop',
            amountInPaise: 60000,
            paidById: 'mbr_2',
            createdAt: t2,
          ),
        );
        final blePacketFromA = TripSyncSecurityGuard.encodeGattPacket(
          storage: devA.storage,
          tripId: 'trip-goa-recon',
          mutations: devA.syncService.getPendingMutationsForTrip('trip-goa-recon'),
          senderId: 'u1',
          senderDeviceId: 'dev-a',
        );

        final bleResOnB = await devB.orchestrator.importGattPacket(
          blePacketFromA,
          expectedTripId: 'trip-goa-recon',
        );
        expect(bleResOnB.success, isTrue);
        expect(bleResOnB.mutationsReceived, equals(2));
        expect(devB.orchestrator.lastSyncMethod, equals('BLE'));
        expect(
          devB.orchestrator.lastLedgerFingerprint,
          matches(RegExp(r'^LEDGER-[0-9A-F]{6}$')),
        );
        expect(
          devB.orchestrator.lastLedgerFingerprint,
          equals(devA.orchestrator.lastLedgerFingerprint),
        );

        // Now Device B adds Exp 3 offline and sends via Layer 3 Hotspot envelope to Device A
        await devB.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_3',
            title: 'Kayak Rental',
            amountInPaise: 30000,
            paidById: 'mbr_3',
            createdAt: t3,
          ),
        );
        final hotspotEnvFromB = TripSyncSecurityGuard.signEnvelope(
          storage: devB.storage,
          tripId: 'trip-goa-recon',
          layer: TripSyncSecurityGuard.layerHotspot,
          mutations: devB.syncService.getPendingMutationsForTrip('trip-goa-recon'),
          senderId: 'u2',
          senderDeviceId: 'dev-b',
        ).toWireJson();

        final hotspotResOnA = await devA.orchestrator.importLanEnvelope(
          hotspotEnvFromB,
          expectedTripId: 'trip-goa-recon',
          expectedLayer: TripSyncSecurityGuard.layerHotspot,
        );
        expect(hotspotResOnA.success, isTrue);
        expect(devA.orchestrator.lastSyncMethod, equals('Hotspot'));
        expect(
          devA.orchestrator.lastLedgerFingerprint,
          equals(devB.orchestrator.lastLedgerFingerprint),
        );

        final finalExpA = devA.expenseRepo.getCachedExpenses('trip-goa-recon');
        final finalExpB = devB.expenseRepo.getCachedExpenses('trip-goa-recon');
        expect(
          finalExpA.map((e) => e.id).toSet(),
          equals({'exp_1', 'exp_2', 'exp_3'}),
        );
        expect(
          finalExpB.map((e) => e.id).toSet(),
          equals({'exp_1', 'exp_2', 'exp_3'}),
        );
        expect(
          devA.orchestrator.lastLedgerSnapshot!.netBalancesInPaise,
          equals(devB.orchestrator.lastLedgerSnapshot!.netBalancesInPaise),
        );
      },
    );

    testWidgets(
      '8. TripDetailView renders matching LEDGER-XXXXXX • A = B ✓ verification badge after BLE sync completes',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_tv_1',
            title: 'Beach Hut',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 10, 0),
          ),
        );

        final currentUser = GuestUser(
          id: 'u2',
          displayName: 'Rohan',
          recoveryKey: 'TEST-1111-2222-3333',
          anonymousToken: 'tok_u2',
          createdAt: DateTime(2026, 11, 29),
        );
        final authService = AuthService(
          storage: devB.storage,
          apiClient: ApiClient(),
        );
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();

        final tripRepo = TripRepository(
          storage: devB.storage,
          syncService: devB.syncService,
          apiClient: ApiClient(),
          eventBus: devB.eventBus,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: devB.expenseRepo,
          storage: devB.storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: devB.expenseRepo,
          storage: devB.storage,
          eventBus: devB.eventBus,
          connectivityService: devB.connectivity,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip('trip-goa-recon', currentUser.id);

        final notificationService = NotificationService(devB.storage);
        final securityService = SecurityLockService(devB.storage);
        final themeVm = ThemeViewModel(storage: devB.storage);
        final widgetService = KithWidgetService(storage: devB.storage);
        final p2p = P2PSyncService(
          devB.storage,
          devB.syncService,
          bleService: BleDiscoveryService(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: devB.storage),
              Provider<ApiClient>.value(value: ApiClient()),
              Provider<SyncService>.value(value: devB.syncService),
              Provider<P2PSyncService>.value(value: p2p),
              ChangeNotifierProvider<ConnectivityService>.value(
                value: devB.connectivity,
              ),
              ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                value: devB.orchestrator,
              ),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: devB.expenseRepo),
              Provider<NotificationService>.value(value: notificationService),
              ChangeNotifierProvider<SecurityLockService>.value(
                value: securityService,
              ),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
              ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
              ChangeNotifierProvider(
                create: (_) => CurrencyViewModel(storage: devB.storage),
              ),
              ChangeNotifierProvider<KithWidgetService>.value(
                value: widgetService,
              ),
              Provider<PaymentService>(create: (_) => PaymentService()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const TripDetailView(tripId: 'trip-goa-recon'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Simulate receiving Device A's expense over BLE GATT while TripDetailView is open
        final blePacket = TripSyncSecurityGuard.encodeGattPacket(
          storage: devA.storage,
          tripId: 'trip-goa-recon',
          mutations: devA.syncService.getPendingMutationsForTrip('trip-goa-recon'),
          senderId: 'u1',
          senderDeviceId: 'dev-a',
        );
        await devB.orchestrator.importGattPacket(
          blePacket,
          expectedTripId: 'trip-goa-recon',
        );
        await tester.pumpAndSettle();

        final expectedFp = TripSyncSecurityGuard.computeTripLedgerSnapshot(
          storage: devA.storage,
          tripId: 'trip-goa-recon',
        ).fingerprint;

        expect(
          find.byKey(const Key('trip_ledger_verification_badge')),
          findsOneWidget,
        );
        expect(
          find.text('Synced via BLE • Code: $expectedFp'),
          findsOneWidget,
        );
        expect(find.text('A = B ✓'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Composite Deduplication, Staged QR Progress & OfflineSyncSheet UX', () {
    test(
      '9. Trip-scoped expenseCompositeKey deduplicates matching offline & SQLite expenses into 1 canonical row',
      () async {
        final keyA = DeterministicLedgerReconciler.computeExpenseCompositeKey(
          tripId: 'trip-goa-recon',
          title: '  Hotel  Advance ',
          amountInPaise: 350000,
          paidByMemberId: 'mbr_1',
          createdAt: DateTime.utc(2026, 11, 29, 9, 15),
        );
        final keyB = DeterministicLedgerReconciler.computeExpenseCompositeKey(
          tripId: 'trip-goa-recon',
          title: 'hotel advance',
          amountInPaise: 350000,
          paidByMemberId: 'mbr_1',
          createdAt: DateTime.parse('2026-11-29T18:30:00+05:30'),
        );
        expect(keyA, equals(keyB));

        // 1) SyncService / MutualQr merge across two offline phones logging same expense with different UUIDs
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        final expA = _makeExpense(
          id: 'exp_a_111',
          title: '  Hotel  Advance ',
          amountInPaise: 350000,
          paidById: 'mbr_1',
          createdAt: DateTime.utc(2026, 11, 29, 9, 15),
        );
        final expB = _makeExpense(
          id: 'exp_b_999',
          title: 'hotel advance',
          amountInPaise: 350000,
          paidById: 'mbr_1',
          createdAt: DateTime.utc(2026, 11, 29, 13, 0),
        );

        await devA.expenseRepo.addExpense(expA);
        await devB.expenseRepo.addExpense(expB);

        final qrA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );
        final outcomeB = await devB.mutualQr.importAndReconcileQrPayload(
          qrA.qrString,
          expectedTripId: 'trip-goa-recon',
        );

        // Merged into 1 canonical row (no duplicate) with canonical id 'exp_a_111'
        expect(outcomeB.snapshot.sortedExpenses.length, equals(1));
        expect(outcomeB.snapshot.sortedExpenses.single.id, equals('exp_a_111'));
        expect(
          devB.expenseRepo.getCachedExpenses('trip-goa-recon').length,
          equals(1),
        );

        // 2) ExpenseMerge (Cloud + Local) also collapses same composite key into 1 row
        final mergeOutcome = mergeAuthoritativeExpenses(
          localExpenses: [expA],
          serverExpenses: [expB],
          pendingDeletedIds: const {},
          pendingUpserts: const {},
          tombstonedIds: const {},
        );
        expect(mergeOutcome.expenses.length, equals(1));
        expect(mergeOutcome.expenses.single.id, equals('exp_a_111'));

        // 3) SQLite LocalDatabaseService enforces UNIQUE(trip_id, expense_composite_key)
        final db = LocalDatabaseService.inMemory();
        addTearDown(db.dispose);
        final idxRows = db.rawDb.select("PRAGMA index_list('expenses');");
        expect(
          idxRows.any(
            (r) =>
                r['name'] == 'idx_expenses_trip_composite' &&
                r['unique'] == 1,
          ),
          isTrue,
        );

        db.commitAtomicMutationBatch(
          updatedExpensesByTrip: {
            'trip-goa-recon': [expA.toJson(), expB.toJson()],
          },
        );
        final storedRows = db.getSavedExpenses('trip-goa-recon');
        expect(storedRows.length, equals(1));
        expect(storedRows.single['id'], equals('exp_a_111'));
        expect(storedRows.single['expenseCompositeKey'], equals(keyA));
      },
    );

    testWidgets(
      '10. OfflineQrSyncSheet drives animated progress stages (25% -> 60% -> 90% -> 100%) on QR scan',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_prog_1',
            title: 'Catamaran Ride',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 10, 0),
          ),
        );
        final qrA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );

        // Verify exact progress callbacks emitted by MutualQrReconciliationService
        final observedStages = <(int, String)>[];
        await devB.mutualQr.importAndReconcileQrPayload(
          qrA.qrString,
          expectedTripId: 'trip-goa-recon',
          onProgress: (p, label) => observedStages.add(((p * 100).round(), label)),
        );
        expect(
          observedStages.map((s) => s.$1).toList(),
          equals([25, 60, 90, 100]),
        );
        expect(
          observedStages[0].$2,
          equals('Verifying trip membership & HMAC signature...'),
        );
        expect(
          observedStages[1].$2,
          equals('Merging & deduplicating trip expenses...'),
        );
        expect(
          observedStages[2].$2,
          equals('Sorting timeline & recalculating paise balances...'),
        );
        expect(
          observedStages[3].$2,
          startsWith('Synced & Verified (A = B) • Code: LEDGER-'),
        );

        // Also verify widget progress UI mid-flight and at 100% completion
        final freshB = await _DeviceHarness.create(
          deviceId: 'dev-b2',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(freshB.dispose);

        Future<void> Function(String)? onDetect;
        await tester.pumpWidget(
          ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
            value: freshB.orchestrator,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: OfflineQrSyncSheet(
                  key: const ValueKey('sheet_progress_test'),
                  showResultCartoonDialogs: false,
                  tripId: 'trip-goa-recon',
                  orchestrator: freshB.orchestrator,
                  mutualQrService: freshB.mutualQr,
                  syncStageAnimationDuration: const Duration(milliseconds: 400),
                  scannerBuilder: (_, cb) {
                    onDetect = cb;
                    return const Center(child: Text('Mock Scanner'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();

        await onDetect!(qrA.qrString);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('mutual_qr_sync_progress_bar')), findsOneWidget);
        expect(find.text('25%'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 160));
        expect(find.text('60%'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 140));
        expect(find.text('90%'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(find.text('100%'), findsOneWidget);
        expect(
          find.textContaining('Synced & Verified (A = B) • Code: LEDGER-'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '11. OfflineSynchronizationSheet renders Dual Options (Instant QR & 3-Step Hotspot) with zero clipping on narrow 320px width',
      (tester) async {
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: _sharedTripJson(),
        );
        addTearDown(devA.dispose);
        final p2p = P2PSyncService(
          devA.storage,
          devA.syncService,
          bleService: BleDiscoveryService(),
        );

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_ui_clip_1',
            title: 'Long Restaurant Dinner Shared Among Everyone',
            amountInPaise: 90000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 11, 0),
          ),
        );

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: Size(320, 568)),
            child: MultiProvider(
              providers: [
                Provider<LocalStorageService>.value(value: devA.storage),
                Provider<SyncService>.value(value: devA.syncService),
                Provider<P2PSyncService>.value(value: p2p),
                ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                  value: devA.orchestrator,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.lightTheme,
                home: const Scaffold(
                  body: OfflineSynchronizationSheet(tripId: 'trip-goa-recon'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Card A (Instant QR Sync) and Card B (Step-by-Step Hotspot) render cleanly
        expect(find.byKey(const Key('offline_sync_qr_card')), findsOneWidget);
        expect(find.text('Instant QR Sync'), findsOneWidget);
        expect(find.text('Scan or Show QR'), findsOneWidget);
        expect(find.byKey(const Key('offline_sync_hotspot_card')), findsOneWidget);
        expect(
          find.text('Step-by-Step Hotspot & Nearby Sync'),
          findsOneWidget,
        );
        expect(find.text('Sync Now'), findsNothing);
        expect(find.text('Sync now'), findsNothing);
        expect(tester.takeException(), isNull);

        // Expand 3-step Hotspot guide on narrow screen -> zero overflow
        final toggleFinder = find.byKey(const Key('offline_sync_hotspot_toggle'));
        await tester.ensureVisible(toggleFinder);
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();

        expect(find.textContaining('Bluetooth & Location ON'), findsOneWidget);
        expect(
          find.textContaining('Connect to Same Mobile Hotspot'),
          findsOneWidget,
        );
        expect(find.textContaining('Keep Kith Open Nearby'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '12. Scanning KITHQR1:-prefixed payload with whitespace merges mutations and reaches 100% (A = B)',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-a',
          userId: 'u1',
        );
        await devB.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-b',
          userId: 'u2',
        );

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_kithqr_1',
            title: 'Beach Shack',
            amountInPaise: 140000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 14, 0),
          ),
        );

        final payloadA = await devA.orchestrator.mutualQrService
            .buildPhase1QrPayload(tripId: 'trip-goa-recon');
        final wrappedQr = '  KITHQR1:\n${payloadA.qrString}  \n';

        Future<void> Function(String raw)? onDetect;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: 'trip-goa-recon',
                orchestrator: devB.orchestrator,
                showResultCartoonDialogs: false,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (_, trigger) {
                  onDetect = trigger;
                  return const SizedBox(height: 120);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();

        await onDetect!(wrappedQr);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('mutual_qr_error_banner')), findsNothing);
        expect(devB.storage.getSavedExpenses('trip-goa-recon').length, 1);
        final expectedFp = devA.orchestrator.mutualQrService
            .computeTripReconciliationSnapshot('trip-goa-recon')
            .fingerprint;
        expect(
          find.textContaining('Synced & Verified (A = B) • Code: $expectedFp'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '13. Entering matching short code (LEDGER-XXXXXX) in Manual Code verifies A = B instantly without FormatException',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        addTearDown(() => devA.dispose());

        await devA.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-a',
          userId: 'u1',
        );
        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_short_match',
            title: 'Scooter Fuel',
            amountInPaise: 50000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 11, 29, 15, 0),
          ),
        );

        final expectedFp = devA.orchestrator.mutualQrService
            .computeTripReconciliationSnapshot('trip-goa-recon')
            .fingerprint;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: 'trip-goa-recon',
                orchestrator: devA.orchestrator,
                showResultCartoonDialogs: false,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (_, _) => const SizedBox(height: 120),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        final toggleBtn13 = find.byKey(const Key('qr_toggle_manual_paste_button'));
        await tester.ensureVisible(toggleBtn13);
        await tester.tap(toggleBtn13);
        await tester.pumpAndSettle();

        final field13 = find.byKey(const Key('qr_manual_import_field'));
        await tester.ensureVisible(field13);
        await tester.enterText(field13, expectedFp.toLowerCase());
        final submitBtn13 = find.byKey(const Key('qr_manual_import_button'));
        await tester.ensureVisible(submitBtn13);
        await tester.tap(submitBtn13);
        await tester.pumpAndSettle();

        expect(
          find.text('Verified: Both Phones Match (A = B) • Code: $expectedFp ✓'),
          findsOneWidget,
        );
        expect(find.textContaining('FormatException'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '14. Entering non-matching short code (LEDGER-9AB51B) shows friendly scan prompt without FormatException',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        addTearDown(() => devA.dispose());

        await devA.orchestrator.start(
          tripId: 'trip-goa-recon',
          deviceId: 'dev-a',
          userId: 'u1',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: 'trip-goa-recon',
                orchestrator: devA.orchestrator,
                showResultCartoonDialogs: false,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (_, _) => const SizedBox(height: 120),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        final toggleBtn14 = find.byKey(const Key('qr_toggle_manual_paste_button'));
        await tester.ensureVisible(toggleBtn14);
        await tester.tap(toggleBtn14);
        await tester.pumpAndSettle();

        final field14 = find.byKey(const Key('qr_manual_import_field'));
        await tester.ensureVisible(field14);
        await tester.enterText(field14, 'LEDGER-9AB51B');
        final submitBtn14 = find.byKey(const Key('qr_manual_import_button'));
        await tester.ensureVisible(submitBtn14);
        await tester.tap(submitBtn14);
        await tester.pumpAndSettle();

        expect(
          find.text(
            "Ledgers differ — scan your friend's full QR code (or tap 'Share QR' on their phone) to transfer missing expenses.",
          ),
          findsOneWidget,
        );
        expect(find.textContaining('FormatException'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      '15. Two independent devices with divergent p2pTripSecret & inviteCode casing verify Mutual QR HMAC-SHA256 cleanly and converge A = B',
      () async {
        // Device A created trip offline with a local p2pTripSecret and uppercase inviteCode.
        final tripOnA = Map<String, dynamic>.from(_sharedTripJson())
          ..['inviteCode'] = 'GOA999'
          ..['p2pTripSecret'] = 'device_a_local_secret_v2';
        // Device B joined offline/cached with NO p2pTripSecret, lowercase inviteCode, and reversed member key order.
        final tripOnB = <String, dynamic>{
          'updatedAt': tripOnA['updatedAt'],
          'createdAt': tripOnA['createdAt'],
          'startedAt': tripOnA['startedAt'],
          'lifecycleState': 'active',
          'currencyCode': 'INR',
          'inviteCode': 'goa999',
          'creatorId': 'u1',
          'emoji': '🌴',
          'name': 'Goa Recon Trip',
          'id': 'trip-goa-recon',
          'members': tripOnA['members'],
        };

        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a-hmac',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripOnA,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev-b-hmac',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripOnB,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
        });

        await devA.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_hmac_1',
            title: 'Scooter Fuel',
            amountInPaise: 60000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 12, 1, 10, 0),
          ),
        );

        final qrFromA = await devA.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
        );

        final resOnB = await devB.mutualQr.importAndReconcileQrPayload(
          qrFromA.qrString,
          expectedTripId: 'trip-goa-recon',
          currentUserId: 'u2',
          stageDelay: Duration.zero,
        );

        expect(resOnB.appliedCount, 1);
        expect(resOnB.status, equals(MutualQrSyncStatus.verifiedIdentical));
        expect(resOnB.localFingerprint, equals(qrFromA.ledgerFingerprint));
        expect(
          devB.expenseRepo.getCachedExpenses('trip-goa-recon').map((e) => e.id).toList(),
          equals(['exp_hmac_1']),
        );
      },
    );

    testWidgets(
      '16. TripDetailView 1-tap QR Sync button (Icons.qr_code_scanner_rounded) opens OfflineQrSyncSheet directly',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev-a-btn',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        addTearDown(devA.dispose);

        final currentUser = GuestUser(
          id: 'u1',
          displayName: 'Darpan',
          recoveryKey: 'TEST-1111-2222-3333',
          anonymousToken: 'tok_u1',
          createdAt: DateTime(2026, 12, 1),
        );
        final authService = AuthService(
          storage: devA.storage,
          apiClient: ApiClient(),
        );
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();
        await devA.storage.saveUser(currentUser.toJson());
        await authVm.initSession();

        final tripRepo = TripRepository(
          storage: devA.storage,
          syncService: devA.syncService,
          apiClient: ApiClient(),
          eventBus: devA.eventBus,
          connectivityService: devA.connectivity,
        );
        final p2pService = P2PSyncService(devA.storage, devA.syncService);
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: devA.expenseRepo,
          storage: devA.storage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: devA.expenseRepo,
          storage: devA.storage,
          enablePeriodicHeartbeat: false,
        );
        final notificationService = NotificationService(devA.storage);
        final themeVm = ThemeViewModel(storage: devA.storage);
        final connectivity = ConnectivityService();
        addTearDown(() {
          tripDetailVm.stopHeartbeat();
          authService.dispose();
          authVm.dispose();
          homeVm.dispose();
          tripDetailVm.dispose();
          themeVm.dispose();
          connectivity.dispose();
        });

        await tripDetailVm.loadTrip('trip-goa-recon', 'u1');

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: devA.storage),
              Provider<SyncService>.value(value: devA.syncService),
              Provider<P2PSyncService>.value(value: p2pService),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: devA.expenseRepo),
              Provider<NotificationService>.value(value: notificationService),
              ChangeNotifierProvider<AuthViewModel>.value(value: authVm),
              ChangeNotifierProvider<HomeViewModel>.value(value: homeVm),
              ChangeNotifierProvider<TripDetailViewModel>.value(
                value: tripDetailVm,
              ),
              ChangeNotifierProvider<ThemeViewModel>.value(value: themeVm),
              ChangeNotifierProvider<ConnectivityService>.value(
                value: connectivity,
              ),
              ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                value: devA.orchestrator,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: const [Locale('en')],
              home: const TripDetailView(tripId: 'trip-goa-recon'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final qrSyncBtn = find.byKey(const Key('trip_detail_qr_sync_button'));
        expect(qrSyncBtn, findsOneWidget);
        expect(find.byIcon(Icons.qr_code_scanner_rounded), findsOneWidget);

        await tester.tap(qrSyncBtn);
        await tester.pumpAndSettle();

        expect(find.byType(OfflineQrSyncSheet), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '17. Multi-QR Sequential Scan Flow: QR #1 shows floating "1 scanned • Tap \'Scan Next\'" banner, Scan Next resumes, Done (A = B) converges',
      (tester) async {
        final tripJson = _sharedTripJson();
        final devA = await _DeviceHarness.create(
          deviceId: 'dev_seq_a',
          userId: 'u1',
          displayName: 'Darpan',
          tripJson: tripJson,
        );
        final devB = await _DeviceHarness.create(
          deviceId: 'dev_seq_b',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        final devC = await _DeviceHarness.create(
          deviceId: 'dev_seq_c',
          userId: 'u2',
          displayName: 'Rohan',
          tripJson: tripJson,
        );
        addTearDown(() {
          devA.dispose();
          devB.dispose();
          devC.dispose();
        });

        await devB.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_seq_b',
            title: 'B Fuel',
            amountInPaise: 40000,
            paidById: 'mbr_2',
            createdAt: DateTime.utc(2026, 12, 2, 10, 0),
          ),
        );
        await devC.expenseRepo.addExpense(
          _makeExpense(
            id: 'exp_seq_c',
            title: 'C Snacks',
            amountInPaise: 20000,
            paidById: 'mbr_1',
            createdAt: DateTime.utc(2026, 12, 2, 10, 5),
          ),
        );

        final qrB = await devB.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
          senderId: 'u2',
        );
        final qrC = await devC.mutualQr.buildPhase1QrPayload(
          tripId: 'trip-goa-recon',
          senderId: 'u2',
        );

        Future<void> Function(String)? simulateScan;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: 'trip-goa-recon',
                orchestrator: devA.orchestrator,
                mutualQrService: devA.mutualQr,
                showResultCartoonDialogs: false,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (ctx, onScanned) {
                  simulateScan = onScanned;
                  return const SizedBox(key: Key('mock_qr_scanner'));
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Scan Friend's QR tab
        await tester.tap(find.byKey(const Key('qr_tab_scan')));
        await tester.pumpAndSettle();
        expect(simulateScan, isNotNull);

        // Scan Friend 1 (QR #1)
        await simulateScan!(qrB.qrString);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sequential_qr_progress_pill')), findsOneWidget);
        expect(
          find.text("1 scanned • Tap 'Scan Next' to scan another friend"),
          findsOneWidget,
        );

        // Tap Scan Next to resume scanner for Friend 2
        await tester.tap(find.byKey(const Key('qr_scan_next_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('mock_qr_scanner')), findsOneWidget);

        // Scan Friend 2 (QR #2)
        await simulateScan!(qrC.qrString);
        await tester.pumpAndSettle();
        expect(
          find.text("2 scanned • Tap 'Scan Next' to scan another friend"),
          findsOneWidget,
        );

        // Tap Done (A = B)
        await tester.tap(find.byKey(const Key('qr_scan_done_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('mutual_qr_verified_banner')), findsOneWidget);
      },
    );
  });
}
