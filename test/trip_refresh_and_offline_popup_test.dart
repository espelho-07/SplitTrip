import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_refresh_dialogs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'SyncProgressOverlayDialog steps 25% -> 65% -> 90% -> 100% and closes cleanly',
      (tester) async {
    final step2Completer = Completer<void>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => SyncProgressOverlayDialog.show(
                  context,
                  pendingCount: 2,
                  runSync: (onProgress) async {
                    onProgress(0.25, 'Checking cloud connection...');
                    await step2Completer.future;
                    onProgress(0.65, 'Syncing 2 pending changes...');
                    onProgress(0.90, 'Merging latest trip updates...');
                  },
                ),
                child: const Text('Refresh'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Refresh'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byKey(const ValueKey('sync_progress_overlay_dialog')),
      findsOneWidget,
    );
    expect(find.text('Checking cloud connection...'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);

    step2Completer.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('All synced • Ledger A = B'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    // Auto-closes after 700ms
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('sync_progress_overlay_dialog')),
      findsNothing,
    );
  });

  testWidgets(
      'OfflineTravelerDialog shows sad cartoon popup and Scan Friend QR opens OfflineQrSyncSheet on Scan tab',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    final syncService = SyncService(storage);
    final connectivity = ConnectivityService(
      syncService: syncService,
      initialOnline: false,
      overrideOnlineForTesting: false,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => false,
    );
    final orchestrator = CascadeOfflineSyncOrchestrator(
      bleLayer: BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: syncService,
        storage: storage,
      ),
      lanLayer: NearbyLanAutoLayer(
        p2pService: P2PSyncService(storage, syncService),
        syncService: syncService,
        storage: storage,
      ),
      syncService: syncService,
      connectivity: connectivity,
      storage: storage,
    );

    var openedQrSheet = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => OfflineTravelerDialog.show(
                  context,
                  onScanQr: () {
                    openedQrSheet = true;
                    OfflineQrSyncSheet.show(
                      context,
                      tripId: 'trip-1',
                      orchestrator: orchestrator,
                      initialScanTab: true,
                    );
                  },
                ),
                child: const Text('Trigger Offline'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Trigger Offline'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const ValueKey('offline_traveler_dialog')), findsOneWidget);
    expect(find.text("You're Offline"), findsOneWidget);
    expect(find.byKey(const ValueKey('offline_scan_qr_btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('offline_scan_qr_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(openedQrSheet, isTrue);
    expect(find.byKey(const ValueKey('offline_traveler_dialog')), findsNothing);
    expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

    orchestrator.dispose();
    connectivity.dispose();
    syncService.dispose();
  });
}
