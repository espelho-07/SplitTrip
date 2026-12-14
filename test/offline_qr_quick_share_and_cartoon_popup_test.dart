import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/domain/engine/deterministic_ledger_reconciler.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/qr_sync_result_cartoon_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 12, 14, 12, 0);
  final tripA = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    inviteCode: 'GOA123',
    creatorId: 'u_darpan',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(
        id: 'm_darpan',
        userId: 'u_darpan',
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
  );

  final tripB = Trip(
    id: 'trip_manali',
    name: 'Manali Trip',
    inviteCode: 'MAN999',
    creatorId: 'u_darpan',
    createdAt: now,
    updatedAt: now,
    members: tripA.members,
  );

  Future<({
    LocalStorageService storage,
    SyncService syncService,
    ConnectivityService connectivity,
    CascadeOfflineSyncOrchestrator orchestrator,
    MutualQrReconciliationService qrService,
  })> createHarness({
    List<Expense> extraExpenses = const [],
    Trip? tripOverride,
    String userId = 'u_darpan',
    String displayName = 'Darpan',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    await storage.saveUser({
      'id': userId,
      'displayName': displayName,
      'kithId': 'KITH-TEST-$userId',
    });
    final t = tripOverride ?? tripA;
    await storage.saveTrips([t.toJson()]);
    if (extraExpenses.isNotEmpty) {
      await storage.saveExpenses(t.id, extraExpenses.map((e) => e.toJson()).toList());
    }
    final syncService = SyncService(storage);
    final connectivity = ConnectivityService(
      syncService: syncService,
      initialOnline: false,
      overrideOnlineForTesting: false,
      observeLifecycle: false,
      enableNativeNetworkEvents: false,
    );
    final eventBus = AppEventBus();
    final orchestrator = CascadeOfflineSyncOrchestrator(
      bleLayer: BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: syncService,
        storage: storage,
      ),
      lanLayer: NearbyLanAutoLayer(
        p2pService: P2PSyncService(storage, syncService, autoStartEnabled: false),
        syncService: syncService,
      ),
      syncService: syncService,
      connectivity: connectivity,
      storage: storage,
      eventBus: eventBus,
    );
    final qrService = MutualQrReconciliationService(
      storage: storage,
      syncService: syncService,
      eventBus: eventBus,
    );
    return (
      storage: storage,
      syncService: syncService,
      connectivity: connectivity,
      orchestrator: orchestrator,
      qrService: qrService,
    );
  }

  group('OfflineQrSyncSheet Quick-Share & Animated Cartoon Pop-ups', () {
    testWidgets(
      '1. Opens Quick-Share chooser with Receive/Share cards + ⓘ How-It-Works dialog',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final h = await createHarness();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: tripA.id,
                orchestrator: h.orchestrator,
                mutualQrService: h.qrService,
                syncStageAnimationDuration: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Offline QR Sync'), findsOneWidget);
        expect(find.byKey(const Key('qr_mode_receive_card')), findsOneWidget);
        expect(find.byKey(const Key('qr_mode_share_card')), findsOneWidget);
        expect(find.byKey(const Key('qr_how_it_works_info_btn')), findsOneWidget);

        // Tap ⓘ info button -> opens How Offline QR Sync Works dialog
        await tester.tap(find.byKey(const Key('qr_how_it_works_info_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('qr_how_it_works_dialog')), findsOneWidget);
        expect(find.text('How Offline QR Sync Works'), findsOneWidget);

        await tester.tap(find.text('Got It'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('qr_how_it_works_dialog')), findsNothing);

        // Tap "Share My QR to Sync" -> transitions to QR display with Back pill
        await tester.tap(find.byKey(const Key('qr_mode_share_card')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('qr_back_to_chooser_btn')), findsOneWidget);

        h.connectivity.dispose();
        h.syncService.dispose();
      },
    );

    testWidgets(
      '2. 1-way scan shows Success Cartoon Pop-up with Show My QR Now; 2-way return scan shows Both Phones 100% Synced; wrong trip shows Uff! Sync Unsuccessful',
      (tester) async {
        // Generate valid QR payloads from a separate friend storage
        SharedPreferences.setMockInitialValues({});
        final friendExpense = Expense(
          id: 'exp_friend_dinner',
          tripId: tripA.id,
          title: 'Shack Dinner',
          category: ExpenseCategory.food,
          amountInPaise: 120000,
          paidById: 'm_meet',
          paidByMap: const {'m_meet': 120000},
          splitType: SplitType.equal,
          splits: const [
            ExpenseSplit(memberId: 'm_darpan', amountInPaise: 60000),
            ExpenseSplit(memberId: 'm_meet', amountInPaise: 60000),
          ],
          createdAt: now,
          updatedAt: now,
        );
        final friendHarness = await createHarness(
          extraExpenses: [friendExpense],
          userId: 'u_meet',
          displayName: 'Meet',
        );
        final friendQr = await friendHarness.qrService.buildPhase1QrPayload(
          tripId: tripA.id,
        );
        final wrongTripHarness = await createHarness(tripOverride: tripB);
        final wrongTripQr = await wrongTripHarness.qrService.buildPhase1QrPayload(
          tripId: tripB.id,
        );
        friendHarness.connectivity.dispose();
        friendHarness.syncService.dispose();
        wrongTripHarness.connectivity.dispose();
        wrongTripHarness.syncService.dispose();

        // Now initialize Darpan's harness with 1 local expense so after 1-way scan
        // Darpan has friend's expense + Darpan's own expense (friend still needs Darpan's QR).
        SharedPreferences.setMockInitialValues({});
        final darpanExpense = Expense(
          id: 'exp_darpan_cab',
          tripId: tripA.id,
          title: 'Airport Cab',
          category: ExpenseCategory.transport,
          amountInPaise: 80000,
          paidById: 'm_darpan',
          paidByMap: const {'m_darpan': 80000},
          splitType: SplitType.equal,
          splits: const [
            ExpenseSplit(memberId: 'm_darpan', amountInPaise: 40000),
            ExpenseSplit(memberId: 'm_meet', amountInPaise: 40000),
          ],
          createdAt: now,
          updatedAt: now,
        );
        final h = await createHarness(extraExpenses: [darpanExpense]);
        Future<void> Function(String)? triggerScan;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: tripA.id,
                orchestrator: h.orchestrator,
                mutualQrService: h.qrService,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (context, onCodeDetected) {
                  triggerScan = onCodeDetected;
                  return const SizedBox(
                    key: Key('fake_qr_scanner'),
                    height: 120,
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter Receive mode
        await tester.tap(find.byKey(const Key('qr_mode_receive_card')));
        await tester.pumpAndSettle();
        expect(triggerScan, isNotNull);

        // A. Scan friend's QR (1-way complete) -> Success Cartoon Pop-up
        for (final page in friendQr.pages) {
          await triggerScan!(page);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const Key('qr_result_cartoon_dialog_scanSuccessOneWay')),
          findsOneWidget,
        );
        expect(find.text("Synced! Friend's data added ✓"), findsOneWidget);
        expect(find.byKey(const Key('qr_result_show_my_qr_btn')), findsOneWidget);
        expect(find.byKey(const Key('qr_result_done_for_now_btn')), findsOneWidget);

        // Tap "Show My QR Now" -> closes dialog and shows Share QR view
        await tester.tap(find.byKey(const Key('qr_result_show_my_qr_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const Key('qr_result_cartoon_dialog_scanSuccessOneWay')),
          findsNothing,
        );

        // B. Tap Scan Next -> scan a 2-way return QR with identical ledger -> Both Phones 100% Synced!
        final scanNextBtn = find.byKey(const Key('qr_scan_next_button'));
        await tester.ensureVisible(scanNextBtn);
        await tester.tap(scanNextBtn);
        await tester.pumpAndSettle();
        final returnQr = await h.qrService.buildPhase1QrPayload(tripId: tripA.id);
        for (final page in returnQr.pages) {
          await triggerScan!(page);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const Key('qr_result_cartoon_dialog_fullTwoWayComplete')),
          findsOneWidget,
        );
        expect(find.text('Both Phones 100% Synced! ✓'), findsOneWidget);
        expect(find.byKey(const Key('qr_result_awesome_done_btn')), findsOneWidget);

        // Dismiss via "Awesome, Done"
        Navigator.of(tester.element(find.byKey(const Key('qr_result_awesome_done_btn')))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // C. Open scanner and scan mismatched-trip QR -> "Uff! Sync Unsuccessful" cartoon with "Try Scanning Again"
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OfflineQrSyncSheet(
                tripId: tripA.id,
                orchestrator: h.orchestrator,
                mutualQrService: h.qrService,
                initialScanTab: true,
                syncStageAnimationDuration: Duration.zero,
                scannerBuilder: (context, onCodeDetected) {
                  triggerScan = onCodeDetected;
                  return const SizedBox(
                    key: Key('fake_qr_scanner_2'),
                    height: 120,
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final page in wrongTripQr.pages) {
          await triggerScan!(page);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const Key('qr_result_cartoon_dialog_scanError')),
          findsOneWidget,
        );
        expect(find.text('Uff! Sync Unsuccessful'), findsOneWidget);
        expect(find.byKey(const Key('qr_result_try_again_btn')), findsOneWidget);

        h.connectivity.dispose();
        h.syncService.dispose();
      },
    );
  });
}
