import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/app_bootstrap.dart';
import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/presentation/widgets/offline/offline_status_banner.dart';
import 'package:kith_app/presentation/widgets/progress/global_sync_status_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('False "Your device is offline" Guard (5G/Wi-Fi vs Cold/Failing Backend)', () {
    setUp(() {
      AppConfig.setFlavor(AppFlavor.main);
      LocalDatabaseService.resetStaticInstance();
      ConnectivityService.setInstance(null);
      SharedPreferences.setMockInitialValues({});
    });

    test(
      '1. Active 5G/Wi-Fi + 2s port-443 probe stays online even when Render backend cold-starts, times out, or returns 401/502/504',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final syncService = SyncService(storage);

        int backendMode = 502;
        final mockHttp = MockClient((request) async {
          if (request.url.path.endsWith('/health')) {
            // Simulate cold Render container (never resolves within 2s)
            await Future<void>.delayed(const Duration(seconds: 10));
            return http.Response('{"status":"ok"}', 200);
          }
          if (backendMode == 502) {
            return http.Response('{"error":{"message":"Bad Gateway"}}', 502);
          }
          if (backendMode == 504) {
            return http.Response('{"error":{"message":"Gateway Timeout"}}', 504);
          }
          if (backendMode == 401) {
            return http.Response(
              jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Expired'}}),
              401,
            );
          }
          throw const SocketException('Render container sleeping');
        });

        final apiClient = ApiClient(httpClient: mockHttp);
        Duration? observedTimeout;
        final conn = ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
          initialOnline: false,
          enableNativeNetworkEvents: false,
          connectivityChecker: () async => [ConnectivityResult.mobile],
          socketReachabilityProbe: (timeout) async {
            observedTimeout = timeout;
            return true; // 1.1.1.1 / dns.google :443 reachable
          },
        );
        syncService.attachConnectivityService(conn, apiClient: apiClient);

        // Even with forced probe during Render 10s cold-start, ensureOnline & probeServerReachability
        // must verify 5G/443 connectivity and NEVER flip device offline.
        expect(await conn.ensureOnline(forceProbe: true), isTrue);
        expect(await conn.probeServerReachability(), isTrue);
        expect(observedTimeout, const Duration(seconds: 2));
        expect(conn.isOnline, isTrue);

        await syncService.enqueueMutation(
          MutationType.addExpense,
          {'id': 'exp_502', 'tripId': 'trip_1', 'title': 'Chai', 'amountInPaise': 2000},
        );

        // Render returns 502, 504, 401, or SocketException -> ConnectivityService stays ONLINE
        for (final mode in [502, 504, 0, 401]) {
          backendMode = mode;
          await syncService.flushQueue(apiClient, force: true);
          expect(
            conn.isOnline,
            isTrue,
            reason: 'Backend status=$mode must never mark an active 5G device offline',
          );
          expect(
            syncService.currentStatus,
            isNot(SyncStatus.offline),
            reason: 'Backend status=$mode should enter reconnecting/error, not device offline',
          );
        }

        // Calling handleConnectivityPlusResults with ethernet/wifi also preserves online state
        expect(
          await conn.handleConnectivityPlusResults([ConnectivityResult.ethernet]),
          isTrue,
        );
        expect(conn.isOnline, isTrue);

        conn.dispose();
        syncService.dispose();
      },
    );

    test(
      '2. Connectivity stream drops only on ConnectivityResult.none (or failed 443 probe) and clears on mobile/wifi restore',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final syncService = SyncService(storage);
        final streamCtrl = StreamController<List<ConnectivityResult>>.broadcast();

        var port443Reachable = true;
        final conn = ConnectivityService(
          syncService: syncService,
          initialOnline: true,
          enableNativeNetworkEvents: false,
          connectivityStream: streamCtrl.stream,
          socketReachabilityProbe: (_) async => port443Reachable,
        );
        syncService.attachConnectivityService(conn);

        // True airplane mode / no active interface -> offline
        streamCtrl.add([ConnectivityResult.none]);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(conn.isOnline, isFalse);
        expect(syncService.currentStatus, SyncStatus.offline);

        // Wi-Fi restored cleanly -> immediately online
        port443Reachable = true;
        streamCtrl.add([ConnectivityResult.wifi]);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(conn.isOnline, isTrue);
        expect(syncService.currentStatus, isNot(SyncStatus.offline));

        // Active Wi-Fi but captive portal (port 443 blocked) -> offline
        port443Reachable = false;
        streamCtrl.add([ConnectivityResult.wifi]);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(conn.isOnline, isFalse);

        // Switched to 5G mobile data -> port 443 open -> back online
        port443Reachable = true;
        streamCtrl.add([ConnectivityResult.mobile]);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(conn.isOnline, isTrue);

        await streamCtrl.close();
        conn.dispose();
        syncService.dispose();
      },
    );

    testWidgets(
      '3. GlobalSyncStatusBar & OfflineStatusBanner clear "Your device is offline" immediately on AppLifecycleState.resumed when 5G/Wi-Fi is active',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorageService(prefs);
        final syncService = SyncService(storage);
        final streamCtrl = StreamController<List<ConnectivityResult>>.broadcast();

        var activeInterfaces = <ConnectivityResult>[ConnectivityResult.none];
        final conn = ConnectivityService(
          syncService: syncService,
          initialOnline: false,
          enableNativeNetworkEvents: false,
          connectivityStream: streamCtrl.stream,
          connectivityChecker: () async => activeInterfaces,
          socketReachabilityProbe: (_) async => true,
        );
        syncService.attachConnectivityService(conn);
        syncService.handleConnectivityChange(false);

        await tester.pumpWidget(
          MaterialApp(
            home: MultiProvider(
              providers: [
                Provider<SyncService>.value(value: syncService),
                ChangeNotifierProvider<ConnectivityService>.value(value: conn),
              ],
              child: const Scaffold(
                body: Column(
                  children: [
                    GlobalSyncStatusBar(),
                    OfflineStatusBanner(),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Your device is offline'), findsNWidgets(2));

        // User enables 5G mobile data and resumes the app
        activeInterfaces = [ConnectivityResult.mobile];
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pumpAndSettle();

        expect(conn.isOnline, isTrue);
        expect(find.text('Your device is offline'), findsNothing);

        // Stream flip to none -> appears; flip to wifi -> vanishes immediately
        streamCtrl.add([ConnectivityResult.none]);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(conn.isOnline, isFalse);
        expect(find.text('Your device is offline'), findsNWidgets(2));

        streamCtrl.add([ConnectivityResult.wifi]);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(conn.isOnline, isTrue);
        expect(find.text('Your device is offline'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await streamCtrl.close();
        conn.dispose();
        syncService.dispose();
      },
    );

    testWidgets(
      '4. Full bootstrap HomeView stays online with 0 "Your device is offline" pill when Render backend returns 401/502 while Wi-Fi is active',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'kith_guest_user': jsonEncode({
            'id': 'usr_conn_guard',
            'kithId': 'KITH-CONN-0001',
            'displayName': 'Darpan',
            'recoveryKey': 'CONN-1111-2222-3333',
            'anonymousToken': 'expired_tok',
            'createdAt': DateTime.now().toIso8601String(),
          }),
          'kith_onboarding_completed': true,
        });

        final failingBackendApi = ApiClient(
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/trips')) {
              return http.Response('{"error":{"message":"Bad Gateway"}}', 502);
            }
            return http.Response(
              jsonEncode({'error': {'code': 'UNAUTHORIZED', 'message': 'Expired'}}),
              401,
            );
          }),
        );

        late ConnectivityService wiredConn;
        final rootWidget = await tester.runAsync(() async {
          return buildKithAppRoot(
            AppFlavor.main,
            apiClientOverride: failingBackendApi,
            navigatorKeyOverride: GlobalKey<NavigatorState>(),
            enableExternalSdks: false,
            connectivityServiceFactory: (api, sync) {
              wiredConn = ConnectivityService(
                apiClient: api,
                syncService: sync,
                initialOnline: true,
                enableNativeNetworkEvents: false,
                connectivityChecker: () async => [ConnectivityResult.wifi],
                socketReachabilityProbe: (_) async => true,
              );
              return wiredConn;
            },
          );
        });

        await tester.pumpWidget(rootWidget!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Even if ApiClient emits onConnectivityChanged(false) on Render timeout/socket error,
        // ConnectivityService re-checks Wi-Fi + port 443 and keeps UI online.
        await tester.runAsync(() async {
          failingBackendApi.onConnectivityChanged?.call(false);
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump(const Duration(milliseconds: 300));

        expect(wiredConn.isOnline, isTrue);
        expect(find.text('Your device is offline'), findsNothing);

        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
