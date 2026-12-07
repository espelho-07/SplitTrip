import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/data/sync/trip_sync_security_guard.dart';
import 'package:kith_app/domain/engine/money_engine.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('App Update Zero-Data-Loss & Multi-Skill Security Audit', () {
    test('1. Upgrading legacy v1/v2 SQLite DB preserves active trip, partial expense & outbox with 0-paisa drift', () async {
      final tempDir = Directory.systemTemp.createTempSync('kith_upgrade_audit_');
      final dbPath = '${tempDir.path}${Platform.pathSeparator}kith_legacy.db';

      // Seed a legacy v1/v2 SQLite database WITHOUT newer columns
      final legacyDb = sqlite3.open(dbPath);
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final tripJson = jsonEncode({
        'id': 'trip_legacy_1',
        'name': 'Legacy Goa',
        'currencyCode': 'INR',
        'creatorId': 'usr_legacy_a',
        'inviteCode': 'LEG123',
        'lifecycleState': 'active',
        'createdAt': nowIso,
        'updatedAt': nowIso,
        'members': [
          {
            'id': 'mbr_legacy_a',
            'userId': 'usr_legacy_a',
            'displayName': 'Darpan',
            'role': 'creator',
            'joinedAt': nowIso,
          },
          {
            'id': 'mbr_legacy_b',
            'userId': 'usr_legacy_b',
            'displayName': 'Nil',
            'role': 'member',
            'joinedAt': nowIso,
          },
        ],
      });
      final expenseJson = jsonEncode({
        'id': 'exp_legacy_1',
        'tripId': 'trip_legacy_1',
        'title': 'Hotel Advance',
        'amountInPaise': 1000000,
        'paidAmountInPaise': 350000,
        'isPartialPaymentEnabled': true,
        'paidById': 'mbr_legacy_a',
        'splitType': 'equal',
        'splits': [
          {'memberId': 'mbr_legacy_a', 'amountInPaise': 500000},
          {'memberId': 'mbr_legacy_b', 'amountInPaise': 500000},
        ],
        'createdAt': nowIso,
        'updatedAt': nowIso,
      });
      final outboxJson = jsonEncode({
        'id': 'mut_legacy_1',
        'clientMutationId': 'cmut_legacy_1',
        'idempotencyKey': 'cmut_legacy_1',
        'userId': 'usr_legacy_a',
        'type': 'addExpense',
        'payload': {'tripId': 'trip_legacy_1', 'id': 'exp_legacy_1'},
        'createdAt': nowIso,
        'syncState': 'localPending',
        'outboxStatus': 'PENDING',
      });

      legacyDb.execute('''
        CREATE TABLE trips (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          description TEXT,
          emoji TEXT NOT NULL DEFAULT '✈️',
          cover_gradient_index INTEGER NOT NULL DEFAULT 0,
          currency_code TEXT NOT NULL DEFAULT 'INR',
          creator_id TEXT NOT NULL,
          lifecycle_state TEXT NOT NULL DEFAULT 'active',
          invite_code TEXT NOT NULL,
          p2p_trip_secret TEXT,
          trip_mode TEXT NOT NULL DEFAULT 'split_only',
          revision INTEGER NOT NULL DEFAULT 1,
          completion_mode TEXT,
          started_at TEXT NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          raw_json TEXT NOT NULL
        );
      ''');
      legacyDb.execute('''
        CREATE TABLE trip_members (
          id TEXT PRIMARY KEY,
          trip_id TEXT NOT NULL,
          user_id TEXT NOT NULL,
          display_name TEXT NOT NULL,
          avatar_url TEXT,
          role TEXT NOT NULL DEFAULT 'member',
          upi_id TEXT,
          joined_at TEXT NOT NULL,
          raw_json TEXT NOT NULL
        );
      ''');
      legacyDb.execute('''
        CREATE TABLE expenses (
          id TEXT PRIMARY KEY,
          trip_id TEXT NOT NULL,
          title TEXT NOT NULL,
          amount REAL NOT NULL,
          currency TEXT NOT NULL DEFAULT 'INR',
          paid_by TEXT NOT NULL,
          date TEXT NOT NULL,
          category TEXT NOT NULL DEFAULT 'general',
          split_type TEXT NOT NULL DEFAULT 'equal',
          client_mutation_id TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          raw_json TEXT NOT NULL
        );
      ''');
      legacyDb.execute('''
        CREATE TABLE mutation_outbox (
          id TEXT PRIMARY KEY,
          type TEXT NOT NULL,
          payload TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'PENDING',
          retry_count INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          raw_json TEXT NOT NULL
        );
      ''');

      legacyDb.execute(
        'INSERT INTO trips (id, name, creator_id, invite_code, started_at, created_at, updated_at, raw_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?);',
        ['trip_legacy_1', 'Legacy Goa', 'usr_legacy_a', 'LEG123', nowIso, nowIso, nowIso, tripJson],
      );
      legacyDb.execute(
        'INSERT INTO expenses (id, trip_id, title, amount, paid_by, date, client_mutation_id, created_at, updated_at, raw_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
        ['exp_legacy_1', 'trip_legacy_1', 'Hotel Advance', 10000.0, 'mbr_legacy_a', nowIso, 'cmut_legacy_1', nowIso, nowIso, expenseJson],
      );
      legacyDb.execute(
        'INSERT INTO mutation_outbox (id, type, payload, status, created_at, raw_json) VALUES (?, ?, ?, ?, ?, ?);',
        ['mut_legacy_1', 'addExpense', '{}', 'PENDING', nowIso, outboxJson],
      );
      legacyDb.dispose();

      // Upgrade in-place using LocalDatabaseService.init
      final upgraded = await LocalDatabaseService.init(customPath: dbPath);
      try {
        final trips = upgraded.getSavedTrips();
        expect(trips.length, 1);
        expect(trips.first['id'], 'trip_legacy_1');

        final expenses = upgraded.getSavedExpenses('trip_legacy_1');
        expect(expenses.length, 1);
        expect(expenses.first['amountInPaise'], 1000000);
        expect(expenses.first['paidAmountInPaise'], 350000);

        final outbox = upgraded.getOutboxMutations();
        expect(outbox.length, 1);
        expect(outbox.first['clientMutationId'], 'cmut_legacy_1');

        // Verify 0-paisa drift on MoneyEngine proration
        final baseSplits = MoneyEngine.calculateEqualSplits(
          totalPaise: 1000000,
          participantMemberIds: ['mbr_legacy_a', 'mbr_legacy_b'],
        );
        final prorated = MoneyEngine.prorateSplitsForPaidAmount(
          totalAmountInPaise: 1000000,
          paidAmountInPaise: 350000,
          splits: baseSplits,
          priorityMemberId: 'mbr_legacy_a',
        );
        expect(prorated.fold<int>(0, (s, e) => s + e.amountInPaise), 350000);
      } finally {
        upgraded.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    });

    test('2. TripSyncSecurityGuard blocks cross-trip secret/envelope reuse', () {
      final secretA = TripSyncSecurityGuard.deriveCanonicalTripSyncSecret('trip_A');
      final secretB = TripSyncSecurityGuard.deriveCanonicalTripSyncSecret('trip_B');

      final mutation = SyncMutation(
        id: 'mut_cross',
        clientMutationId: 'cmut_cross',
        idempotencyKey: 'exp_cross',
        userId: 'usr_a',
        type: MutationType.addExpense,
        payload: {'tripId': 'trip_A', 'amountInPaise': 10000},
        createdAt: DateTime.utc(2026, 12, 6),
        syncState: SyncState.localPending,
        outboxStatus: OutboxStatus.pending,
      );

      final env = TripSyncSecurityGuard.signEnvelopeWithSecret(
        tripSyncSecret: secretA,
        tripId: 'trip_A',
        senderId: 'usr_a',
        layer: 'qr',
        mutations: [mutation],
      );

      expect(
        () => TripSyncSecurityGuard.verifyAndUnwrapEnvelopeWithSecret(
          tripSyncSecret: secretB,
          envelope: env,
        ),
        throwsA(isA<InvalidTripSyncSignatureException>()),
      );
    });
  });
}
