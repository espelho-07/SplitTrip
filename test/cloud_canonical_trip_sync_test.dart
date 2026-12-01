import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/services/connectivity_service.dart';
import 'package:kith_app/data/repositories/expense_repository.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/mutual_qr_reconciliation_service.dart';
import 'package:kith_app/domain/engine/deterministic_ledger_reconciler.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/guest_user.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cloud-Canonical Single-Trip & Multi-Device Sync Engine', () {
    test(
      '1. Offline trip synced via QR promotes to 1 canonical cloud trip, preserves member.id on claim, and converges LEDGER-XXXXXX after post-flush pullTripDelta',
      () async {
        final dbA = LocalDatabaseService.inMemory();
        final dbB = LocalDatabaseService.inMemory();
        final storageA = LocalStorageService(_IsolatedPrefs(), databaseService: dbA);
        final storageB = LocalStorageService(_IsolatedPrefs(), databaseService: dbB);

        final alice = GuestUser(
          id: 'usr_alice_c',
          kithId: 'KITH-ALIC-0001',
          displayName: 'Alice',
          recoveryKey: 'KITH-REC-ALICE',
          anonymousToken: 'tok_alice_c',
          createdAt: DateTime.now(),
        );
        final neel = GuestUser(
          id: 'usr_neel_c',
          kithId: 'KITH-NEEL-0001',
          displayName: 'Neel',
          recoveryKey: 'KITH-REC-NEEL',
          anonymousToken: 'tok_neel_c',
          createdAt: DateTime.now(),
        );
        await storageA.saveUser(alice.toJson());
        await storageB.saveUser(neel.toJson());

        // Simulated authoritative PostgreSQL cloud ledger
        final cloudTrips = <String, Map<String, dynamic>>{};
        final cloudExpensesByTrip = <String, Map<String, Map<String, dynamic>>>{};
        int serverRevision = 1;
        bool isCloudReachable = false;

        http.Response jsonResponse(Object body, [int status = 200]) =>
            http.Response.bytes(
              utf8.encode(jsonEncode(body)),
              status,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );

        MockClient buildCloudMockClient() {
          return MockClient((request) async {
            if (!isCloudReachable) {
              return http.Response('Offline', 503);
            }
            final path = request.url.path;
            if (path.endsWith('/health')) {
              return jsonResponse({'status': 'ok'});
            }
            if (request.method == 'POST' && path.endsWith('/trips')) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final tid = body['id'] as String;
              // Idempotent UPSERT by canonical trip.id (ON CONFLICT (id) DO NOTHING)
              cloudTrips.putIfAbsent(tid, () => {
                    ...body,
                    'creatorId': alice.id,
                    'lifecycleState': 'active',
                    'revision': serverRevision,
                    'createdAt': DateTime.now().toIso8601String(),
                    'updatedAt': DateTime.now().toIso8601String(),
                  });
              cloudExpensesByTrip.putIfAbsent(tid, () => {});
              return jsonResponse({'data': cloudTrips[tid]}, 201);
            }
            if (request.method == 'POST' && path.endsWith('/trips/join')) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final code = (body['inviteCode'] ?? '').toString().toUpperCase();
              final claimMemberId = body['claimMemberId']?.toString();
              final trip = cloudTrips.values.firstWhere(
                (t) =>
                    (t['inviteCode'] ?? t['invite_code'] ?? '')
                        .toString()
                        .toUpperCase()
                        .replaceAll(RegExp(r'[\s\-]'), '') ==
                    code ||
                    (t['id'] ?? '').toString().toUpperCase() == code,
              );
              final members = List<Map<String, dynamic>>.from(
                (trip['members'] as List).map((m) => Map<String, dynamic>.from(m as Map)),
              );
              final idx = members.indexWhere((m) => m['id'] == claimMemberId);
              if (idx != -1) {
                members[idx] = {
                  ...members[idx],
                  'userId': neel.id,
                  'isVirtual': false,
                  'isVirtualMember': false,
                  'isClaimed': true,
                  'status': 'claimed',
                };
              }
              trip['members'] = members;
              serverRevision++;
              trip['revision'] = serverRevision;
              return jsonResponse({'data': trip});
            }
            if (request.method == 'POST' && path.contains('/expenses')) {
              final parts = path.split('/');
              final tid = parts[parts.indexOf('trips') + 1];
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final expId = body['id'] as String;
              cloudExpensesByTrip.putIfAbsent(tid, () => {});
              cloudExpensesByTrip[tid]![expId] = {
                ...body,
                'tripId': tid,
              };
              serverRevision++;
              if (cloudTrips.containsKey(tid)) {
                cloudTrips[tid]!['revision'] = serverRevision;
              }
              return jsonResponse({'data': cloudExpensesByTrip[tid]![expId]}, 201);
            }
            if (request.method == 'DELETE' && path.contains('/expenses/')) {
              final parts = path.split('/');
              final tid = parts[parts.indexOf('trips') + 1];
              final expId = parts[parts.indexOf('expenses') + 1];
              final existing = cloudExpensesByTrip[tid]?[expId];
              if (existing != null) {
                existing['isDeleted'] = true;
                existing['updatedAt'] = DateTime.now().toIso8601String();
              }
              serverRevision++;
              if (cloudTrips.containsKey(tid)) {
                cloudTrips[tid]!['revision'] = serverRevision;
              }
              return jsonResponse({'data': {'deleted': true}});
            }
            if (request.method == 'GET' && RegExp(r'/trips/[^/]+$').hasMatch(path)) {
              final tid = path.split('/').last;
              final trip = cloudTrips[tid];
              if (trip == null) {
                return jsonResponse({'error': {'message': 'Not found'}}, 404);
              }
              final exps = cloudExpensesByTrip[tid]?.values.toList() ?? [];
              return jsonResponse({
                'data': {
                  ...trip,
                  'expenses': exps,
                  'settlements': const [],
                },
              });
            }
            return jsonResponse({});
          });
        }

        final apiA = ApiClient(httpClient: buildCloudMockClient());
        final apiB = ApiClient(httpClient: buildCloudMockClient());
        final busA = AppEventBus();
        final busB = AppEventBus();
        final syncA = SyncService(storageA)..attachEventBus(busA);
        final syncB = SyncService(storageB)..attachEventBus(busB);
        final connA = ConnectivityService(
          apiClient: apiA,
          syncService: syncA,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        final connB = ConnectivityService(
          apiClient: apiB,
          syncService: syncB,
          overrideOnlineForTesting: false,
          enableNativeNetworkEvents: false,
        );
        syncA.attachConnectivityService(connA, apiClient: apiA);
        syncB.attachConnectivityService(connB, apiClient: apiB);

        final tripRepoA = TripRepository(
          storage: storageA,
          syncService: syncA,
          apiClient: apiA,
          eventBus: busA,
          connectivityService: connA,
        );
        final tripRepoB = TripRepository(
          storage: storageB,
          syncService: syncB,
          apiClient: apiB,
          eventBus: busB,
          connectivityService: connB,
        );
        final expRepoA = ExpenseRepository(
          storage: storageA,
          syncService: syncA,
          apiClient: apiA,
          eventBus: busA,
          connectivityService: connA,
        );
        final expRepoB = ExpenseRepository(
          storage: storageB,
          syncService: syncB,
          apiClient: apiB,
          eventBus: busB,
          connectivityService: connB,
        );

        // 1. Device A creates trip offline with virtual friend "Neel" + offline expense
        final offlineTrip = await tripRepoA.createTrip(
          name: 'Coorg Coffee',
          creator: alice,
          initialFriendNames: const ['Neel'],
        );
        final neelVirtual = offlineTrip.members.firstWhere((m) => m.displayName == 'Neel');

        final t1 = DateTime.utc(2026, 11, 30, 1, 0);
        await expRepoA.addExpense(
          Expense(
            id: 'exp_offline_a1',
            tripId: offlineTrip.id,
            title: 'Homestay Advance',
            amountInPaise: 200000,
            category: ExpenseCategory.stay,
            paidById: offlineTrip.members.first.id,
            splits: [
              ExpenseSplit(memberId: offlineTrip.members.first.id, amountInPaise: 100000),
              ExpenseSplit(memberId: neelVirtual.id, amountInPaise: 100000),
            ],
            createdAt: t1,
            updatedAt: t1,
          ),
        );

        // 2. Device A comes online -> promotes CREATE_TRIP + exp_offline_a1 idempotently
        isCloudReachable = true;
        await storageA.saveUser(alice.toJson());
        connA.setOnlineForTesting(true);
        await syncA.flushQueue(apiA, force: true);

        expect(cloudTrips.length, 1);
        expect(cloudTrips.containsKey(offlineTrip.id), isTrue);

        // 3. Device B (Neel) joins via invite code claiming virtual Neel (preserving member.id)
        await storageB.saveUser(neel.toJson());
        connB.setOnlineForTesting(true);
        final joinedTripB = await tripRepoB.joinTrip(
          inviteCodeOrId: offlineTrip.inviteCode,
          user: neel,
          claimMemberId: neelVirtual.id,
          claimToken: neelVirtual.claimToken,
        );
        final claimedNeel = joinedTripB.members.firstWhere((m) => m.userId == neel.id);
        expect(claimedNeel.id, neelVirtual.id, reason: 'Claiming virtual spot must preserve member.id');
        expect(claimedNeel.isVirtual, isFalse);

        // Device A pulls delta so its local trip has claimed Neel as authenticated member
        await storageA.saveUser(alice.toJson());
        await syncA.pullTripDelta(offlineTrip.id, apiClient: apiA);

        // 4. Device B adds an expense online & Device A adds an offline expense, then both sync via QR
        final t2 = DateTime.utc(2026, 11, 30, 1, 5);
        await storageB.saveUser(neel.toJson());
        await expRepoB.addExpense(
          Expense(
            id: 'exp_cloud_b1',
            tripId: offlineTrip.id,
            title: 'Jeep Safari',
            amountInPaise: 80000,
            category: ExpenseCategory.transport,
            paidById: claimedNeel.id,
            splits: [
              ExpenseSplit(memberId: offlineTrip.members.first.id, amountInPaise: 40000),
              ExpenseSplit(memberId: claimedNeel.id, amountInPaise: 40000),
            ],
            createdAt: t2,
            updatedAt: t2,
          ),
        );

        // Device A goes offline, adds exp_offline_a2, syncs with B via QR, then comes online -> flushQueue triggers pullTripDelta!
        connA.setOnlineForTesting(false);
        final t3 = DateTime.utc(2026, 11, 30, 1, 10);
        await storageA.saveUser(alice.toJson());
        await expRepoA.addExpense(
          Expense(
            id: 'exp_offline_a2',
            tripId: offlineTrip.id,
            title: 'Filter Coffee',
            amountInPaise: 20000,
            category: ExpenseCategory.food,
            paidById: offlineTrip.members.first.id,
            splits: [
              ExpenseSplit(memberId: offlineTrip.members.first.id, amountInPaise: 10000),
              ExpenseSplit(memberId: neelVirtual.id, amountInPaise: 10000),
            ],
            createdAt: t3,
            updatedAt: t3,
          ),
        );

        final qrA = MutualQrReconciliationService(storage: storageA, syncService: syncA);
        final payloadA = await qrA.buildPhase1QrPayload(tripId: offlineTrip.id);
        await storageB.saveUser(neel.toJson());
        final qrB = MutualQrReconciliationService(storage: storageB, syncService: syncB);
        await qrB.importAndReconcileQrPayload(payloadA.qrString, expectedTripId: offlineTrip.id);

        await storageA.saveUser(alice.toJson());
        connA.setOnlineForTesting(true);
        await syncA.flushQueue(apiA, force: true);

        // Device B also pulls latest delta
        await storageB.saveUser(neel.toJson());
        await syncB.pullTripDelta(offlineTrip.id, apiClient: apiB);

        final tripA = Trip.fromJson(
          storageA.getSavedTrips().firstWhere((t) => t['id'] == offlineTrip.id),
        );
        final tripB = Trip.fromJson(
          storageB.getSavedTrips().firstWhere((t) => t['id'] == offlineTrip.id),
        );
        final snapA = DeterministicLedgerReconciler.reconcileRawMaps(
          members: tripA.members,
          rawExpenses: storageA.getSavedExpenses(offlineTrip.id),
          rawSettlements: storageA.getSavedTripSettlements(offlineTrip.id),
        );
        final snapB = DeterministicLedgerReconciler.reconcileRawMaps(
          members: tripB.members,
          rawExpenses: storageB.getSavedExpenses(offlineTrip.id),
          rawSettlements: storageB.getSavedTripSettlements(offlineTrip.id),
        );

        expect(cloudTrips.length, 1);
        expect(snapA.sortedExpenses.length, 3);
        expect(snapB.sortedExpenses.length, 3);
        expect(snapA.fingerprint, equals(snapB.fingerprint));
        expect(snapA.netBalancesInPaise, equals(snapB.netBalancesInPaise));

        connA.dispose();
        connB.dispose();
        syncA.dispose();
        syncB.dispose();
        dbA.dispose();
        dbB.dispose();
      },
    );
  });
}
