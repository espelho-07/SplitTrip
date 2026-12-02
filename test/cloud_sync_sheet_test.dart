import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/presentation/views/cloud/cloud_sync_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'CloudSyncSheet displays real pending outbox count and persisted lastSyncedAt timestamp',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    final fiveMinsAgo = DateTime.now().subtract(const Duration(minutes: 5));
    await storage.saveLastSyncTime(fiveMinsAgo);

    final syncService = SyncService(storage);
    await syncService.enqueueMutation(
      MutationType.createTrip,
      {'id': 'trip-1', 'tripId': 'trip-1', 'name': 'Manali Trek'},
    );

    final connectivity = ConnectivityService(
      syncService: syncService,
      initialOnline: true,
      overrideOnlineForTesting: true,
      enableNativeNetworkEvents: false,
      onlineProbe: () async => true,
    );
    syncService.attachConnectivityService(connectivity);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SyncService>.value(value: syncService),
          ChangeNotifierProvider<ConnectivityService>.value(
            value: connectivity,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CloudSyncSheet(autoSyncOnOpen: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connected to Cloud • PostgreSQL'), findsOneWidget);
    expect(find.text('1 pending change waiting to upload'), findsOneWidget);
    expect(find.text('5 mins ago'), findsOneWidget);
    expect(find.text('Never synced'), findsNothing);

    connectivity.dispose();
    syncService.dispose();
  });

  testWidgets(
      'Tapping Sync Now triggers SyncService.syncNow() and updates timestamp',
      (tester) async {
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
    syncService.attachConnectivityService(connectivity);

    expect(syncService.lastSyncedAt, isNull);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SyncService>.value(value: syncService),
          ChangeNotifierProvider<ConnectivityService>.value(
            value: connectivity,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CloudSyncSheet(autoSyncOnOpen: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Never synced'), findsOneWidget);
    expect(find.text('0 pending changes'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cloud_sync_now_btn')));
    await tester.pumpAndSettle();

    expect(syncService.lastSyncedAt, isNotNull);
    expect(find.text('Just now'), findsOneWidget);
    expect(find.text('Synced all trips & expenses'), findsAtLeastNWidgets(1));

    connectivity.dispose();
    syncService.dispose();
  });

  testWidgets(
      'CloudSyncSheet handles offline state gracefully when Sync Now is tapped',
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
    syncService.attachConnectivityService(connectivity);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<SyncService>.value(value: syncService),
          ChangeNotifierProvider<ConnectivityService>.value(
            value: connectivity,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: CloudSyncSheet(autoSyncOnOpen: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline • Saved locally'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cloud_sync_now_btn')));
    await tester.pumpAndSettle();

    expect(
      find.text('Offline • Saved locally. Will auto-sync when back online.'),
      findsOneWidget,
    );
    expect(syncService.lastSyncedAt, isNull);

    connectivity.dispose();
    syncService.dispose();
  });
}
