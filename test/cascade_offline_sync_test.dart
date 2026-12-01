// ignore_for_file: lines_longer_than_80_chars

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/config/app_config.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/events/app_events.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/core/network/api_client.dart';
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
import 'package:kith_app/data/sync/nearby_lan_auto_layer.dart';
import 'package:kith_app/data/sync/sync_cascade_stage.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/models/guest_user.dart';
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
import 'package:kith_app/presentation/views/trip/widgets/cloud_backup_status_pill.dart';
import 'package:kith_app/presentation/views/trip/widgets/inline_nearby_sync_card.dart';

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

// ─────────────────────────────────────────────────────────────────────────────
// Manual Fakes
// ─────────────────────────────────────────────────────────────────────────────

class _FakeBleLayer extends BleGattSyncLayer {
  final BleGattSyncResult result;
  int trySyncCalls = 0;

  _FakeBleLayer(
    LocalStorageService storage,
    SyncService syncService, {
    required this.result,
  }) : super(
          bleService: BleDiscoveryService(),
          syncService: syncService,
          storage: storage,
        );

  @override
  Future<BleGattSyncResult> trySync({
    required String tripId,
    required String deviceId,
    required String userId,
  }) async {
    trySyncCalls++;
    return result;
  }
}

class _FakeLanLayer extends NearbyLanAutoLayer {
  final NearbyLanSyncResult result;
  final Duration delay;
  int trySyncCalls = 0;

  _FakeLanLayer(
    LocalStorageService storage,
    SyncService syncService, {
    required this.result,
    this.delay = Duration.zero,
  }) : super(
          p2pService: P2PSyncService(
            storage,
            syncService,
            bleService: BleDiscoveryService(),
          ),
          syncService: syncService,
          storage: storage,
        );

  @override
  Future<NearbyLanSyncResult> trySync(
    String tripId, {
    String? userId,
  }) async {
    trySyncCalls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return result;
  }
}

Map<String, dynamic> _buildTripFixture({
  String tripId = 'trip-123',
  String inviteCode = 'GOA2026',
  String p2pTripSecret = 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
  String user1Id = 'u1',
  String user2Id = 'u2',
}) =>
    {
      'id': tripId,
      'name': 'Goa Beach Trip',
      'inviteCode': inviteCode,
      'p2pTripSecret': p2pTripSecret,
      'creatorId': user1Id,
      'createdAt': '2026-11-29T10:00:00.000Z',
      'updatedAt': '2026-11-29T10:00:00.000Z',
      'members': [
        {
          'id': 'mbr_$user1Id',
          'userId': user1Id,
          'displayName': 'Darpan',
          'role': 'creator',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
        },
        {
          'id': 'mbr_$user2Id',
          'userId': user2Id,
          'displayName': 'Rohan',
          'role': 'member',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
        },
        {
          'id': 'mbr_virtual_charlie',
          'userId': 'unclaimed_charlie',
          'displayName': 'Charlie',
          'role': 'virtual',
          'status': 'unclaimed',
          'isClaimed': false,
          'isVirtual': true,
        },
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late LocalStorageService storage;
  late SyncService syncService;
  late ConnectivityService offlineConn;
  late ConnectivityService onlineConn;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    storage = LocalStorageService(prefs);
    await storage.saveDeviceId('dev-1');
    await storage.saveUser({'id': 'u1', 'displayName': 'Darpan'});
    await storage.saveTrips([_buildTripFixture()]);
    syncService = SyncService(storage);

    offlineConn = ConnectivityService(
      overrideOnlineForTesting: false,
      enableNativeNetworkEvents: false,
    );
    onlineConn = ConnectivityService(
      overrideOnlineForTesting: true,
      enableNativeNetworkEvents: false,
    );
  });

  tearDown(() {
    offlineConn.dispose();
    onlineConn.dispose();
  });

  _FakeBleLayer bleFallThrough() =>
      _FakeBleLayer(storage, syncService, result: BleGattSyncResult.fallThrough);

  _FakeLanLayer lanTimeout({Duration delay = const Duration(milliseconds: 50)}) =>
      _FakeLanLayer(
        storage,
        syncService,
        result: NearbyLanSyncResult.timeout,
        delay: delay,
      );

  CascadeOfflineSyncOrchestrator buildOrchestrator({
    BleGattSyncLayer? ble,
    NearbyLanAutoLayer? lan,
    ConnectivityService? conn,
    LocalStorageService? customStorage,
    SyncService? customSync,
    AppEventBus? eventBus,
  }) {
    final effStorage = customStorage ?? storage;
    final effSync = customSync ?? syncService;
    return CascadeOfflineSyncOrchestrator(
      bleLayer: ble ??
          _FakeBleLayer(
            effStorage,
            effSync,
            result: BleGattSyncResult.fallThrough,
          ),
      lanLayer: lan ??
          _FakeLanLayer(
            effStorage,
            effSync,
            result: NearbyLanSyncResult.timeout,
          ),
      syncService: effSync,
      connectivity: conn ?? offlineConn,
      storage: effStorage,
      eventBus: eventBus,
    );
  }

  Future<void> enqueueExpense({
    String tripId = 'trip-123',
    String id = 'exp-1',
    String title = 'Secret Goa Villa',
    int amountInPaise = 98765,
    SyncService? targetSync,
  }) =>
      (targetSync ?? syncService).enqueueMutation(MutationType.addExpense, {
        'tripId': tripId,
        'id': id,
        'title': title,
        'amountInPaise': amountInPaise,
        'paidByMemberId': 'mbr_u1',
        'createdAt': '2026-11-29T12:00:00.000Z',
        'updatedAt': '2026-11-29T12:00:00.000Z',
      });

  // ── A: Layer cascade progression ───────────────────────────────────────────

  group('A: Layer cascade', () {
    test('A1: idle when outbox is empty', () async {
      final o = buildOrchestrator();
      await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
      expect(o.stage, SyncCascadeStage.idle);
      o.dispose();
    });

    test('A2: synced immediately when online', () async {
      await enqueueExpense();
      final o = buildOrchestrator(conn: onlineConn);
      await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
      expect(o.stage, SyncCascadeStage.synced);
      o.dispose();
    });

    test(
      'A3: BLE fallThrough → LAN timeout → needsLocalNetworkAction',
      () async {
        await enqueueExpense();
        final o = buildOrchestrator(
          ble: bleFallThrough(),
          lan: lanTimeout(delay: const Duration(milliseconds: 50)),
        );
        final stages = <SyncCascadeStage>[];
        final sub = o.stageStream.listen(stages.add);

        await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
        await Future<void>.delayed(const Duration(milliseconds: 300));

        await sub.cancel();
        o.dispose();

        expect(
          stages.last,
          SyncCascadeStage.needsLocalNetworkAction,
          reason: 'Should emit Layer 3 when BLE + LAN both fail offline',
        );
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test('A4: triggerQrSync() sets layer4Qr', () {
      final o = buildOrchestrator();
      o.triggerQrSync();
      expect(o.stage, SyncCascadeStage.layer4Qr);
      o.dispose();
    });

    test('A5: stop() resets to idle', () {
      final o = buildOrchestrator();
      o.triggerQrSync();
      o.stop();
      expect(o.stage, SyncCascadeStage.idle);
      o.dispose();
    });

    test('A6: BLE success → synced, lastSyncedPeer set', () async {
      await enqueueExpense();
      final o = buildOrchestrator(
        ble: _FakeBleLayer(
          storage,
          syncService,
          result: const BleGattSyncResult(
            success: true,
            mutationsSent: 1,
            peerDeviceId: 'peer-X',
          ),
        ),
        lan: lanTimeout(),
      );
      await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(o.stage, SyncCascadeStage.synced);
      expect(o.lastSyncedPeer, 'peer-X');
      o.dispose();
    });
  });

  // ── B: Layer 4 Signed & Encrypted QR payload ───────────────────────────────

  group('B: Layer 4 signed QR payload', () {
    test('B1: buildQrPayload produces valid Base64-GZIP signed envelope', () async {
      await enqueueExpense();
      final o = buildOrchestrator();
      final encoded = o.buildQrPayload('trip-123', senderId: 'u1');

      expect(
        () => base64.decode(encoded),
        returnsNormally,
        reason: 'Must be valid Base64',
      );

      final rawJson = utf8.decode(GZipCodec().decode(base64.decode(encoded)));
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final envelope = TripSignedSyncEnvelope.fromJson(decoded);
      expect(envelope.tripId, 'trip-123');
      expect(envelope.senderId, 'u1');
      expect(envelope.layer, TripSyncSecurityGuard.layerQr);
      expect(envelope.clientMutationIds.length, 1);
      expect(envelope.signature.length, 64);

      // Confidentiality check: plaintext expense title & amount must NEVER appear in QR wire data.
      expect(rawJson, isNot(contains('Secret Goa Villa')));
      expect(rawJson, isNot(contains('98765')));
      expect(encoded, isNot(contains('Secret Goa Villa')));
      o.dispose();
    });

    test('B2: empty outbox produces signed envelope with zero mutations', () {
      final o = buildOrchestrator();
      final encoded = o.buildQrPayload('trip-123', senderId: 'u1');
      final decoded = jsonDecode(
        utf8.decode(GZipCodec().decode(base64.decode(encoded))),
      ) as Map<String, dynamic>;
      final envelope = TripSignedSyncEnvelope.fromJson(decoded);
      expect(envelope.clientMutationIds, isEmpty);
      o.dispose();
    });
  });

  // ── C: Idempotent QR import ────────────────────────────────────────────────

  group('C: Idempotent QR import', () {
    test('C1: same clientMutationId imported twice → duplicate skipped', () async {
      await enqueueExpense();
      final o = buildOrchestrator();
      final encoded = o.buildQrPayload('trip-123', senderId: 'u1');

      final first = await o.importQrPayload(encoded, expectedTripId: 'trip-123');
      expect(first.success, isTrue);

      final second = await o.importQrPayload(encoded, expectedTripId: 'trip-123');
      expect(second.success, isTrue);
      expect(second.duplicates, greaterThanOrEqualTo(1));

      o.dispose();
    });

    test('C2: corrupt payload → success=false with errorMessage', () async {
      final o = buildOrchestrator();
      final r = await o.importQrPayload('NOT_VALID_BASE64!!!');
      expect(r.success, isFalse);
      expect(r.errorMessage, isNotNull);
      o.dispose();
    });

    test('C3: signed empty QR envelope → 0 imported, 0 duplicates', () async {
      final o = buildOrchestrator();
      final encoded = o.buildQrPayload('trip-123', senderId: 'u1');
      final r = await o.importQrPayload(encoded, expectedTripId: 'trip-123');
      expect(r.success, isTrue);
      expect(r.imported, 0);
      expect(r.duplicates, 0);
      o.dispose();
    });

    test('C4: legitimate peer signed mutation imports once (1) then skips duplicate (1)', () async {
      final peerMutation = SyncMutation(
        id: 'remote-mut-1',
        clientMutationId: 'remote-cid-999',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-123',
          'id': 'exp-remote-1',
          'title': 'Boat Ride',
          'amountInPaise': 2500,
        },
        createdAt: DateTime(2026, 11, 29),
        originDeviceId: 'other-device-2',
      );
      final encoded = TripSyncSecurityGuard.encodeSignedQrPayload(
        storage: storage,
        tripId: 'trip-123',
        mutations: [peerMutation],
        senderId: 'u2',
        senderDeviceId: 'other-device-2',
      );

      final o = buildOrchestrator();
      final first = await o.importQrPayload(encoded, expectedTripId: 'trip-123');
      expect(first.success, isTrue);
      expect(first.imported, 1);
      expect(first.duplicates, 0);

      final second = await o.importQrPayload(encoded, expectedTripId: 'trip-123');
      expect(second.success, isTrue);
      expect(second.imported, 0);
      expect(second.duplicates, 1);

      o.dispose();
    });
  });

  // ── D/E/F/G: Basic layer result & lifecycle tests ──────────────────────────

  group('D: BleGattSyncResult', () {
    test('D1: fallThrough → shouldFallThrough true, success false', () {
      expect(BleGattSyncResult.fallThrough.shouldFallThrough, isTrue);
      expect(BleGattSyncResult.fallThrough.success, isFalse);
    });

    test('D2: unauthorized → shouldFallThrough false, errorMessage non-null', () {
      expect(BleGattSyncResult.unauthorized.shouldFallThrough, isFalse);
      expect(BleGattSyncResult.unauthorized.success, isFalse);
      expect(BleGattSyncResult.unauthorized.errorMessage, isNotNull);
    });
  });

  group('E: NearbyLanSyncResult', () {
    test('E1: timeout result → timedOut true, success false', () {
      expect(NearbyLanSyncResult.timeout.timedOut, isTrue);
      expect(NearbyLanSyncResult.timeout.success, isFalse);
    });
  });

  group('F: SyncCascadeStage extensions', () {
    test('F1: isActive, needsUserGuidance, isQrActive', () {
      expect(SyncCascadeStage.layer1Ble.isActive, isTrue);
      expect(SyncCascadeStage.layer2NearbyLan.isActive, isTrue);
      expect(SyncCascadeStage.idle.isActive, isFalse);
      expect(SyncCascadeStage.needsLocalNetworkAction.needsUserGuidance, isTrue);
      expect(SyncCascadeStage.layer4Qr.isQrActive, isTrue);
    });
  });

  group('G: Orchestrator lifecycle', () {
    test('G1: start() with same tripId twice is idempotent', () async {
      await enqueueExpense();
      final o = buildOrchestrator(conn: onlineConn);
      await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
      final stage = o.stage;
      await o.start(tripId: 'trip-123', deviceId: 'dev-1', userId: 'u1');
      expect(o.stage, stage);
      o.dispose();
    });
  });

  // ── H: Security Hardening (TripSyncSecurityGuard & All 4 Layers) ───────────

  group('H: Security Hardening & Non-Member Isolation', () {
    late LocalDatabaseService aliceDb;
    late LocalStorageService aliceStorage;
    late SyncService aliceSync;

    late LocalDatabaseService bobDb;
    late LocalStorageService bobStorage;
    late SyncService bobSync;

    late LocalDatabaseService attackerDb;
    late LocalStorageService attackerStorage;

    setUp(() async {
      aliceDb = LocalDatabaseService.inMemory();
      aliceStorage = LocalStorageService(_IsolatedPrefs(), databaseService: aliceDb);
      await aliceStorage.saveDeviceId('dev-alice');
      await aliceStorage.saveUser({'id': 'u1', 'displayName': 'Alice'});
      await aliceStorage.saveTrips([_buildTripFixture()]);
      aliceSync = SyncService(aliceStorage);

      bobDb = LocalDatabaseService.inMemory();
      bobStorage = LocalStorageService(_IsolatedPrefs(), databaseService: bobDb);
      await bobStorage.saveDeviceId('dev-bob');
      await bobStorage.saveUser({'id': 'u2', 'displayName': 'Bob'});
      await bobStorage.saveTrips([_buildTripFixture()]);
      bobSync = SyncService(bobStorage);

      attackerDb = LocalDatabaseService.inMemory();
      attackerStorage = LocalStorageService(_IsolatedPrefs(), databaseService: attackerDb);
      await attackerStorage.saveDeviceId('dev-mallory');
      await attackerStorage.saveUser({'id': 'u_mallory', 'displayName': 'Mallory'});
      await attackerStorage.saveTrips([
        _buildTripFixture(
          tripId: 'trip-attacker-999',
          inviteCode: 'EVIL99',
          p2pTripSecret: 'ffffffffffffffffffffffffffffffff',
          user1Id: 'u_mallory',
          user2Id: 'u_accomplice',
        ),
      ]);
    });

    tearDown(() {
      aliceDb.dispose();
      bobDb.dispose();
      attackerDb.dispose();
    });

    test('H1: deriveTripSyncSecret & deriveTripBeaconToken are deterministic & fail closed', () {
      final s1 = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-123',
        p2pTripSecret: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        inviteCode: 'GOA2026',
      );
      final s2 = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-123',
        p2pTripSecret: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        inviteCode: 'GOA2026',
      );
      final sRotated = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-123',
        p2pTripSecret: '99999999999999999999999999999999',
        inviteCode: 'GOA2026',
      );
      final sOtherTrip = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-other',
        p2pTripSecret: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        inviteCode: 'GOA2026',
      );

      expect(s1.length, 32);
      expect(s1, equals(s2));
      expect(s1, isNot(equals(sRotated)));
      expect(s1, isNot(equals(sOtherTrip)));

      // Missing secret & inviteCode fails closed.
      expect(
        () => TripSyncSecurityGuard.deriveTripSyncSecret(tripId: 'trip-123'),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // BLE discovery beacon token binds to tripSyncSecret (differs across secrets & trips).
      final b1 = BleGattSyncLayer.deriveTripBeaconToken(
        tripId: 'trip-123',
        p2pTripSecret: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        inviteCode: 'GOA2026',
      );
      final bRotated = BleGattSyncLayer.deriveTripBeaconToken(
        tripId: 'trip-123',
        p2pTripSecret: '99999999999999999999999999999999',
        inviteCode: 'GOA2026',
      );
      expect(b1, isNot(equals(bRotated)));
    });

    test('H2: valid member signed envelopes pass across Layer 1 (BLE), Layer 2 (LAN), Layer 3 (Hotspot), Layer 4 (QR) and merge cleanly into SQLite', () async {
      final mBle = SyncMutation(
        id: 'mut-ble-1',
        clientMutationId: 'cid-ble-1',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-123',
          'id': 'exp-ble-1',
          'title': 'Ferry',
          'amountInPaise': 1500,
        },
        createdAt: DateTime(2026, 11, 29, 10),
        originDeviceId: 'dev-alice',
      );

      // Layer 1 BLE GATT
      final gattBytes = TripSyncSecurityGuard.encodeGattPacket(
        storage: aliceStorage,
        tripId: 'trip-123',
        mutations: [mBle],
        senderId: 'u1',
        senderDeviceId: 'dev-alice',
      );
      expect(
        gattBytes.length,
        lessThanOrEqualTo(512),
        reason: 'Single compact signed BLE packet should fit inside 512B MTU',
      );
      // Confidentiality check: plaintext expense title absent on BLE wire
      expect(utf8.decode(gattBytes), isNot(contains('Ferry')));

      final bobBleLayer = BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: bobSync,
        storage: bobStorage,
      );
      final bleRes = await bobBleLayer.receiveGattPayload(
        gattBytes,
        expectedTripId: 'trip-123',
        currentUserId: 'u2',
      );
      expect(bleRes.success, isTrue);
      expect(bleRes.mutationsReceived, 1);

      // Layer 2 & 3 LAN / Hotspot
      final mLan = SyncMutation(
        id: 'mut-lan-1',
        clientMutationId: 'cid-lan-1',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-123',
          'id': 'exp-lan-1',
          'title': 'Secret Resort Suite',
          'amountInPaise': 45000,
        },
        createdAt: DateTime(2026, 11, 29, 11),
        originDeviceId: 'dev-alice',
      );
      final aliceLan = NearbyLanAutoLayer(
        p2pService: P2PSyncService(aliceStorage, aliceSync, bleService: BleDiscoveryService()),
        syncService: aliceSync,
        storage: aliceStorage,
      );
      final bobLan = NearbyLanAutoLayer(
        p2pService: P2PSyncService(bobStorage, bobSync, bleService: BleDiscoveryService()),
        syncService: bobSync,
        storage: bobStorage,
      );

      await aliceSync.enqueueMutation(
        MutationType.addExpense,
        mLan.payload,
        idempotencyKey: 'cid-lan-1',
      );
      final lanEnv = aliceLan.buildSignedEnvelope(
        tripId: 'trip-123',
        senderId: 'u1',
        deviceId: 'dev-alice',
        layer: TripSyncSecurityGuard.layerHotspot,
      );
      // Confidentiality check on LAN/Hotspot envelope JSON
      expect(jsonEncode(lanEnv.toWireJson()), isNot(contains('Secret Resort Suite')));

      final lanRes = await bobLan.receiveSignedEnvelope(
        lanEnv.toWireJson(),
        expectedTripId: 'trip-123',
        currentUserId: 'u2',
        expectedLayer: TripSyncSecurityGuard.layerHotspot,
      );
      expect(lanRes.success, isTrue);
      expect(lanRes.mutationsReceived, 1);

      // Layer 4 QR
      final mQr = SyncMutation(
        id: 'mut-qr-1',
        clientMutationId: 'cid-qr-1',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-123',
          'id': 'exp-qr-1',
          'title': 'Private Dinner',
          'amountInPaise': 8000,
        },
        createdAt: DateTime(2026, 11, 29, 12),
        originDeviceId: 'dev-alice',
      );
      final qrPayload = TripSyncSecurityGuard.encodeSignedQrPayload(
        storage: aliceStorage,
        tripId: 'trip-123',
        mutations: [mQr],
        senderId: 'u1',
        senderDeviceId: 'dev-alice',
      );
      final bobOrch = buildOrchestrator(customStorage: bobStorage, customSync: bobSync);
      final qrRes = await bobOrch.importQrPayload(
        qrPayload,
        expectedTripId: 'trip-123',
        currentUserId: 'u2',
      );
      expect(qrRes.success, isTrue);
      expect(qrRes.imported, 1);

      // Verify ALL 3 merged cleanly into Bob's real SQLite database!
      final bobExpenses = bobDb.getSavedExpenses('trip-123');
      expect(bobExpenses.length, 3);
      expect(
        bobExpenses.map((e) => e['id']).toSet(),
        containsAll(['exp-ble-1', 'exp-lan-1', 'exp-qr-1']),
      );

      bobOrch.dispose();
    });

    test('H3: payloads from a DIFFERENT / unjoined trip are rejected before touching SQLite', () async {
      final attackerMutation = SyncMutation(
        id: 'mut-evil-1',
        clientMutationId: 'cid-evil-1',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-attacker-999',
          'id': 'exp-evil-1',
          'title': 'Fake Injection',
          'amountInPaise': 9999999,
        },
        createdAt: DateTime(2026, 11, 29),
        originDeviceId: 'dev-mallory',
      );

      final foreignQr = TripSyncSecurityGuard.encodeSignedQrPayload(
        storage: attackerStorage,
        tripId: 'trip-attacker-999',
        mutations: [attackerMutation],
        senderId: 'u_mallory',
        senderDeviceId: 'dev-mallory',
      );

      // Direct guard throws InvalidTripSyncSignatureException
      expect(
        () => TripSyncSecurityGuard.decodeAndVerifyQrPayload(
          storage: bobStorage,
          encoded: foreignQr,
          currentUserId: 'u2',
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // Orchestrator & BLE reject without touching SQLite
      final bobOrch = buildOrchestrator(customStorage: bobStorage, customSync: bobSync);
      final qrRes = await bobOrch.importQrPayload(foreignQr, currentUserId: 'u2');
      expect(qrRes.success, isFalse);
      expect(qrRes.isSecurityRejection, isTrue);

      final bobBleLayer = BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: bobSync,
        storage: bobStorage,
      );
      final foreignGatt = TripSyncSecurityGuard.encodeGattPacket(
        storage: attackerStorage,
        tripId: 'trip-attacker-999',
        mutations: [attackerMutation],
        senderId: 'u_mallory',
      );
      final bleRes = await bobBleLayer.receiveGattPayload(foreignGatt, currentUserId: 'u2');
      expect(bleRes.success, isFalse);

      // Verify ZERO expenses touched SQLite on Bob's device!
      expect(bobDb.getSavedExpenses('trip-123'), isEmpty);
      expect(bobDb.getSavedExpenses('trip-attacker-999'), isEmpty);

      bobOrch.dispose();
    });

    test('H4: tampered HMAC signature, forged sender, unsigned legacy QR, & v1 downgrade are rejected before SQLite', () async {
      final m = SyncMutation(
        id: 'mut-valid-1',
        clientMutationId: 'cid-valid-1',
        type: MutationType.addExpense,
        payload: {
          'tripId': 'trip-123',
          'id': 'exp-should-not-write',
          'title': 'Tamper Target',
          'amountInPaise': 5000,
        },
        createdAt: DateTime(2026, 11, 29),
        originDeviceId: 'dev-alice',
      );

      final validEnv = TripSyncSecurityGuard.signEnvelope(
        storage: aliceStorage,
        tripId: 'trip-123',
        layer: TripSyncSecurityGuard.layerLan,
        mutations: [m],
        senderId: 'u1',
        senderDeviceId: 'dev-alice',
      );
      final wire = validEnv.toWireJson();

      // 1. Tampered HMAC signature (flip last hex char)
      final origSig = wire['g'] as String;
      final flippedSig = origSig.substring(0, 63) + (origSig.endsWith('a') ? 'b' : 'a');
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
          storage: bobStorage,
          rawEnvelope: {...wire, 'g': flippedSig},
          currentUserId: 'u2',
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // 2. Spoofed senderId claiming a real member when sig was computed for u1
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
          storage: bobStorage,
          rawEnvelope: {...wire, 's': 'u2'},
          currentUserId: 'u2',
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // 3. Non-member on same Wi-Fi signing with guessed inviteCode (downgrade attack)
      final weakKey = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-123',
        inviteCode: 'GOA2026', // lacking p2pTripSecret!
      );
      final forgedDowngradeEnv = TripSyncSecurityGuard.signEnvelopeWithSecret(
        tripSyncSecret: weakKey,
        tripId: 'trip-123',
        senderId: 'u_mallory', // non-member!
        layer: TripSyncSecurityGuard.layerHotspot,
        mutations: [m],
      );
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
          storage: bobStorage,
          rawEnvelope: forgedDowngradeEnv.toWireJson(),
          currentUserId: 'u2',
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // 4. Virtual/unclaimed member rejected on BOTH signing & receiving
      final realSecret = TripSyncSecurityGuard.deriveTripSyncSecret(
        tripId: 'trip-123',
        p2pTripSecret: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        inviteCode: 'GOA2026',
      );
      expect(
        () => TripSyncSecurityGuard.signEnvelopeWithSecret(
          tripSyncSecret: realSecret,
          tripId: 'trip-123',
          senderId: 'unclaimed_charlie',
          layer: TripSyncSecurityGuard.layerBle,
          mutations: [m],
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // Even if a raw forged envelope with a valid HMAC targets unclaimed_charlie:
      final virtualSpoofedSig = TripSyncSecurityGuard.computeEnvelopeSignature(
        tripSyncSecret: realSecret,
        tripId: 'trip-123',
        senderId: 'unclaimed_charlie',
        clientMutationIds: validEnv.clientMutationIds,
        payloadHash: validEnv.payloadHash,
      );
      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelope(
          storage: bobStorage,
          rawEnvelope: {
            ...wire,
            's': 'unclaimed_charlie',
            'g': virtualSpoofedSig,
          },
          currentUserId: 'u2',
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );

      // 5. Unsigned legacy raw array QR rejected before touching SQLite
      final rawLegacyQr = base64.encode(
        GZipCodec().encode(utf8.encode(jsonEncode([m.toJson()]))),
      );
      final bobOrch = buildOrchestrator(customStorage: bobStorage, customSync: bobSync);
      final legacyRes = await bobOrch.importQrPayload(
        rawLegacyQr,
        expectedTripId: 'trip-123',
        currentUserId: 'u2',
      );
      expect(legacyRes.success, isFalse);
      expect(legacyRes.isSecurityRejection, isTrue);

      // Verify SQLite stayed 100% untouched!
      expect(bobDb.getSavedExpenses('trip-123'), isEmpty);
      bobOrch.dispose();
    });

    test('H5: non-member on same Local Hotspot HTTP & WebSocket is rejected while valid trip member syncs', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final bobP2p = P2PSyncService(bobStorage, bobSync, deviceId: 'dev-bob');
      final httpClient = HttpClient();

      try {
        await bobP2p.start();
        final port = bobP2p.serverPort!;

        final mHttp = SyncMutation(
          id: 'mut-ws-1',
          clientMutationId: 'cid-ws-1',
          type: MutationType.addExpense,
          payload: {
            'tripId': 'trip-123',
            'id': 'exp-hotspot-1',
            'title': 'Hotspot Taxi',
            'amountInPaise': 1200,
          },
          createdAt: DateTime(2026, 11, 29),
          originDeviceId: 'dev-alice',
        );

        // 1. Attacker Mallory sends forged envelope via HTTP /kith-p2p/cascade-envelope -> 401
        final evilSecret = TripSyncSecurityGuard.deriveTripSyncSecret(
          tripId: 'trip-123',
          p2pTripSecret: 'wrong_secret_000000000000000000',
        );
        final forgedEnv = TripSyncSecurityGuard.signEnvelopeWithSecret(
          tripSyncSecret: evilSecret,
          tripId: 'trip-123',
          senderId: 'u_mallory',
          layer: TripSyncSecurityGuard.layerHotspot,
          mutations: [mHttp],
        );

        final badReq = await httpClient.postUrl(
          Uri.parse('http://127.0.0.1:$port/kith-p2p/cascade-envelope'),
        );
        badReq.headers.contentType = ContentType.json;
        badReq.write(jsonEncode(forgedEnv.toWireJson()));
        final badRes = await badReq.close();
        expect(badRes.statusCode, HttpStatus.unauthorized);
        expect(bobDb.getSavedExpenses('trip-123'), isEmpty);

        // 2. Attacker Mallory sends forged frame over WebSocket /kith-p2p/ws -> rejected & closed
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:$port/kith-p2p/ws?tripId=trip-123',
        );
        final firstWsMsg = Completer<String>();
        ws.listen((data) {
          if (!firstWsMsg.isCompleted) firstWsMsg.complete(data.toString());
        });
        ws.add(jsonEncode(forgedEnv.toWireJson()));
        final wsErrReply = await firstWsMsg.future.timeout(const Duration(seconds: 5));
        expect(wsErrReply, contains('error'));
        expect(bobDb.getSavedExpenses('trip-123'), isEmpty);

        // 3. Valid authenticated member Alice sends signed Hotspot HTTP envelope -> 200 OK & SQLite updated
        final aliceEnv = TripSyncSecurityGuard.signEnvelope(
          storage: aliceStorage,
          tripId: 'trip-123',
          layer: TripSyncSecurityGuard.layerHotspot,
          mutations: [mHttp],
          senderId: 'u1',
          senderDeviceId: 'dev-alice',
        );
        final goodReq = await httpClient.postUrl(
          Uri.parse('http://127.0.0.1:$port/kith-p2p/cascade-envelope'),
        );
        goodReq.headers.contentType = ContentType.json;
        goodReq.write(jsonEncode(aliceEnv.toWireJson()));
        final goodRes = await goodReq.close();
        expect(goodRes.statusCode, HttpStatus.ok);

        final saved = bobDb.getSavedExpenses('trip-123');
        expect(saved.length, 1);
        expect(saved.first['id'], 'exp-hotspot-1');
      } finally {
        httpClient.close();
        await bobP2p.stop();
        HttpOverrides.global = prevOverrides;
      }
    });

    test('H6: BleGattSyncLayer rejects non-member start and falls through cleanly when payload exceeds 512B MTU', () async {
      final bleLayer = BleGattSyncLayer(
        bleService: BleDiscoveryService(),
        syncService: aliceSync,
        storage: aliceStorage,
      );

      // Non-member cannot initiate BLE sync (does not fall through to leak).
      final unauthRes = await bleLayer.trySync(
        tripId: 'trip-123',
        deviceId: 'dev-mallory',
        userId: 'u_mallory',
      );
      expect(unauthRes.success, isFalse);
      expect(unauthRes.shouldFallThrough, isFalse);

      // Enqueue multiple mutations exceeding 512B signed MTU threshold -> falls through to Layer 2.
      for (int i = 0; i < 4; i++) {
        await enqueueExpense(
          id: 'exp-big-$i',
          title: 'Multi-item expense $i with extra notes to exceed 512 bytes',
          targetSync: aliceSync,
        );
      }
      final mtuRes = await bleLayer.trySync(
        tripId: 'trip-123',
        deviceId: 'dev-alice',
        userId: 'u1',
      );
      expect(mtuRes.success, isFalse);
      expect(mtuRes.shouldFallThrough, isTrue);
    });
  });

  // ── I: Participant-Aware Solo vs Multi-Device Sync Mode ──────────────────

  group('I: Participant-Aware Solo vs Multi-Device Sync Mode', () {
    Map<String, dynamic> buildSoloWith3VirtualFixture({
      String tripId = 'trip-solo-virtual',
    }) =>
        {
          'id': tripId,
          'name': 'Solo + 3 Friends Trip',
          'emoji': '🏖️',
          'inviteCode': 'SOLO26',
          'p2pTripSecret': '1234567890abcdef1234567890abcdef',
          'creatorId': 'u1',
          'createdAt': '2026-11-29T10:00:00.000Z',
          'updatedAt': '2026-11-29T10:00:00.000Z',
          'members': [
            {
              'id': 'mbr_u1',
              'userId': 'u1',
              'displayName': 'Darpan',
              'role': 'creator',
              'status': 'claimed',
              'isClaimed': true,
              'isVirtual': false,
            },
            {
              'id': 'mbr_v1',
              'userId': 'unclaimed_meet',
              'displayName': 'Meet',
              'role': 'virtual',
              'status': 'unclaimed',
              'isClaimed': false,
              'isVirtual': true,
            },
            {
              'id': 'mbr_v2',
              'userId': 'unclaimed_karan',
              'displayName': 'Karan',
              'role': 'virtual',
              'status': 'unclaimed',
              'isClaimed': false,
              'isVirtual': true,
            },
            {
              'id': 'mbr_v3',
              'userId': 'unclaimed_rushi',
              'displayName': 'Rushi',
              'role': 'virtual',
              'status': 'unclaimed',
              'isClaimed': false,
              'isVirtual': true,
            },
          ],
        };

    test('I1: 1 real user + 3 virtual members detects hasOtherRealDevices == false; adding 2nd real member flips to true', () {
      final soloMap = buildSoloWith3VirtualFixture();
      final soloTrip = Trip.fromJson(soloMap);

      expect(soloTrip.realJoinedMembersCount, 1);
      expect(soloTrip.hasOtherRealDevices('u1'), isFalse);
      expect(
        TripSyncSecurityGuard.hasOtherRealDevices(soloMap, currentUserId: 'u1'),
        isFalse,
      );

      final upgradedMembers = List<TripMember>.from(soloTrip.members)
        ..add(
          TripMember(
            id: 'mbr_u2',
            userId: 'u2',
            displayName: 'Neel',
            role: 'member',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: DateTime(2026, 11, 29),
          ),
        );
      final sharedTrip = soloTrip.copyWith(members: upgradedMembers);

      expect(sharedTrip.realJoinedMembersCount, 2);
      expect(sharedTrip.hasOtherRealDevices('u1'), isTrue);
      expect(
        TripSyncSecurityGuard.hasOtherRealDevices(
          sharedTrip.toJson(),
          currentUserId: 'u1',
        ),
        isTrue,
      );
    });

    test('I2: Solo / 3-virtual trip bypasses BLE, LAN, Hotspot, QR and uses Cloud Backup stage only', () async {
      final soloMap = buildSoloWith3VirtualFixture();
      await storage.saveTrips([soloMap]);
      await enqueueExpense(tripId: 'trip-solo-virtual');

      final spyBle = _FakeBleLayer(
        storage,
        syncService,
        result: BleGattSyncResult.fallThrough,
      );
      final spyLan = _FakeLanLayer(
        storage,
        syncService,
        result: NearbyLanSyncResult.timeout,
      );
      final dynamicConn = ConnectivityService(
        overrideOnlineForTesting: false,
        enableNativeNetworkEvents: false,
      );

      final o = buildOrchestrator(
        ble: spyBle,
        lan: spyLan,
        conn: dynamicConn,
      );

      await o.start(
        tripId: 'trip-solo-virtual',
        deviceId: 'dev-1',
        userId: 'u1',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Offline on Solo+Virtual -> cloudBackupOnly, ZERO BLE/LAN calls!
      expect(o.hasOtherRealDevices, isFalse);
      expect(o.realJoinedMembersCount, 1);
      expect(o.stage, SyncCascadeStage.cloudBackupOnly);
      expect(spyBle.trySyncCalls, 0);
      expect(spyLan.trySyncCalls, 0);

      // QR trigger is also ignored on Solo/Virtual trip.
      o.triggerQrSync();
      expect(o.stage, SyncCascadeStage.cloudBackupOnly);

      // Reconnecting -> switches cleanly to synced without touching BLE/LAN.
      dynamicConn.setOnlineForTesting(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(o.stage, SyncCascadeStage.synced);
      expect(spyBle.trySyncCalls, 0);
      expect(spyLan.trySyncCalls, 0);

      o.dispose();
      dynamicConn.dispose();
    });

    test('I3: joining a 2nd real member via AppEventBus automatically upgrades Solo trip to full 4-Layer Cascade', () async {
      final soloMap = buildSoloWith3VirtualFixture();
      await storage.saveTrips([soloMap]);
      await enqueueExpense(tripId: 'trip-solo-virtual');

      final bus = AppEventBus();
      final spyBle = _FakeBleLayer(
        storage,
        syncService,
        result: BleGattSyncResult.fallThrough,
      );
      final spyLan = _FakeLanLayer(
        storage,
        syncService,
        result: NearbyLanSyncResult.timeout,
        delay: const Duration(milliseconds: 20),
      );
      final o = buildOrchestrator(
        ble: spyBle,
        lan: spyLan,
        conn: offlineConn,
        eventBus: bus,
      );

      await o.start(
        tripId: 'trip-solo-virtual',
        deviceId: 'dev-1',
        userId: 'u1',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(o.stage, SyncCascadeStage.cloudBackupOnly);
      expect(spyBle.trySyncCalls, 0);
      expect(spyLan.trySyncCalls, 0);

      // 2nd real friend joins!
      final upgradedMembers = [
        ...List<Map<String, dynamic>>.from(soloMap['members'] as List),
        {
          'id': 'mbr_u2',
          'userId': 'u2',
          'displayName': 'Neel',
          'role': 'member',
          'status': 'claimed',
          'isClaimed': true,
          'isVirtual': false,
        },
      ];
      final upgradedTripMap = {...soloMap, 'members': upgradedMembers};
      await storage.saveTrips([upgradedTripMap]);
      bus.emit(TripJoinedEvent(trip: Trip.fromJson(upgradedTripMap)));

      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(o.hasOtherRealDevices, isTrue);
      expect(o.realJoinedMembersCount, 2);
      expect(spyBle.trySyncCalls, greaterThanOrEqualTo(1));
      expect(spyLan.trySyncCalls, greaterThanOrEqualTo(1));
      expect(o.stage, SyncCascadeStage.needsLocalNetworkAction);

      o.dispose();
      bus.dispose();
    });

    testWidgets(
      'I4: TripDetailView shows CloudBackupStatusPill for 1 real + 3 virtual trip (offline & online) and unlocks 4-Layer UI when 2nd real member joins',
      (tester) async {
        AppConfig.setFlavor(AppFlavor.main);
        addTearDown(AppConfig.resetFlavorForTesting);

        final isolatedPrefs = _IsolatedPrefs();
        final db = LocalDatabaseService.inMemory();
        final wStorage = LocalStorageService(isolatedPrefs, databaseService: db);
        final wSync = SyncService(wStorage);
        final wApi = ApiClient();
        final bus = AppEventBus();
        final wConn = ConnectivityService(
          apiClient: wApi,
          syncService: wSync,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final wP2p = P2PSyncService(
          wStorage,
          wSync,
          bleService: BleDiscoveryService(),
        );
        final spyBle = _FakeBleLayer(
          wStorage,
          wSync,
          result: BleGattSyncResult.fallThrough,
        );
        final spyLan = _FakeLanLayer(
          wStorage,
          wSync,
          result: NearbyLanSyncResult.timeout,
          delay: const Duration(milliseconds: 20),
        );
        final orchestrator = CascadeOfflineSyncOrchestrator(
          bleLayer: spyBle,
          lanLayer: spyLan,
          syncService: wSync,
          connectivity: wConn,
          storage: wStorage,
          eventBus: bus,
        );

        final currentUser = GuestUser(
          id: 'u1',
          displayName: 'Darpan',
          recoveryKey: 'SOLO-1111-2222-3333',
          anonymousToken: 'tok_u1',
          createdAt: DateTime(2026, 11, 29),
        );
        await wStorage.saveDeviceId('dev-u1');
        await wStorage.saveUser(currentUser.toJson());

        final soloTripMap = buildSoloWith3VirtualFixture(
          tripId: 'trip_widget_solo',
        );
        final soloTrip = Trip.fromJson(soloTripMap);
        await wStorage.saveTrips([soloTripMap]);
        await enqueueExpense(
          tripId: soloTrip.id,
          id: 'exp-solo-1',
          targetSync: wSync,
        );

        final authService = AuthService(storage: wStorage, apiClient: wApi);
        final userRepo = UserRepository(authService: authService);
        final authVm = AuthViewModel(userRepo: userRepo);
        await authVm.initSession();

        final tripRepo = TripRepository(
          storage: wStorage,
          syncService: wSync,
          apiClient: wApi,
          eventBus: bus,
        );
        final expenseRepo = ExpenseRepository(
          storage: wStorage,
          syncService: wSync,
          apiClient: wApi,
          eventBus: bus,
        );
        final homeVm = HomeViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: wStorage,
        );
        final tripDetailVm = TripDetailViewModel(
          tripRepo: tripRepo,
          expenseRepo: expenseRepo,
          storage: wStorage,
          eventBus: bus,
          connectivityService: wConn,
          enablePeriodicHeartbeat: false,
        );
        await tripDetailVm.loadTrip(soloTrip.id, currentUser.id);

        final notificationService = NotificationService(wStorage);
        final securityService = SecurityLockService(wStorage);
        final themeVm = ThemeViewModel(storage: wStorage);
        final widgetService = KithWidgetService(storage: wStorage);

        try {
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<LocalStorageService>.value(value: wStorage),
                Provider<ApiClient>.value(value: wApi),
                Provider<SyncService>.value(value: wSync),
                Provider<P2PSyncService>.value(value: wP2p),
                ChangeNotifierProvider<ConnectivityService>.value(value: wConn),
                ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                  value: orchestrator,
                ),
                Provider<TripRepository>.value(value: tripRepo),
                Provider<ExpenseRepository>.value(value: expenseRepo),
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
                  create: (_) => CurrencyViewModel(storage: wStorage),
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
                supportedLocales: const [Locale('en')],
                home: TripDetailView(tripId: soloTrip.id),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Offline Solo + 3 Virtual -> CloudBackupStatusPill only, ZERO P2P/Hotspot UI.
          expect(find.byType(CloudBackupStatusPill), findsOneWidget);
          expect(
            find.textContaining('Saved locally, will back up to cloud when online'),
            findsOneWidget,
          );
          expect(find.byType(InlineNearbySyncCard), findsNothing);
          expect(find.textContaining('Hotspot'), findsNothing);
          expect(spyBle.trySyncCalls, 0);
          expect(spyLan.trySyncCalls, 0);

          // 2. Online Solo + 3 Virtual -> "Synced to cloud" / "Cloud backup active"
          wConn.setOnlineForTesting(true);
          await tester.pumpAndSettle();
          expect(find.text('Synced to cloud'), findsOneWidget);
          expect(find.text('Cloud backup active'), findsOneWidget);
          expect(find.byType(InlineNearbySyncCard), findsNothing);

          // 3. Go back offline and join a 2nd real member ('u2') -> auto-upgrades to 4-layer cascade!
          wConn.setOnlineForTesting(false);
          await tester.pumpAndSettle();

          final upgradedMembers = [
            ...List<Map<String, dynamic>>.from(soloTripMap['members'] as List),
            {
              'id': 'mbr_u2',
              'userId': 'u2',
              'displayName': 'Neel',
              'role': 'member',
              'status': 'claimed',
              'isClaimed': true,
              'isVirtual': false,
            },
          ];
          final upgradedTripMap = {...soloTripMap, 'members': upgradedMembers};
          await wStorage.saveTrips([upgradedTripMap]);
          bus.emit(TripJoinedEvent(trip: Trip.fromJson(upgradedTripMap)));

          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();

          expect(find.byType(CloudBackupStatusPill), findsNothing);
          expect(orchestrator.hasOtherRealDevices, isTrue);
          expect(spyBle.trySyncCalls, greaterThanOrEqualTo(1));
          expect(spyLan.trySyncCalls, greaterThanOrEqualTo(1));
          expect(find.byType(InlineNearbySyncCard), findsOneWidget);
          expect(find.text('Tap for 1-step Hotspot sync'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          orchestrator.dispose();
          wConn.dispose();
          tripDetailVm.stopHeartbeat();
          tripDetailVm.dispose();
          homeVm.dispose();
          authVm.dispose();
          bus.dispose();
          await wP2p.stop();
          db.dispose();
        }
      },
    );
  });

  group('J: OfflineSyncSheet Dual Options & Composite SQLite Deduplication', () {
    testWidgets(
      'J1: OfflineSynchronizationSheet shows Instant QR Sync and expandable 3-step Hotspot guide without overflow',
      (tester) async {
        final isolatedPrefs = _IsolatedPrefs();
        final db = LocalDatabaseService.inMemory();
        final isoStorage = LocalStorageService(
          isolatedPrefs,
          databaseService: db,
        );
        await isoStorage.saveDeviceId('dev-j1');
        await isoStorage.saveUser({'id': 'u1', 'displayName': 'Darpan'});
        await isoStorage.saveTrips([_buildTripFixture()]);

        final isoSync = SyncService(isoStorage);
        final p2p = P2PSyncService(
          isoStorage,
          isoSync,
          bleService: BleDiscoveryService(),
        );
        final conn = ConnectivityService(
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final orchestrator = CascadeOfflineSyncOrchestrator(
          bleLayer: bleFallThrough(),
          lanLayer: _FakeLanLayer(isoStorage, isoSync, result: NearbyLanSyncResult.timeout),
          syncService: isoSync,
          connectivity: conn,
          storage: isoStorage,
        );
        isoSync.handleConnectivityChange(false);

        try {
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<LocalStorageService>.value(value: isoStorage),
                Provider<SyncService>.value(value: isoSync),
                Provider<P2PSyncService>.value(value: p2p),
                ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
                  value: orchestrator,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.lightTheme,
                home: const Scaffold(
                  body: OfflineSynchronizationSheet(tripId: 'trip-123'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Instant QR Sync'), findsOneWidget);
          expect(find.text('Scan or Show QR'), findsOneWidget);
          expect(
            find.text('Step-by-Step Hotspot & Nearby Sync'),
            findsOneWidget,
          );

          await tester.ensureVisible(
            find.byKey(const Key('offline_sync_hotspot_toggle')),
          );
          await tester.tap(
            find.byKey(const Key('offline_sync_hotspot_toggle')),
          );
          await tester.pumpAndSettle();

          expect(find.text('Step 1: Bluetooth & Location ON'), findsOneWidget);
          expect(
            find.text('Step 2: Connect to Same Mobile Hotspot'),
            findsOneWidget,
          );
          expect(find.text('Step 3: Keep Kith Open Nearby'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          orchestrator.dispose();
          conn.dispose();
          await p2p.stop();
          db.dispose();
        }
      },
    );

    test(
      'J2: Importing duplicate composite-key expense via QR and SQLite merges cleanly into 1 row',
      () async {
        final isolatedPrefs = _IsolatedPrefs();
        final db = LocalDatabaseService.inMemory();
        final isoStorage = LocalStorageService(
          isolatedPrefs,
          databaseService: db,
        );
        await isoStorage.saveDeviceId('dev-j2');
        await isoStorage.saveUser({'id': 'u1', 'displayName': 'Darpan'});
        await isoStorage.saveTrips([_buildTripFixture()]);

        // Pre-seed local expense under UUID 'exp_local_001'
        await isoStorage.saveExpenses('trip-123', [
          {
            'id': 'exp_local_001',
            'tripId': 'trip-123',
            'title': 'Hotel Advance',
            'amountInPaise': 350000,
            'paidById': 'mbr_u1',
            'splits': [
              {'memberId': 'mbr_u1', 'amountInPaise': 175000},
              {'memberId': 'mbr_u2', 'amountInPaise': 175000},
            ],
            'createdAt': '2026-11-29T10:00:00.000Z',
            'updatedAt': '2026-11-29T10:00:00.000Z',
          },
        ]);

        final isoSync = SyncService(isoStorage);
        final conn = ConnectivityService(
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final orchestrator = CascadeOfflineSyncOrchestrator(
          bleLayer: _FakeBleLayer(isoStorage, isoSync, result: BleGattSyncResult.fallThrough),
          lanLayer: _FakeLanLayer(isoStorage, isoSync, result: NearbyLanSyncResult.timeout),
          syncService: isoSync,
          connectivity: conn,
          storage: isoStorage,
        );
        isoSync.handleConnectivityChange(false);

        try {
          // Remote friend creates same expense under DIFFERENT id & clientMutationId
          final remoteDupQr = TripSyncSecurityGuard.encodeSignedQrPayload(
            storage: isoStorage,
            tripId: 'trip-123',
            senderId: 'u2',
            mutations: [
              SyncMutation(
                id: 'mut_remote_dup',
                clientMutationId: 'cid_remote_dup',
                userId: 'u2',
                type: MutationType.addExpense,
                payload: {
                  'id': 'exp_remote_999',
                  'tripId': 'trip-123',
                  'title': '  hotel  advance ',
                  'amountInPaise': 350000,
                  'paidById': 'mbr_u1',
                  'splits': [
                    {'memberId': 'mbr_u1', 'amountInPaise': 175000},
                    {'memberId': 'mbr_u2', 'amountInPaise': 175000},
                  ],
                  'createdAt': '2026-11-29T14:00:00.000Z',
                  'updatedAt': '2026-11-29T14:00:00.000Z',
                },
                createdAt: DateTime.utc(2026, 11, 29, 14, 0),
              ),
            ],
          );

          final importRes = await orchestrator.importQrPayload(
            remoteDupQr,
            expectedTripId: 'trip-123',
          );
          expect(importRes.success, isTrue);

          final sqlRows = db.getSavedExpenses('trip-123');
          expect(sqlRows.length, equals(1));
          expect(sqlRows.single['id'], equals('exp_local_001'));
        } finally {
          orchestrator.dispose();
          conn.dispose();
          db.dispose();
        }
      },
    );
  });

  group('K: Mobile Hotspot Bidirectional HTTP Sync (No mDNS)', () {
    test(
      'K1: Two real local HttpServer peer instances on 127.0.0.1 execute /kith-p2p/handshake + /kith-p2p/sync and converge A = B',
      () async {
        final hostDb = LocalDatabaseService.inMemory();
        final clientDb = LocalDatabaseService.inMemory();
        final hostStorage = LocalStorageService(_IsolatedPrefs(), databaseService: hostDb);
        final clientStorage = LocalStorageService(_IsolatedPrefs(), databaseService: clientDb);

        await hostStorage.saveDeviceId('dev-hotspot-host');
        await clientStorage.saveDeviceId('dev-hotspot-client');
        await hostStorage.saveUser({'id': 'u1', 'displayName': 'Darpan'});
        await clientStorage.saveUser({'id': 'u2', 'displayName': 'Rohan'});

        final tripMap = {
          'id': 'trip-123',
          'name': 'Goa Hotspot Trip',
          'emoji': '🌴',
          'creatorId': 'u1',
          'currencyCode': 'INR',
          'inviteCode': 'HOT123',
          'lifecycleState': 'active',
          'startedAt': '2026-12-01T08:00:00.000Z',
          'createdAt': '2026-12-01T08:00:00.000Z',
          'updatedAt': '2026-12-01T08:00:00.000Z',
          'members': [
            {
              'id': 'mbr_u1',
              'userId': 'u1',
              'displayName': 'Darpan',
              'role': 'creator',
              'isClaimed': true,
              'joinedAt': '2026-12-01T08:00:00.000Z',
            },
            {
              'id': 'mbr_u2',
              'userId': 'u2',
              'displayName': 'Rohan',
              'role': 'member',
              'isClaimed': true,
              'joinedAt': '2026-12-01T08:00:00.000Z',
            },
          ],
        };
        await hostStorage.saveTrips([Map<String, dynamic>.from(tripMap)]);
        await clientStorage.saveTrips([Map<String, dynamic>.from(tripMap)]);

        final hostSync = SyncService(hostStorage);
        final clientSync = SyncService(clientStorage);
        final hostP2p = P2PSyncService(hostStorage, hostSync);
        final clientP2p = P2PSyncService(clientStorage, clientSync);
        final hostConn = ConnectivityService(
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final clientConn = ConnectivityService(
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );

        final clientOrchestrator = CascadeOfflineSyncOrchestrator(
          bleLayer: BleGattSyncLayer(
            bleService: BleDiscoveryService(),
            syncService: clientSync,
            storage: clientStorage,
          ),
          lanLayer: NearbyLanAutoLayer(
            p2pService: clientP2p,
            syncService: clientSync,
            storage: clientStorage,
          ),
          syncService: clientSync,
          connectivity: clientConn,
          storage: clientStorage,
        );

        final previousHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        try {
          // Host adds exp_host_1 (₹1,200) offline
          await hostStorage.saveExpenses('trip-123', [
            {
              'id': 'exp_host_1',
              'tripId': 'trip-123',
              'title': 'Villa Advance',
              'amountInPaise': 120000,
              'paidById': 'mbr_u1',
              'splits': [
                {'memberId': 'mbr_u1', 'amountInPaise': 60000},
                {'memberId': 'mbr_u2', 'amountInPaise': 60000},
              ],
              'createdAt': '2026-12-01T10:00:00.000Z',
              'updatedAt': '2026-12-01T10:00:00.000Z',
            },
          ]);

          // Client adds exp_client_1 (₹600) offline
          await clientStorage.saveExpenses('trip-123', [
            {
              'id': 'exp_client_1',
              'tripId': 'trip-123',
              'title': 'Scooter Rental',
              'amountInPaise': 60000,
              'paidById': 'mbr_u2',
              'splits': [
                {'memberId': 'mbr_u1', 'amountInPaise': 30000},
                {'memberId': 'mbr_u2', 'amountInPaise': 30000},
              ],
              'createdAt': '2026-12-01T11:00:00.000Z',
              'updatedAt': '2026-12-01T11:00:00.000Z',
            },
          ]);

          await hostP2p.start(targetTripId: 'trip-123');
          await clientP2p.start(targetTripId: 'trip-123');
          expect(hostP2p.httpPort, greaterThan(0));

          final statuses = <String>[];
          final result = await clientOrchestrator.scanHotspotAndSync(
            tripId: 'trip-123',
            overrideHosts: const ['127.0.0.1'],
            overridePort: hostP2p.httpPort,
            onProgress: statuses.add,
          );

          expect(result.success, isTrue, reason: result.errorMessage);
          expect(result.syncedPeerNames, contains('Darpan'));
          expect(statuses, isNotEmpty);

          final hostExpIds = hostStorage
              .getSavedExpenses('trip-123')
              .map((e) => e['id']?.toString())
              .toSet();
          final clientExpIds = clientStorage
              .getSavedExpenses('trip-123')
              .map((e) => e['id']?.toString())
              .toSet();
          expect(hostExpIds, equals({'exp_host_1', 'exp_client_1'}));
          expect(clientExpIds, equals({'exp_host_1', 'exp_client_1'}));

          final hostSnap = TripSyncSecurityGuard.computeTripLedgerSnapshot(
            storage: hostStorage,
            tripId: 'trip-123',
          );
          final clientSnap = TripSyncSecurityGuard.computeTripLedgerSnapshot(
            storage: clientStorage,
            tripId: 'trip-123',
          );
          expect(hostSnap.fingerprint, equals(clientSnap.fingerprint));
          expect(
            hostSnap.netBalancesInPaise,
            equals(clientSnap.netBalancesInPaise),
          );
          expect(hostSnap.netBalancesInPaise['mbr_u1'], equals(30000));
          expect(hostSnap.netBalancesInPaise['mbr_u2'], equals(-30000));
        } finally {
          HttpOverrides.global = previousHttpOverrides;
          await hostP2p.stop();
          await clientP2p.stop();
          clientOrchestrator.dispose();
          hostConn.dispose();
          clientConn.dispose();
          hostSync.dispose();
          clientSync.dispose();
          hostDb.dispose();
          clientDb.dispose();
        }
      },
    );
  });
}
