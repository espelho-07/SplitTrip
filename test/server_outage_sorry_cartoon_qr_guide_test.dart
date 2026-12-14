import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/ble_discovery_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/p2p_sync_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/ble_gatt_sync_layer.dart';
import 'package:kith_app/data/sync/cascade_offline_sync_orchestrator.dart';
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/widgets/offline_qr_sync_sheet.dart';
import 'package:kith_app/presentation/widgets/offline/server_outage_qr_guide_dialog.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final user = GuestUser(
    id: 'user_darpan',
    displayName: 'Darpan',
    anonymousToken: 'valid-token',
    kithId: 'KITH-DARP-1234',
    recoveryKey: 'KITH-DARP-1111',
    createdAt: now,
  );

  final testTrip = Trip(
    id: 'trip_goa',
    name: 'Goa Squad',
    inviteCode: 'GOA123',
    creatorId: 'user_darpan',
    createdAt: now,
    updatedAt: now,
    members: [
      TripMember(
        id: 'm_darpan',
        userId: 'user_darpan',
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: now,
      ),
      TripMember(
        id: 'm_meet',
        userId: 'user_meet',
        displayName: 'Meet',
        role: 'member',
        joinedAt: now,
      ),
    ],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'kith_user': jsonEncode(user.toJson()),
      'kith_trips': jsonEncode([testTrip.toJson()]),
    });
  });

  group('Server Outage Status Bar & Sorry Cartoon QR Guide', () {
    testWidgets(
      '1. Online device + server 503/429 sets SyncHealthState.serverError (NOT deviceOffline) and renders Warm Amber status bar',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final syncService = SyncService(storage);
        final connectivity = ConnectivityService(
          syncService: syncService,
          initialOnline: true,
          overrideOnlineForTesting: true,
          observeLifecycle: false,
          enableNativeNetworkEvents: false,
        );
        syncService.attachConnectivityService(connectivity);

        // Simulate 503 / 429 / wake-up timeout while device is online
        syncService.reportServerOutage(statusCode: 503);

        expect(syncService.healthState, SyncHealthState.serverError);
        expect(syncService.healthState, isNot(SyncHealthState.deviceOffline));

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ConnectivityService>.value(
                value: connectivity,
              ),
              Provider<SyncService>.value(value: syncService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: GlobalSyncStatusBar(),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('global_server_error_banner')),
          findsOneWidget,
        );
        expect(find.text('Looking like some error at our end'), findsOneWidget);
        expect(
          find.text('Your expenses are saved locally • Tap for QR sync'),
          findsOneWidget,
        );
        expect(find.text('Your device is offline'), findsNothing);

        connectivity.dispose();
        syncService.dispose();
      },
    );

    testWidgets(
      '2. ServerOutageQrGuideDialog renders custom cartoon, 3 QR steps, and Open QR to Scan Friend QR launches OfflineQrSyncSheet',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        await storage.saveUser(user.toJson());
        await storage.saveTrips([testTrip.toJson()]);

        final apiClient = ApiClient();
        final syncService = SyncService(storage);
        final eventBus = AppEventBus();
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
        final connectivity = ConnectivityService(
          syncService: syncService,
          initialOnline: true,
          overrideOnlineForTesting: true,
          observeLifecycle: false,
          enableNativeNetworkEvents: false,
        );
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

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<LocalStorageService>.value(value: storage),
              Provider<TripRepository>.value(value: tripRepo),
              Provider<ExpenseRepository>.value(value: expenseRepo),
              Provider<SyncService>.value(value: syncService),
              ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                value: orchestrator,
              ),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => ServerOutageQrGuideDialog.show(
                        context,
                        trip: testTrip,
                      ),
                      child: const Text('Open Outage Dialog'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Outage Dialog'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const Key('server_outage_cartoon_paint')),
          findsOneWidget,
        );
        expect(
          find.text('Sorry! Looking like some problems at our end'),
          findsOneWidget,
        );
        expect(find.text('Open QR Scanner'), findsOneWidget);
        expect(find.text('Friend Shows Their Trip QR'), findsOneWidget);
        expect(find.text('Scan & Merge Instantly'), findsOneWidget);

        // Tapping "Open QR to Scan Friend's QR" closes dialog & opens OfflineQrSyncSheet
        final openBtn = find.byKey(const Key('outage_open_qr_scanner_btn'));
        await tester.ensureVisible(openBtn);
        await tester.pump();
        await tester.tap(openBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(OfflineQrSyncSheet), findsOneWidget);

        syncService.dispose();
      },
    );
  });
}
