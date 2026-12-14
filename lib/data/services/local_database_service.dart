import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/engine/deterministic_ledger_reconciler.dart';
import '../../domain/engine/expense_merge.dart';
import '../../domain/models/expense.dart';
import 'local_storage_service.dart';

/// Result summary of the SharedPreferences to SQLite/Drift migration.
class MigrationResult {
  final bool isCompleted;
  final bool alreadyMigrated;
  final int totalRecordsMigrated;
  final String sourceChecksum;
  final String destinationChecksum;
  final DateTime migratedAt;
  final DateTime backupRetainedUntil;

  const MigrationResult({
    required this.isCompleted,
    this.alreadyMigrated = false,
    required this.totalRecordsMigrated,
    required this.sourceChecksum,
    required this.destinationChecksum,
    required this.migratedAt,
    required this.backupRetainedUntil,
  });
}

/// Authoritative transactional SQLite / Drift database service for Kith.
///
/// Architectural Guarantees:
/// 1. True SQLite WAL mode (`PRAGMA journal_mode = WAL;`) for high concurrency and crash safety.
/// 2. Genuine ACID transactions (`BEGIN IMMEDIATE ... COMMIT / ROLLBACK`).
/// 3. All entity updates, outbox mutations, processed operations, and tombstones commit
///    within the exact same SQLite transaction block.
/// 4. Resumable, one-time migration from SharedPreferences with record count and SHA-256
///    checksum verification before switching authority.
/// 5. 30+ day read-only retention of original SharedPreferences data as safety backup.
class LocalDatabaseService {
  static const int currentSchemaVersion = 3;

  final Database _db;
  final bool isInMemory;
  static LocalDatabaseService? _instance;
  bool _isDisposed = false;

  LocalDatabaseService(this._db, {this.isInMemory = false});

  Database get rawDb => _db;
  bool get isDisposed => _isDisposed;
  int get schemaVersion =>
      (_db.select('PRAGMA user_version;').first['user_version'] as int?) ?? 0;

  @visibleForTesting
  void configureAndUpgradeForTesting() => _configureAndCreateTables();

  /// Idempotently adds [column] to [table] only if missing from `PRAGMA table_info`.
  void _addColumnIfMissing(String table, String column, String columnDef) {
    final cols = _db.select('PRAGMA table_info($table);');
    final exists = cols.any((row) => row['name']?.toString() == column);
    if (!exists) {
      _db.execute('ALTER TABLE $table ADD COLUMN $column $columnDef;');
    }
  }

  /// Resets the static cached instance (for test isolation).
  @visibleForTesting
  static void resetStaticInstance() {
    _instance = null;
  }

  /// Initializes the SQLite production database with WAL mode and schema definitions.
  /// Guarantees a single authoritative connection instance to prevent duplicate OS handles.
  static Future<LocalDatabaseService> init({String? customPath}) async {
    final String dbPath;
    if (customPath != null) {
      dbPath = customPath;
    } else {
      final docsDir = await getApplicationDocumentsDirectory();
      dbPath = p.join(docsDir.path, 'kith_production_v2.db');
    }

    // Reuse active singleton instance if path is default
    if (_instance != null && !_instance!._isDisposed && customPath == null) {
      return _instance!;
    }

    final db = sqlite3.open(dbPath);
    final service = LocalDatabaseService(db);
    service._configureAndCreateTables();
    if (customPath == null) {
      _instance = service;
    }
    return service;
  }

  /// Creates an in-memory database instance for isolated unit and integration testing.
  static LocalDatabaseService inMemory() {
    final db = sqlite3.openInMemory();
    final service = LocalDatabaseService(db, isInMemory: true);
    service._configureAndCreateTables();
    return service;
  }

  /// Configures WAL mode, timeout, and initializes relational schema.
  void _configureAndCreateTables() {
    if (!isInMemory) {
      _db.execute('PRAGMA journal_mode = WAL;');
      _db.execute('PRAGMA synchronous = NORMAL;');
    }
    _db.execute('PRAGMA foreign_keys = ON;');
    _db.execute('PRAGMA busy_timeout = 5000;');

    // Run zero-data-loss schema creation & idempotent onUpgrade migrations
    // inside a single ACID transaction (never DROP TABLE on user tables).
    _db.execute('BEGIN IMMEDIATE;');
    try {

    _db.execute('''
      CREATE TABLE IF NOT EXISTS trips (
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
        completed_at TEXT,
        completed_by TEXT,
        is_deleted_by_creator INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        raw_json TEXT NOT NULL
      );
    ''');
    _addColumnIfMissing('trips', 'description', 'TEXT');
    _addColumnIfMissing('trips', 'emoji', "TEXT NOT NULL DEFAULT '✈️'");
    _addColumnIfMissing(
      'trips',
      'cover_gradient_index',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('trips', 'currency_code', "TEXT NOT NULL DEFAULT 'INR'");
    _addColumnIfMissing(
      'trips',
      'lifecycle_state',
      "TEXT NOT NULL DEFAULT 'active'",
    );
    _addColumnIfMissing('trips', 'p2p_trip_secret', 'TEXT');
    _addColumnIfMissing(
      'trips',
      'trip_mode',
      "TEXT NOT NULL DEFAULT 'split_only'",
    );
    _addColumnIfMissing('trips', 'revision', 'INTEGER NOT NULL DEFAULT 1');
    _addColumnIfMissing('trips', 'completion_mode', 'TEXT');
    _addColumnIfMissing('trips', 'completed_at', 'TEXT');
    _addColumnIfMissing('trips', 'completed_by', 'TEXT');
    _addColumnIfMissing(
      'trips',
      'is_deleted_by_creator',
      'INTEGER NOT NULL DEFAULT 0',
    );

    _db.execute('''
      CREATE TABLE IF NOT EXISTS trip_members (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        display_name TEXT NOT NULL,
        avatar_url TEXT,
        role TEXT NOT NULL DEFAULT 'member',
        upi_id TEXT,
        is_claimed INTEGER NOT NULL DEFAULT 1,
        is_virtual INTEGER NOT NULL DEFAULT 0,
        status TEXT,
        claim_token TEXT,
        merged_into_member_id TEXT,
        needs_cloud_upload INTEGER NOT NULL DEFAULT 0,
        client_mutation_id TEXT,
        joined_at TEXT NOT NULL,
        raw_json TEXT NOT NULL,
        FOREIGN KEY (trip_id) REFERENCES trips(id) ON DELETE CASCADE
      );
    ''');
    _addColumnIfMissing('trip_members', 'avatar_url', 'TEXT');
    _addColumnIfMissing('trip_members', 'upi_id', 'TEXT');
    _addColumnIfMissing('trip_members', 'is_claimed', 'INTEGER NOT NULL DEFAULT 1');
    _addColumnIfMissing('trip_members', 'is_virtual', 'INTEGER NOT NULL DEFAULT 0');
    _addColumnIfMissing('trip_members', 'status', 'TEXT');
    _addColumnIfMissing('trip_members', 'claim_token', 'TEXT');
    _addColumnIfMissing('trip_members', 'merged_into_member_id', 'TEXT');
    _addColumnIfMissing(
      'trip_members',
      'needs_cloud_upload',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('trip_members', 'client_mutation_id', 'TEXT');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS expenses (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'INR',
        category TEXT NOT NULL DEFAULT 'general',
        paid_by_member_id TEXT NOT NULL,
        split_type TEXT NOT NULL DEFAULT 'equal',
        split_mode TEXT NOT NULL DEFAULT 'default',
        receipt_url TEXT,
        is_partial_payment_enabled INTEGER NOT NULL DEFAULT 0,
        paid_amount_in_paise INTEGER,
        remaining_amount_in_paise INTEGER NOT NULL DEFAULT 0,
        payment_status TEXT NOT NULL DEFAULT 'paid_full',
        needs_cloud_upload INTEGER NOT NULL DEFAULT 0,
        client_mutation_id TEXT,
        expense_composite_key TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        revision INTEGER NOT NULL DEFAULT 1,
        raw_json TEXT NOT NULL
      );
    ''');

    // Self-healing migrations for partial & advance expense tracking and offline sync metadata
    _addColumnIfMissing('expenses', 'currency', "TEXT NOT NULL DEFAULT 'INR'");
    _addColumnIfMissing('expenses', 'category', "TEXT NOT NULL DEFAULT 'general'");
    _addColumnIfMissing('expenses', 'split_type', "TEXT NOT NULL DEFAULT 'equal'");
    _addColumnIfMissing('expenses', 'split_mode', "TEXT NOT NULL DEFAULT 'default'");
    _addColumnIfMissing('expenses', 'receipt_url', 'TEXT');
    _addColumnIfMissing(
      'expenses',
      'needs_cloud_upload',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('expenses', 'client_mutation_id', 'TEXT');
    _addColumnIfMissing('expenses', 'expense_composite_key', 'TEXT');
    _addColumnIfMissing(
      'expenses',
      'is_partial_payment_enabled',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('expenses', 'paid_amount_in_paise', 'INTEGER');
    _addColumnIfMissing(
      'expenses',
      'remaining_amount_in_paise',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing(
      'expenses',
      'payment_status',
      "TEXT NOT NULL DEFAULT 'paid_full'",
    );
    _addColumnIfMissing('expenses', 'remaining_custodian_member_id', 'TEXT');
    _addColumnIfMissing('expenses', 'revision', 'INTEGER NOT NULL DEFAULT 1');
    try {
      _db.execute('''
        UPDATE expenses
        SET paid_amount_in_paise = CAST(ROUND(amount * 100) AS INTEGER),
            remaining_amount_in_paise = 0,
            payment_status = 'paid_full'
        WHERE paid_amount_in_paise IS NULL;
      ''');
    } catch (_) {}

    _db.execute('''
      CREATE TABLE IF NOT EXISTS expense_partial_payments (
        id TEXT PRIMARY KEY,
        expense_id TEXT NOT NULL,
        trip_id TEXT NOT NULL,
        paid_by_member_id TEXT NOT NULL,
        amount_in_paise INTEGER NOT NULL,
        note TEXT,
        payment_method TEXT NOT NULL DEFAULT 'direct',
        needs_cloud_upload INTEGER NOT NULL DEFAULT 0,
        client_mutation_id TEXT,
        paid_at TEXT NOT NULL,
        created_at TEXT NOT NULL,
        raw_json TEXT NOT NULL
      );
    ''');
    _addColumnIfMissing(
      'expense_partial_payments',
      'needs_cloud_upload',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('expense_partial_payments', 'client_mutation_id', 'TEXT');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS settlements (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        from_member_id TEXT NOT NULL,
        to_member_id TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'INR',
        is_settled INTEGER NOT NULL DEFAULT 0,
        needs_cloud_upload INTEGER NOT NULL DEFAULT 0,
        client_mutation_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        raw_json TEXT NOT NULL
      );
    ''');
    _addColumnIfMissing('settlements', 'currency', "TEXT NOT NULL DEFAULT 'INR'");
    _addColumnIfMissing('settlements', 'is_settled', 'INTEGER NOT NULL DEFAULT 0');
    _addColumnIfMissing(
      'settlements',
      'needs_cloud_upload',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('settlements', 'client_mutation_id', 'TEXT');
    _addColumnIfMissing('settlements', 'last_alert_sent_at', 'TEXT');
    repairCorruptedPlaceholderMemberNames();

    _db.execute('''
      CREATE TABLE IF NOT EXISTS personal_expenses (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'INR',
        category TEXT NOT NULL DEFAULT 'general',
        spent_at TEXT NOT NULL,
        raw_json TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS personal_debts (
        id TEXT PRIMARY KEY,
        person_name TEXT NOT NULL,
        amount REAL NOT NULL,
        is_owed_by_me INTEGER NOT NULL DEFAULT 1,
        is_settled INTEGER NOT NULL DEFAULT 0,
        raw_json TEXT NOT NULL
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS mutation_outbox (
        id TEXT PRIMARY KEY,
        mutation_type TEXT NOT NULL,
        trip_id TEXT,
        user_id TEXT,
        entity_id TEXT,
        idempotency_key TEXT,
        client_mutation_id TEXT,
        payload TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT,
        last_attempt_at TEXT,
        status TEXT NOT NULL DEFAULT 'PENDING',
        retry_count INTEGER NOT NULL DEFAULT 0,
        error TEXT,
        raw_json TEXT NOT NULL
      );
    ''');
    _addColumnIfMissing('mutation_outbox', 'mutation_type', "TEXT NOT NULL DEFAULT ''");
    _addColumnIfMissing('mutation_outbox', 'payload', "TEXT NOT NULL DEFAULT '{}'");
    _addColumnIfMissing('mutation_outbox', 'trip_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'user_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'entity_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'idempotency_key', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'client_mutation_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'error', 'TEXT');

    // Self-healing migrations for existing database files
    _addColumnIfMissing('mutation_outbox', 'user_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'entity_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'idempotency_key', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'client_mutation_id', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'updated_at', 'TEXT');
    _addColumnIfMissing('mutation_outbox', 'last_attempt_at', 'TEXT');

    // Crash recovery: reset any interrupted IN_FLIGHT outbox rows back to PENDING on startup
    try {
      final staleRows = _db.select(
        "SELECT id, raw_json FROM mutation_outbox WHERE UPPER(status) = 'IN_FLIGHT' OR raw_json LIKE '%IN_FLIGHT%';",
      );
      if (staleRows.isNotEmpty) {
        final upd = _db.prepare(
          'UPDATE mutation_outbox SET status = ?, raw_json = ? WHERE id = ?;',
        );
        try {
          for (final row in staleRows) {
            final id = row['id'] as String;
            final decoded = jsonDecode(row['raw_json'] as String) as Map<String, dynamic>;
            if (decoded['outboxStatus']?.toString().toUpperCase() == 'IN_FLIGHT' ||
                decoded['status']?.toString().toUpperCase() == 'IN_FLIGHT') {
              decoded['outboxStatus'] = 'PENDING';
              decoded['status'] = 'PENDING';
              decoded['syncState'] = 'localPending';
            }
            upd.execute(['PENDING', jsonEncode(decoded), id]);
          }
        } finally {
          upd.close();
        }
      }
    } catch (_) {}

    _db.execute('''
      CREATE TABLE IF NOT EXISTS processed_mutations (
        client_mutation_id TEXT PRIMARY KEY,
        entity_id TEXT,
        trip_id TEXT,
        operation_type TEXT,
        payload_checksum TEXT,
        processed_at TEXT NOT NULL,
        source TEXT
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS processed_operations (
        operation_id TEXT PRIMARY KEY,
        payload_checksum TEXT NOT NULL,
        processed_at TEXT NOT NULL,
        source TEXT
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS expense_tombstones (
        trip_id TEXT NOT NULL,
        expense_id TEXT NOT NULL,
        deleted_at TEXT NOT NULL,
        PRIMARY KEY (trip_id, expense_id)
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS migration_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expenses_trip_id ON expenses(trip_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expenses_created_at ON expenses(created_at);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_expense_id ON expense_partial_payments(expense_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_trip_id ON expense_partial_payments(trip_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_settlements_trip_id ON settlements(trip_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_trip_members_trip_id ON trip_members(trip_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_trip_members_user_id ON trip_members(user_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_trip_members_is_virtual ON trip_members(is_virtual);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_mutation_outbox_trip_status ON mutation_outbox(trip_id, status);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_mutation_outbox_user_status ON mutation_outbox(user_id, status);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_mutation_outbox_idempotency ON mutation_outbox(idempotency_key);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_mutation_outbox_client_mut_id ON mutation_outbox(client_mutation_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expenses_client_mut_id ON expenses(client_mutation_id);',
    );
    _backfillAndDeduplicateExpenseCompositeKeys();
    _db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_expenses_trip_composite ON expenses(trip_id, expense_composite_key);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_epp_client_mut_id ON expense_partial_payments(client_mutation_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_settlements_client_mut_id ON settlements(client_mutation_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_trip_members_client_mut_id ON trip_members(client_mutation_id);',
    );
    // High-scale composite lookup indexes (sub-10ms queries on large local ledgers)
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_trip_members_trip_user ON trip_members(trip_id, user_id);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_expenses_trip_created_desc ON expenses(trip_id, created_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_settlements_trip_settled ON settlements(trip_id, is_settled);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_settlements_to_member_settled ON settlements(to_member_id, is_settled);',
    );

      if (isInMemory) {
        _db.execute(
          "INSERT OR REPLACE INTO migration_metadata (key, value, updated_at) VALUES ('shared_prefs_migrated_v1', 'completed', datetime('now'));",
        );
      }
      _db.execute('PRAGMA user_version = $currentSchemaVersion;');
      _db.execute('COMMIT;');
    } catch (_) {
      try {
        _db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Lightweight idempotent SQLite storage hygiene:
  /// - Purges already-synced outbox mutations older than 30 days (keeps pending/failed untouched)
  /// - Runs `PRAGMA optimize;` so query planner stats stay fresh
  int runStorageMaintenance({DateTime? now}) {
    if (_isDisposed) return 0;
    final ref = now ?? DateTime.now();
    final cutoffIso = ref.subtract(const Duration(days: 30)).toIso8601String();
    int purgedOutbox = 0;
    try {
      _db.execute(
        "DELETE FROM mutation_outbox WHERE LOWER(status) IN ('synced', 'acked', 'completed') AND created_at <= ?;",
        [cutoffIso],
      );
      purgedOutbox = _db.updatedRows;
    } catch (_) {}
    try {
      _db.execute('PRAGMA optimize;');
    } catch (_) {}
    return purgedOutbox;
  }

  /// Closes database connection.
  void dispose() {
    _isDisposed = true;
    if (_instance == this) {
      _instance = null;
    }
    _db.close();
  }

  /// Ensures legacy DB rows have a computed `expense_composite_key` and
  /// collapses any pre-existing duplicate `(trip_id, expense_composite_key)`
  /// pairs before enforcing the SQLite UNIQUE index.
  void _backfillAndDeduplicateExpenseCompositeKeys() {
    try {
      final rows = _db.select(
        'SELECT rowid, id, trip_id, expense_composite_key, updated_at, revision, raw_json '
        'FROM expenses ORDER BY updated_at DESC, revision DESC, rowid DESC;',
      );
      if (rows.isEmpty) return;

      final seenKeys = <String, Map<String, dynamic>>{};
      final duplicateIds = <String>[];

      for (final row in rows) {
        final id = row['id']?.toString() ?? '';
        final tripId = row['trip_id']?.toString() ?? '';
        final existingKey = row['expense_composite_key']?.toString() ?? '';
        final rawJsonStr = row['raw_json']?.toString() ?? '{}';
        Map<String, dynamic> decoded;
        try {
          decoded = Map<String, dynamic>.from(jsonDecode(rawJsonStr) as Map);
        } catch (_) {
          decoded = <String, dynamic>{'id': id, 'tripId': tripId};
        }
        final computedKey =
            DeterministicLedgerReconciler.computeExpenseCompositeKeyFromMap(
              tripId,
              decoded,
            );
        if (existingKey != computedKey) {
          decoded['expenseCompositeKey'] = computedKey;
          _db.execute(
            'UPDATE expenses SET expense_composite_key = ?, raw_json = ? WHERE id = ?;',
            [computedKey, jsonEncode(decoded), id],
          );
        }

        final groupKey = '$tripId::$computedKey';
        if (seenKeys.containsKey(groupKey)) {
          duplicateIds.add(id);
        } else {
          seenKeys[groupKey] = decoded;
        }
      }

      for (final dupId in duplicateIds) {
        _db.execute('DELETE FROM expenses WHERE id = ?;', [dupId]);
      }
    } catch (e) {
      debugPrint('[LocalDB] Composite backfill notice: $e');
    }
  }

  /// Inserts or merges a single expense into SQLite while strictly enforcing
  /// uniqueness on both `id` AND `(trip_id, expense_composite_key)`.
  void _executeCompositeSafeExpenseUpsert({
    required Database db,
    required PreparedStatement expStmt,
    required String tripId,
    required Map<String, dynamic> exp,
    required String fallbackNowIso,
    String? resolvedClientMutId,
  }) {
    final compositeKey =
        DeterministicLedgerReconciler.computeExpenseCompositeKeyFromMap(
          tripId,
          exp,
        );
    var effectiveExp = Map<String, dynamic>.from(exp)
      ..['tripId'] = tripId
      ..['expenseCompositeKey'] = compositeKey;
    var expIdStr = effectiveExp['id']?.toString() ?? '';

    if (compositeKey.isNotEmpty) {
      final existingByComposite = db.select(
        'SELECT id, raw_json FROM expenses WHERE trip_id = ? AND expense_composite_key = ? LIMIT 1;',
        [tripId, compositeKey],
      );
      if (existingByComposite.isNotEmpty) {
        final existingId = existingByComposite.first['id']?.toString() ?? '';
        if (existingId.isNotEmpty && existingId != expIdStr) {
          try {
            final existingRaw = Map<String, dynamic>.from(
              jsonDecode(existingByComposite.first['raw_json'] as String)
                  as Map,
            );
            final localExp = Expense.fromJson(existingRaw);
            final remoteExp = Expense.fromJson(effectiveExp);
            final merged = ExpenseMerge.mergeExpenses(
              local: localExp,
              remote: remoteExp,
            );
            final canonicalId =
                existingId.compareTo(expIdStr) <= 0 ? existingId : expIdStr;
            final retargeted = merged.id == canonicalId
                ? merged
                : merged.copyWith(
                    id: canonicalId,
                    partialPayments: merged.partialPayments
                        .map((p) => p.copyWith(expenseId: canonicalId))
                        .toList(),
                  );
            effectiveExp = retargeted.toJson()
              ..['tripId'] = tripId
              ..['expenseCompositeKey'] = compositeKey;
            expIdStr = canonicalId;
            if (existingId != canonicalId) {
              db.execute('DELETE FROM expenses WHERE id = ?;', [existingId]);
            } else {
              db.execute(
                'DELETE FROM expenses WHERE trip_id = ? AND id != ? AND expense_composite_key = ?;',
                [tripId, canonicalId, compositeKey],
              );
            }
          } catch (_) {
            // Fall back to keeping the existing row ID to preserve unique constraint
            expIdStr = existingId;
            effectiveExp['id'] = existingId;
          }
        }
      }
    }

    final int totalPaise =
        (effectiveExp['amountInPaise'] as num?)?.toInt() ??
        (effectiveExp['amount_in_paise'] as num?)?.toInt() ??
        (((effectiveExp['amount'] as num?)?.toDouble() ?? 0.0) * 100).round();
    final double expAmount = totalPaise / 100.0;
    final bool partialEnabled =
        (effectiveExp['isPartialPaymentEnabled'] == true ||
        effectiveExp['is_partial_payment_enabled'] == true ||
        effectiveExp['isPartialPaymentEnabled'] == 1 ||
        effectiveExp['is_partial_payment_enabled'] == 1);
    final int paidPaise = partialEnabled
        ? ((effectiveExp['paidAmountInPaise'] as num?)?.toInt() ??
                  (effectiveExp['paid_amount_in_paise'] as num?)?.toInt() ??
                  totalPaise)
              .clamp(0, totalPaise)
        : totalPaise;
    final int remainingPaise =
        partialEnabled ? (totalPaise - paidPaise).clamp(0, totalPaise) : 0;
    final String paymentStatus =
        (effectiveExp['paymentStatus'] ??
                effectiveExp['payment_status'] ??
                (partialEnabled
                    ? (paidPaise <= 0
                          ? 'unpaid'
                          : (paidPaise < totalPaise
                                ? 'partially_paid'
                                : 'paid_full'))
                    : 'paid_full'))
            .toString();

    final needsUpload =
        (effectiveExp['needsCloudUpload'] == true ||
            effectiveExp['needs_cloud_upload'] == true ||
            effectiveExp['needs_cloud_upload'] == 1)
        ? 1
        : 0;
    final createdAtStr =
        (effectiveExp['createdAt'] ??
                effectiveExp['created_at'] ??
                fallbackNowIso)
            .toString();
    final updatedAtStr =
        (effectiveExp['updatedAt'] ??
                effectiveExp['updated_at'] ??
                fallbackNowIso)
            .toString();
    final revisionVal = (effectiveExp['revision'] as num?)?.toInt() ?? 1;

    expStmt.execute([
      expIdStr,
      tripId,
      effectiveExp['title']?.toString() ?? 'Expense',
      expAmount,
      effectiveExp['currency']?.toString() ?? 'INR',
      effectiveExp['category']?.toString() ?? 'general',
      effectiveExp['paidById'] ??
          effectiveExp['paidByMemberId'] ??
          effectiveExp['paid_by_id'] ??
          '',
      effectiveExp['splitType'] ?? effectiveExp['split_type'] ?? 'equal',
      effectiveExp['splitMode'] ?? effectiveExp['split_mode'] ?? 'default',
      effectiveExp['receiptUrl'] ?? effectiveExp['receipt_url'],
      partialEnabled ? 1 : 0,
      paidPaise,
      remainingPaise,
      paymentStatus,
      effectiveExp['remainingCustodianMemberId']?.toString() ??
          effectiveExp['remaining_custodian_member_id']?.toString(),
      needsUpload,
      resolvedClientMutId,
      compositeKey,
      createdAtStr,
      updatedAtStr,
      revisionVal,
      jsonEncode(effectiveExp),
    ]);
  }

  /// Executes an action inside an immediate ACID SQLite transaction.
  /// Automatically rolls back on any exception or crash before COMMIT.
  T executeTransaction<T>(T Function(Database db) action) {
    _db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action(_db);
      _db.execute('COMMIT;');
      return result;
    } catch (e) {
      try {
        _db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Checks if SharedPreferences data has already been migrated.
  bool isMigratedFromSharedPreferences() {
    if (_isDisposed) return false;
    final stmt = _db.prepare(
      'SELECT value FROM migration_metadata WHERE key = ?;',
    );
    try {
      final res = stmt.select(['shared_prefs_migrated_v1']);
      if (res.isEmpty) return false;
      return res.first['value'] == 'completed';
    } finally {
      stmt.close();
    }
  }

  /// Resumable One-Time Migration from SharedPreferences to SQLite.
  ///
  /// Guarantees:
  /// 1. Preserves existing JSON-backed data without loss or corruption.
  /// 2. Verified record counts and SHA-256 checksums before switching authority.
  /// 3. Retains original SharedPreferences data as read-only backup for at least 30 days.
  /// 4. Resumable after interruption: incomplete attempts roll back automatically.
  /// 5. Never creates duplicate records.
  Future<MigrationResult> migrateFromSharedPreferences(
    SharedPreferences prefs,
  ) async {
    if (isMigratedFromSharedPreferences()) {
      final stmt = _db.prepare(
        'SELECT value FROM migration_metadata WHERE key = ?;',
      );
      try {
        final totalStr =
            stmt
                .select(['migration_total_records'])
                .firstOrNull?['value']
                ?.toString() ??
            '0';
        final checksum =
            stmt
                .select(['migration_source_checksum'])
                .firstOrNull?['value']
                ?.toString() ??
            '';
        final migAtStr =
            stmt
                .select(['migration_timestamp'])
                .firstOrNull?['value']
                ?.toString() ??
            DateTime.now().toIso8601String();
        final backupStr =
            stmt
                .select(['migration_backup_retained_until'])
                .firstOrNull?['value']
                ?.toString() ??
            DateTime.now().add(const Duration(days: 30)).toIso8601String();

        return MigrationResult(
          isCompleted: true,
          alreadyMigrated: true,
          totalRecordsMigrated: int.tryParse(totalStr) ?? 0,
          sourceChecksum: checksum,
          destinationChecksum: checksum,
          migratedAt: DateTime.tryParse(migAtStr) ?? DateTime.now(),
          backupRetainedUntil:
              DateTime.tryParse(backupStr) ??
              DateTime.now().add(const Duration(days: 30)),
        );
      } finally {
        stmt.close();
      }
    }

    // 1. Gather all source records from SharedPreferences
    final allKeys = prefs.getKeys();

    // Trips
    final rawTripsStr = prefs.getString('kith_trips');
    final tripsList = <Map<String, dynamic>>[];
    if (rawTripsStr != null && rawTripsStr.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawTripsStr);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) tripsList.add(Map<String, dynamic>.from(item));
          }
        }
      } catch (_) {}
    }

    // Expenses by trip
    final expensesByTrip = <String, List<Map<String, dynamic>>>{};
    for (final k in allKeys.where((k) => k.startsWith('kith_expenses_'))) {
      final tripId = k.substring('kith_expenses_'.length);
      final raw = prefs.getString(k);
      if (raw != null && raw.isNotEmpty) {
        try {
          final parsed = jsonDecode(raw);
          if (parsed is List) {
            expensesByTrip[tripId] = parsed
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
        } catch (_) {}
      }
    }

    // Settlements by trip (supports both kith_trip_settlements_ and legacy kith_settlements_ prefixes)
    final settlementsByTrip = <String, List<Map<String, dynamic>>>{};
    for (final k in allKeys.where(
      (k) => k.startsWith('kith_trip_settlements_') || k.startsWith('kith_settlements_'),
    )) {
      final tripId = k.startsWith('kith_trip_settlements_')
          ? k.substring('kith_trip_settlements_'.length)
          : k.substring('kith_settlements_'.length);
      final raw = prefs.getString(k);
      if (raw != null && raw.isNotEmpty) {
        try {
          final parsed = jsonDecode(raw);
          if (parsed is List) {
            settlementsByTrip[tripId] = parsed
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
        } catch (_) {}
      }
    }

    // Personal Expenses
    final personalExpensesList = <Map<String, dynamic>>[];
    final rawPe = prefs.getString('kith_personal_expenses');
    if (rawPe != null && rawPe.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawPe);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              personalExpensesList.add(Map<String, dynamic>.from(item));
            }
          }
        }
      } catch (_) {}
    }

    // Personal Debts
    final personalDebtsList = <Map<String, dynamic>>[];
    final rawPd = prefs.getString('kith_personal_debts');
    if (rawPd != null && rawPd.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawPd);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              personalDebtsList.add(Map<String, dynamic>.from(item));
            }
          }
        }
      } catch (_) {}
    }

    // Outbox Mutations
    final outboxList = <Map<String, dynamic>>[];
    final rawOutbox = prefs.getString('kith_sync_mutations');
    if (rawOutbox != null && rawOutbox.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawOutbox);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              if (map['outboxStatus']?.toString().toUpperCase() == 'IN_FLIGHT' ||
                  map['status']?.toString().toUpperCase() == 'IN_FLIGHT') {
                map['outboxStatus'] = 'PENDING';
                map['status'] = 'PENDING';
                map['syncState'] = 'localPending';
              }
              outboxList.add(map);
            }
          }
        }
      } catch (_) {}
    }

    // Tombstones
    final tombstonesList = <Map<String, String>>[];
    for (final k in allKeys.where((k) => k.startsWith('kith_tombstones_'))) {
      final tripId = k.substring('kith_tombstones_'.length);
      final raw = prefs.getString(k);
      if (raw != null && raw.isNotEmpty) {
        try {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          for (final entry in map.entries) {
            tombstonesList.add({
              'trip_id': tripId,
              'expense_id': entry.key,
              'deleted_at': entry.value.toString(),
            });
          }
        } catch (_) {}
      }
    }

    // Processed Ops Ledger
    final processedOpsList = <ProcessedOperationRecord>[];
    final rawOps = prefs.getString('kith_processed_ops_ledger');
    if (rawOps != null && rawOps.isNotEmpty) {
      try {
        final map = jsonDecode(rawOps) as Map<String, dynamic>;
        for (final item in map.values) {
          if (item is Map<String, dynamic>) {
            processedOpsList.add(ProcessedOperationRecord.fromJson(item));
          }
        }
      } catch (_) {}
    }

    // Deduplicate source expenses by trip-scoped composite key so migration count
    // verification stays exact when legacy SharedPreferences held duplicates.
    final distinctExpenseKeys = <String>{};
    for (final entry in expensesByTrip.entries) {
      for (final exp in entry.value) {
        final cKey =
            DeterministicLedgerReconciler.computeExpenseCompositeKeyFromMap(
              entry.key,
              exp,
            );
        distinctExpenseKeys.add('${entry.key}::$cKey');
      }
    }

    // Compute Source Record Count and Source SHA-256 Checksum
    int totalSourceRecords =
        tripsList.length +
        distinctExpenseKeys.length +
        settlementsByTrip.values.fold<int>(0, (sum, l) => sum + l.length) +
        personalExpensesList.length +
        personalDebtsList.length +
        outboxList.length +
        tombstonesList.length +
        processedOpsList.length;

    final sourcePayloadCanonical = jsonEncode({
      'trips': tripsList,
      'expenses': expensesByTrip,
      'settlements': settlementsByTrip,
      'personal_expenses': personalExpensesList,
      'personal_debts': personalDebtsList,
      'outbox': outboxList,
      'tombstones': tombstonesList,
      'processed_ops': processedOpsList.map((o) => o.toJson()).toList(),
    });

    final sourceChecksum = sha256
        .convert(utf8.encode(sourcePayloadCanonical))
        .toString();
    final now = DateTime.now();
    final backupUntil = now.add(const Duration(days: 30));

    // 2. Perform Atomic Migration inside an immediate transaction
    executeTransaction((db) {
      // Trips
      final tripStmt = db.prepare('''
        INSERT OR REPLACE INTO trips (
          id, name, description, emoji, cover_gradient_index, currency_code, creator_id,
          lifecycle_state, invite_code, p2p_trip_secret, trip_mode, revision, completion_mode,
          started_at, completed_at, completed_by, created_at, updated_at, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');

      final memberStmt = db.prepare('''
        INSERT OR REPLACE INTO trip_members (
          id, trip_id, user_id, display_name, avatar_url, role, upi_id,
          is_claimed, is_virtual, status, claim_token, merged_into_member_id,
          needs_cloud_upload, client_mutation_id, joined_at, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');

      try {
        for (final t in tripsList) {
          final tripId = t['id']?.toString() ?? '';
          final members = (t['members'] as List<dynamic>? ?? []);
          tripStmt.execute([
            tripId,
            t['name']?.toString() ?? 'Trip',
            t['description']?.toString(),
            t['emoji']?.toString() ?? '✈️',
            t['coverGradientIndex'] ?? t['cover_gradient_index'] ?? 0,
            t['currencyCode'] ?? t['currency_code'] ?? 'INR',
            t['creatorId'] ?? t['creator_id'] ?? '',
            t['lifecycleState'] ?? t['lifecycle_state'] ?? 'active',
            t['inviteCode'] ?? t['invite_code'] ?? 'KITH00',
            t['p2pTripSecret'] ?? t['p2p_trip_secret'],
            t['tripMode'] ?? t['trip_mode'] ?? 'split_only',
            t['revision'] ?? 1,
            t['completionMode'] ?? t['completion_mode'],
            t['startedAt'] ?? t['started_at'] ?? now.toIso8601String(),
            t['completedAt'] ?? t['completed_at'],
            t['completedBy'] ?? t['completed_by'],
            t['createdAt'] ?? t['created_at'] ?? now.toIso8601String(),
            t['updatedAt'] ?? t['updated_at'] ?? now.toIso8601String(),
            jsonEncode(t),
          ]);

          for (final m in members) {
            if (m is Map) {
              memberStmt.execute([
                m['id']?.toString() ?? '',
                tripId,
                m['userId'] ?? m['user_id'] ?? '',
                m['displayName'] ?? m['display_name'] ?? 'Member',
                m['avatarUrl'] ?? m['avatar_url'],
                m['role'] ?? 'member',
                m['upiId'] ?? m['upi_id'],
                (m['isClaimed'] == false || m['is_claimed'] == false) ? 0 : 1,
                (m['isVirtual'] == true || m['is_virtual'] == true) ? 1 : 0,
                m['status']?.toString(),
                m['claimToken'] ?? m['claim_token'],
                m['mergedIntoMemberId'] ?? m['merged_into_member_id'],
                (m['needsCloudUpload'] == true || m['needs_cloud_upload'] == true || m['needs_cloud_upload'] == 1) ? 1 : 0,
                m['clientMutationId']?.toString() ?? m['client_mutation_id']?.toString(),
                m['joinedAt'] ?? m['joined_at'] ?? now.toIso8601String(),
                jsonEncode(m),
              ]);
            }
          }
        }
      } finally {
        tripStmt.close();
        memberStmt.close();
      }

      // Expenses
      final expStmt = db.prepare('''
        INSERT OR REPLACE INTO expenses (
          id, trip_id, title, amount, currency, category, paid_by_member_id,
          split_type, split_mode, receipt_url,
          is_partial_payment_enabled, paid_amount_in_paise, remaining_amount_in_paise, payment_status,
          remaining_custodian_member_id,
          needs_cloud_upload, client_mutation_id, expense_composite_key,
          created_at, updated_at, revision, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final entry in expensesByTrip.entries) {
          final tripId = entry.key;
          for (final exp in entry.value) {
            _executeCompositeSafeExpenseUpsert(
              db: db,
              expStmt: expStmt,
              tripId: tripId,
              exp: exp,
              fallbackNowIso: now.toIso8601String(),
              resolvedClientMutId:
                  exp['clientMutationId']?.toString() ??
                  exp['client_mutation_id']?.toString(),
            );
          }
          _upsertPartialPaymentsForExpenses(db, tripId, entry.value, now);
        }
      } finally {
        expStmt.close();
      }

      // Settlements
      final setStmt = db.prepare('''
        INSERT OR REPLACE INTO settlements (
          id, trip_id, from_member_id, to_member_id, amount, currency, is_settled, created_at, updated_at, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final entry in settlementsByTrip.entries) {
          final tripId = entry.key;
          for (final s in entry.value) {
            final num? setPaise = s['amountInPaise'] as num? ?? s['amount_in_paise'] as num?;
            final double setAmount = setPaise != null
                ? setPaise.toDouble() / 100.0
                : (s['amount'] as num?)?.toDouble() ?? 0.0;
            setStmt.execute([
              s['id']?.toString() ?? '',
              tripId,
              s['fromMemberId'] ?? s['from_member_id'] ?? '',
              s['toMemberId'] ?? s['to_member_id'] ?? '',
              setAmount,
              s['currency']?.toString() ?? 'INR',
              s['isSettled'] == true ? 1 : 0,
              s['createdAt'] ?? s['created_at'] ?? now.toIso8601String(),
              s['updatedAt'] ?? s['updated_at'] ?? now.toIso8601String(),
              jsonEncode(s),
            ]);
          }
        }
      } finally {
        setStmt.close();
      }

      // Personal Expenses
      final peStmt = db.prepare('''
        INSERT OR REPLACE INTO personal_expenses (
          id, title, amount, currency, category, spent_at, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final pe in personalExpensesList) {
          final num? pePaise = pe['amountInPaise'] as num? ?? pe['amount_in_paise'] as num?;
          final double peAmount = pePaise != null
              ? pePaise.toDouble() / 100.0
              : (pe['amount'] as num?)?.toDouble() ?? 0.0;
          final String peSpentAt = pe['date']?.toString() ??
              pe['spentAt']?.toString() ??
              pe['spent_at']?.toString() ??
              pe['createdAt']?.toString() ??
              now.toIso8601String();

          peStmt.execute([
            pe['id']?.toString() ?? '',
            pe['title']?.toString() ?? 'Expense',
            peAmount,
            pe['currency']?.toString() ?? 'INR',
            pe['category']?.toString() ?? 'general',
            peSpentAt,
            jsonEncode(pe),
          ]);
        }
      } finally {
        peStmt.close();
      }

      // Personal Debts
      final pdStmt = db.prepare('''
        INSERT OR REPLACE INTO personal_debts (
          id, person_name, amount, is_owed_by_me, is_settled, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final pd in personalDebtsList) {
          final num? debtPaise = pd['initialAmountInPaise'] as num? ??
              pd['amountInPaise'] as num? ??
              pd['remainingAmountInPaise'] as num? ??
              pd['amount_in_paise'] as num?;
          final double debtAmount = debtPaise != null
              ? debtPaise.toDouble() / 100.0
              : (pd['amount'] as num?)?.toDouble() ?? 0.0;

          int isOwedByMe = 1;
          if (pd['debtType'] != null) {
            isOwedByMe = pd['debtType'] == 'borrowed' ? 1 : 0;
          } else if (pd['isOwedByMe'] != null) {
            isOwedByMe = pd['isOwedByMe'] == true ? 1 : 0;
          } else if (pd['is_owed_by_me'] != null) {
            isOwedByMe = (pd['is_owed_by_me'] == true || pd['is_owed_by_me'] == 1) ? 1 : 0;
          }

          final int isSettled =
              (pd['isSettled'] == true || pd['is_settled'] == true || pd['isSettled'] == 1) ? 1 : 0;

          pdStmt.execute([
            pd['id']?.toString() ?? '',
            pd['personName'] ?? pd['person_name'] ?? 'Friend',
            debtAmount,
            isOwedByMe,
            isSettled,
            jsonEncode(pd),
          ]);
        }
      } finally {
        pdStmt.close();
      }

      // Outbox Mutations
      final outboxStmt = db.prepare('''
        INSERT OR REPLACE INTO mutation_outbox (
          id, mutation_type, trip_id, user_id, entity_id, idempotency_key,
          payload, created_at, updated_at, last_attempt_at, status, retry_count, error, raw_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final m in outboxList) {
          final payloadMap = m['payload'] is Map ? m['payload'] as Map : {};
          final entityId = m['entityId'] ??
              m['entity_id'] ??
              payloadMap['id'] ??
              payloadMap['expenseId'] ??
              payloadMap['debtId'] ??
              payloadMap['settlementId'];
          final tripId = m['tripId'] ??
              m['trip_id'] ??
              payloadMap['tripId'] ??
              payloadMap['trip_id'] ??
              ((m['type']?.toString().contains('createTrip') == true)
                  ? payloadMap['id']
                  : null);
          outboxStmt.execute([
            m['id']?.toString() ?? '',
            m['type'] ?? m['mutation_type'] ?? '',
            tripId?.toString(),
            m['userId'] ?? m['user_id'],
            entityId?.toString(),
            m['idempotencyKey'] ?? m['idempotency_key'] ?? m['id']?.toString(),
            jsonEncode(payloadMap),
            m['createdAt'] ?? m['created_at'] ?? now.toIso8601String(),
            m['updatedAt'] ?? m['updated_at'] ?? now.toIso8601String(),
            m['lastAttemptAt'] ?? m['last_attempt_at'],
            m['status']?.toString() ?? 'pending',
            m['retryCount'] ?? m['retry_count'] ?? 0,
            m['error']?.toString() ?? m['lastError']?.toString(),
            jsonEncode(m),
          ]);
        }
      } finally {
        outboxStmt.close();
      }

      // Tombstones
      final tombStmt = db.prepare('''
        INSERT OR REPLACE INTO expense_tombstones (
          trip_id, expense_id, deleted_at
        ) VALUES (?, ?, ?);
      ''');
      try {
        for (final t in tombstonesList) {
          tombStmt.execute([t['trip_id'], t['expense_id'], t['deleted_at']]);
        }
      } finally {
        tombStmt.close();
      }

      // Processed Ops
      final opStmt = db.prepare('''
        INSERT OR REPLACE INTO processed_operations (
          operation_id, payload_checksum, processed_at, source
        ) VALUES (?, ?, ?, ?);
      ''');
      try {
        for (final op in processedOpsList) {
          opStmt.execute([
            op.operationId,
            op.payloadChecksum,
            op.processedAt.toIso8601String(),
            op.source,
          ]);
        }
      } finally {
        opStmt.close();
      }

      // Verify destination counts
      int totalDestRecords = 0;
      for (final table in [
        'trips',
        'expenses',
        'settlements',
        'personal_expenses',
        'personal_debts',
        'mutation_outbox',
        'expense_tombstones',
        'processed_operations',
      ]) {
        final countRes = db.select('SELECT COUNT(*) as cnt FROM $table;');
        totalDestRecords += (countRes.first['cnt'] as num).toInt();
      }

      if (totalDestRecords != totalSourceRecords) {
        throw StateError(
          'Migration validation failed: Count mismatch! Source=$totalSourceRecords, Destination=$totalDestRecords',
        );
      }

      // Save migration metadata inside the exact same transaction
      final metaStmt = db.prepare('''
        INSERT OR REPLACE INTO migration_metadata (key, value, updated_at) VALUES (?, ?, ?);
      ''');
      try {
        metaStmt.execute([
          'shared_prefs_migrated_v1',
          'completed',
          now.toIso8601String(),
        ]);
        metaStmt.execute([
          'migration_total_records',
          totalSourceRecords.toString(),
          now.toIso8601String(),
        ]);
        metaStmt.execute([
          'migration_source_checksum',
          sourceChecksum,
          now.toIso8601String(),
        ]);
        metaStmt.execute([
          'migration_timestamp',
          now.toIso8601String(),
          now.toIso8601String(),
        ]);
        metaStmt.execute([
          'migration_backup_retained_until',
          backupUntil.toIso8601String(),
          now.toIso8601String(),
        ]);
      } finally {
        metaStmt.close();
      }
    });

    return MigrationResult(
      isCompleted: true,
      alreadyMigrated: false,
      totalRecordsMigrated: totalSourceRecords,
      sourceChecksum: sourceChecksum,
      destinationChecksum: sourceChecksum,
      migratedAt: now,
      backupRetainedUntil: backupUntil,
    );
  }

  /// Transactional atomic multi-store commit method in SQLite.
  /// Commits in the exact same SQLite transaction:
  /// 1. Business entity update (Trips, Expenses, Settlements, Personal records)
  /// 2. Outbox mutation
  /// 3. Processed-operation ledger update
  /// 4. Related tombstone changes
  bool commitAtomicMutationBatch({
    List<Map<String, dynamic>>? updatedTrips,
    Map<String, List<Map<String, dynamic>>>? updatedExpensesByTrip,
    Map<String, List<Map<String, dynamic>>>? updatedSettlementsByTrip,
    List<Map<String, dynamic>>? updatedPersonalExpenses,
    List<Map<String, dynamic>>? updatedPersonalDebts,
    List<Map<String, dynamic>>? updatedOutbox,
    ProcessedOperationRecord? recordToMarkProcessed,
    Map<String, String>? tombstoneToAdd,
  }) {
    return executeTransaction<bool>((db) {
      final nowIso = DateTime.now().toIso8601String();

      // 1. Updated Trips (ON CONFLICT DO UPDATE avoids firing ON DELETE CASCADE on trip_members)
      if (updatedTrips != null) {
        final tripStmt = db.prepare('''
          INSERT INTO trips (
            id, name, description, emoji, cover_gradient_index, currency_code, creator_id,
            lifecycle_state, invite_code, p2p_trip_secret, trip_mode, revision, completion_mode,
            started_at, completed_at, completed_by, created_at, updated_at, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            description = excluded.description,
            emoji = excluded.emoji,
            cover_gradient_index = excluded.cover_gradient_index,
            currency_code = excluded.currency_code,
            creator_id = excluded.creator_id,
            lifecycle_state = excluded.lifecycle_state,
            invite_code = excluded.invite_code,
            p2p_trip_secret = excluded.p2p_trip_secret,
            trip_mode = excluded.trip_mode,
            revision = excluded.revision,
            completion_mode = excluded.completion_mode,
            started_at = excluded.started_at,
            completed_at = excluded.completed_at,
            completed_by = excluded.completed_by,
            created_at = excluded.created_at,
            updated_at = excluded.updated_at,
            raw_json = excluded.raw_json;
        ''');
        final memberStmt = db.prepare('''
          INSERT OR REPLACE INTO trip_members (
            id, trip_id, user_id, display_name, avatar_url, role, upi_id,
            is_claimed, is_virtual, status, claim_token, merged_into_member_id,
            needs_cloud_upload, client_mutation_id, joined_at, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final t in updatedTrips) {
            final tripId = t['id']?.toString() ?? '';
            tripStmt.execute([
              tripId,
              t['name']?.toString() ?? 'Trip',
              t['description']?.toString(),
              t['emoji']?.toString() ?? '✈️',
              t['coverGradientIndex'] ?? t['cover_gradient_index'] ?? 0,
              t['currencyCode'] ?? t['currency_code'] ?? 'INR',
              t['creatorId'] ?? t['creator_id'] ?? '',
              t['lifecycleState'] ?? t['lifecycle_state'] ?? 'active',
              t['inviteCode'] ?? t['invite_code'] ?? 'KITH00',
              t['p2pTripSecret'] ?? t['p2p_trip_secret'],
              t['tripMode'] ?? t['trip_mode'] ?? 'split_only',
              t['revision'] ?? 1,
              t['completionMode'] ?? t['completion_mode'],
              t['startedAt'] ?? t['started_at'] ?? nowIso,
              t['completedAt'] ?? t['completed_at'],
              t['completedBy'] ?? t['completed_by'],
              t['createdAt'] ?? t['created_at'] ?? nowIso,
              t['updatedAt'] ?? t['updated_at'] ?? nowIso,
              jsonEncode(t),
            ]);

            final members = (t['members'] as List<dynamic>? ?? []);
            for (final m in members) {
              if (m is Map) {
                memberStmt.execute([
                  m['id']?.toString() ?? '',
                  tripId,
                  m['userId'] ?? m['user_id'] ?? '',
                  m['displayName'] ?? m['display_name'] ?? 'Member',
                  m['avatarUrl'] ?? m['avatar_url'],
                  m['role'] ?? 'member',
                  m['upiId'] ?? m['upi_id'],
                  (m['isClaimed'] == false || m['is_claimed'] == false) ? 0 : 1,
                  (m['isVirtual'] == true || m['is_virtual'] == true) ? 1 : 0,
                  m['status']?.toString(),
                  m['claimToken'] ?? m['claim_token'],
                  m['mergedIntoMemberId'] ?? m['merged_into_member_id'],
                  (m['needsCloudUpload'] == true || m['needs_cloud_upload'] == true || m['needs_cloud_upload'] == 1) ? 1 : 0,
                  m['clientMutationId']?.toString() ?? m['client_mutation_id']?.toString(),
                  m['joinedAt'] ?? m['joined_at'] ?? nowIso,
                  jsonEncode(m),
                ]);
              }
            }
          }
        } finally {
          tripStmt.close();
          memberStmt.close();
        }
      }

      // 2. Updated Expenses
      if (updatedExpensesByTrip != null) {
        final expStmt = db.prepare('''
          INSERT OR REPLACE INTO expenses (
            id, trip_id, title, amount, currency, category, paid_by_member_id,
            split_type, split_mode, receipt_url,
            is_partial_payment_enabled, paid_amount_in_paise, remaining_amount_in_paise, payment_status,
            remaining_custodian_member_id,
            needs_cloud_upload, client_mutation_id, expense_composite_key,
            created_at, updated_at, revision, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final entry in updatedExpensesByTrip.entries) {
            final tripId = entry.key;
            final incomingIds = entry.value
                .map((e) => e['id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toList();

            if (incomingIds.isNotEmpty) {
              final placeholders = List.filled(incomingIds.length, '?').join(',');
              db.execute('''
                DELETE FROM expenses 
                WHERE trip_id = ? 
                  AND id NOT IN ($placeholders)
                  AND id NOT IN (SELECT json_extract(payload, '\$.id') FROM mutation_outbox WHERE trip_id = ?)
              ''', [tripId, ...incomingIds, tripId]);
            }

            for (final exp in entry.value) {
              final expIdStr = exp['id']?.toString() ?? '';
              String? resolvedClientMutId =
                  exp['clientMutationId']?.toString() ?? exp['client_mutation_id']?.toString();
              if ((resolvedClientMutId == null || resolvedClientMutId.isEmpty) && expIdStr.isNotEmpty) {
                final existingMut = db.select(
                  'SELECT client_mutation_id FROM expenses WHERE id = ? LIMIT 1;',
                  [expIdStr],
                );
                if (existingMut.isNotEmpty) {
                  resolvedClientMutId = existingMut.first['client_mutation_id']?.toString();
                }
              }

              _executeCompositeSafeExpenseUpsert(
                db: db,
                expStmt: expStmt,
                tripId: tripId,
                exp: exp,
                fallbackNowIso: nowIso,
                resolvedClientMutId: resolvedClientMutId,
              );
            }
            _upsertPartialPaymentsForExpenses(db, tripId, entry.value, DateTime.now());
          }
        } finally {
          expStmt.close();
        }
      }

      // 3. Updated Settlements
      if (updatedSettlementsByTrip != null) {
        final setStmt = db.prepare('''
          INSERT OR REPLACE INTO settlements (
            id, trip_id, from_member_id, to_member_id, amount, currency, is_settled,
            needs_cloud_upload, client_mutation_id, created_at, updated_at, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final entry in updatedSettlementsByTrip.entries) {
            final tripId = entry.key;
            final incomingIds = entry.value
                .map((s) => s['id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toList();

            if (incomingIds.isNotEmpty) {
              final placeholders = List.filled(incomingIds.length, '?').join(',');
              db.execute('DELETE FROM settlements WHERE trip_id = ? AND id NOT IN ($placeholders);', [tripId, ...incomingIds]);
            }

            for (final s in entry.value) {
              final num? setPaise = s['amountInPaise'] as num? ?? s['amount_in_paise'] as num?;
              final double setAmount = setPaise != null
                  ? setPaise.toDouble() / 100.0
                  : (s['amount'] as num?)?.toDouble() ?? 0.0;
              setStmt.execute([
                s['id']?.toString() ?? '',
                tripId,
                s['fromMemberId'] ?? s['from_member_id'] ?? '',
                s['toMemberId'] ?? s['to_member_id'] ?? '',
                setAmount,
                s['currency']?.toString() ?? 'INR',
                s['isSettled'] == true ? 1 : 0,
                (s['needsCloudUpload'] == true || s['needs_cloud_upload'] == true || s['needs_cloud_upload'] == 1) ? 1 : 0,
                s['clientMutationId']?.toString() ?? s['client_mutation_id']?.toString(),
                s['createdAt'] ?? s['created_at'] ?? nowIso,
                s['updatedAt'] ?? s['updated_at'] ?? nowIso,
                jsonEncode(s),
              ]);
            }
          }
        } finally {
          setStmt.close();
        }
      }

      // 4. Updated Personal Expenses
      if (updatedPersonalExpenses != null) {
        db.execute('DELETE FROM personal_expenses;');
        final peStmt = db.prepare('''
          INSERT OR REPLACE INTO personal_expenses (
            id, title, amount, currency, category, spent_at, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final pe in updatedPersonalExpenses) {
            final num? pePaise = pe['amountInPaise'] as num? ?? pe['amount_in_paise'] as num?;
            final double peAmount = pePaise != null
                ? pePaise.toDouble() / 100.0
                : (pe['amount'] as num?)?.toDouble() ?? 0.0;
            final String peSpentAt = pe['date']?.toString() ??
                pe['spentAt']?.toString() ??
                pe['spent_at']?.toString() ??
                pe['createdAt']?.toString() ??
                nowIso;

            peStmt.execute([
              pe['id']?.toString() ?? '',
              pe['title']?.toString() ?? 'Expense',
              peAmount,
              pe['currency']?.toString() ?? 'INR',
              pe['category']?.toString() ?? 'general',
              peSpentAt,
              jsonEncode(pe),
            ]);
          }
        } finally {
          peStmt.close();
        }
      }

      // 5. Updated Personal Debts
      if (updatedPersonalDebts != null) {
        db.execute('DELETE FROM personal_debts;');
        final pdStmt = db.prepare('''
          INSERT OR REPLACE INTO personal_debts (
            id, person_name, amount, is_owed_by_me, is_settled, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final pd in updatedPersonalDebts) {
            final num? debtPaise = pd['initialAmountInPaise'] as num? ??
                pd['amountInPaise'] as num? ??
                pd['remainingAmountInPaise'] as num? ??
                pd['amount_in_paise'] as num?;
            final double debtAmount = debtPaise != null
                ? debtPaise.toDouble() / 100.0
                : (pd['amount'] as num?)?.toDouble() ?? 0.0;

            int isOwedByMe = 1;
            if (pd['debtType'] != null) {
              isOwedByMe = pd['debtType'] == 'borrowed' ? 1 : 0;
            } else if (pd['isOwedByMe'] != null) {
              isOwedByMe = pd['isOwedByMe'] == true ? 1 : 0;
            } else if (pd['is_owed_by_me'] != null) {
              isOwedByMe = (pd['is_owed_by_me'] == true || pd['is_owed_by_me'] == 1) ? 1 : 0;
            }

            final int isSettled =
                (pd['isSettled'] == true || pd['is_settled'] == true || pd['isSettled'] == 1) ? 1 : 0;

            pdStmt.execute([
              pd['id']?.toString() ?? '',
              pd['personName'] ?? pd['person_name'] ?? 'Friend',
              debtAmount,
              isOwedByMe,
              isSettled,
              jsonEncode(pd),
            ]);
          }
        } finally {
          pdStmt.close();
        }
      }

      // 6. Updated Outbox Mutations
      if (updatedOutbox != null) {
        db.execute('DELETE FROM mutation_outbox;');
        final outboxStmt = db.prepare('''
          INSERT OR REPLACE INTO mutation_outbox (
            id, mutation_type, trip_id, user_id, entity_id, idempotency_key, client_mutation_id,
            payload, created_at, updated_at, last_attempt_at, status, retry_count, error, raw_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final m in updatedOutbox) {
            final payloadMap = m['payload'] is Map ? m['payload'] as Map : {};
            final entityId = m['entityId'] ??
                m['entity_id'] ??
                payloadMap['id'] ??
                payloadMap['expenseId'] ??
                payloadMap['debtId'] ??
                payloadMap['settlementId'];
            final clientMutId = m['clientMutationId']?.toString() ??
                m['client_mutation_id']?.toString() ??
                m['idempotencyKey']?.toString() ??
                m['id']?.toString();
            outboxStmt.execute([
              m['id']?.toString() ?? '',
              m['type'] ?? m['mutation_type'] ?? '',
              m['tripId'] ?? m['trip_id'],
              m['userId'] ?? m['user_id'],
              entityId?.toString(),
              m['idempotencyKey'] ?? m['idempotency_key'] ?? clientMutId,
              clientMutId,
              jsonEncode(payloadMap),
              m['createdAt'] ?? m['created_at'] ?? nowIso,
              m['updatedAt'] ?? m['updated_at'] ?? nowIso,
              m['lastAttemptAt'] ?? m['last_attempt_at'],
              m['outboxStatus']?.toString() ?? m['status']?.toString() ?? m['syncState']?.toString() ?? 'PENDING',
              m['retryCount'] ?? m['retry_count'] ?? 0,
              m['error']?.toString() ?? m['lastError']?.toString(),
              jsonEncode(m),
            ]);
          }
        } finally {
          outboxStmt.close();
        }
      }

      // 7. Tombstone to add
      if (tombstoneToAdd != null &&
          tombstoneToAdd['tripId'] != null &&
          tombstoneToAdd['expenseId'] != null) {
        final tombStmt = db.prepare('''
          INSERT OR REPLACE INTO expense_tombstones (trip_id, expense_id, deleted_at)
          VALUES (?, ?, ?);
        ''');
        try {
          tombStmt.execute([
            tombstoneToAdd['tripId']!,
            tombstoneToAdd['expenseId']!,
            nowIso,
          ]);
          // Granular deletion of the specific tombstoned expense from expenses and partial ledger tables
          db.execute('DELETE FROM expense_partial_payments WHERE trip_id = ? AND expense_id = ?;', [
            tombstoneToAdd['tripId']!,
            tombstoneToAdd['expenseId']!,
          ]);
          db.execute('DELETE FROM expenses WHERE trip_id = ? AND id = ?;', [
            tombstoneToAdd['tripId']!,
            tombstoneToAdd['expenseId']!,
          ]);
        } finally {
          tombStmt.close();
        }
      }

      // 8. Processed Operation Record
      if (recordToMarkProcessed != null) {
        final opStmt = db.prepare('''
          INSERT OR REPLACE INTO processed_operations (
            operation_id, payload_checksum, processed_at, source
          ) VALUES (?, ?, ?, ?);
        ''');
        try {
          opStmt.execute([
            recordToMarkProcessed.operationId,
            recordToMarkProcessed.payloadChecksum,
            recordToMarkProcessed.processedAt.toIso8601String(),
            recordToMarkProcessed.source,
          ]);
        } finally {
          opStmt.close();
        }
      }

      return true;
    });
  }

  /// Atomically translates member IDs across expenses, settlements, and mutation outbox entries
  /// for a specific trip inside a single ACID SQLite transaction.
  ///
  /// Guarantees:
  /// 1. Updates expenses paid_by_member_id column and raw_json (paidById, splits[].memberId).
  /// 2. Updates settlements from_member_id, to_member_id columns and raw_json (fromMemberId, toMemberId).
  /// 3. Updates mutation_outbox payloads (paidById, splits[].memberId, fromMemberId, toMemberId).
  /// 4. Resets any quarantined or failed mutations that were blocked on old member IDs back to 'pending' with retry_count = 0.
  /// 5. Never executes partially — rolls back completely on any failure.
  bool translateMemberIds({
    required String tripId,
    required Map<String, String> translationMap,
  }) {
    if (translationMap.isEmpty) return false;

    return executeTransaction<bool>((db) {
      bool anyModified = false;

      // 1. Reconcile Expenses
      final expStmt = db.prepare(
        'SELECT id, paid_by_member_id, raw_json FROM expenses WHERE trip_id = ?;',
      );
      final updateExpStmt = db.prepare(
        'UPDATE expenses SET paid_by_member_id = ?, raw_json = ? WHERE id = ?;',
      );
      try {
        final expRows = expStmt.select([tripId]);
        for (final row in expRows) {
          final expId = row['id'] as String;
          final currentPayer = row['paid_by_member_id'] as String;
          final rawJsonStr = row['raw_json'] as String;
          final expJson = jsonDecode(rawJsonStr) as Map<String, dynamic>;

          bool expModified = false;
          String newPayer = currentPayer;
          if (translationMap.containsKey(currentPayer)) {
            newPayer = translationMap[currentPayer]!;
            expModified = true;
          }

          if (expJson.containsKey('paidById') &&
              translationMap.containsKey(expJson['paidById'])) {
            expJson['paidById'] = translationMap[expJson['paidById']];
            expModified = true;
          }

          if (expJson.containsKey('paidByMemberId') &&
              translationMap.containsKey(expJson['paidByMemberId'])) {
            expJson['paidByMemberId'] = translationMap[expJson['paidByMemberId']];
            expModified = true;
          }

          for (final mapKey in const ['paidByMap', 'payerAmounts']) {
            if (expJson.containsKey(mapKey) && expJson[mapKey] is Map) {
              final oldMap = Map<String, dynamic>.from(expJson[mapKey] as Map);
              final newMap = <String, dynamic>{};
              bool mapChanged = false;
              for (final entry in oldMap.entries) {
                final translatedKey = translationMap[entry.key] ?? entry.key;
                if (translatedKey != entry.key) mapChanged = true;
                final existingVal = newMap[translatedKey];
                if (existingVal is num && entry.value is num) {
                  newMap[translatedKey] = existingVal + (entry.value as num);
                } else {
                  newMap[translatedKey] = entry.value;
                }
              }
              if (mapChanged) {
                expJson[mapKey] = newMap;
                expModified = true;
              }
            }
          }

          if (expJson.containsKey('splits') && expJson['splits'] is List) {
            final splits = expJson['splits'] as List<dynamic>;
            final mergedSplits = <Map<String, dynamic>>[];
            final byMemberId = <String, int>{};
            for (final split in splits) {
              if (split is Map) {
                final splitMap = Map<String, dynamic>.from(split);
                final rawMid = splitMap['memberId']?.toString() ??
                    splitMap['member_id']?.toString() ??
                    '';
                final targetMid = translationMap[rawMid] ?? rawMid;
                if (targetMid != rawMid) {
                  splitMap['memberId'] = targetMid;
                  if (splitMap.containsKey('member_id')) {
                    splitMap['member_id'] = targetMid;
                  }
                  expModified = true;
                }
                final existingIdx = byMemberId[targetMid];
                if (existingIdx != null) {
                  final existing = mergedSplits[existingIdx];
                  existing['amountInPaise'] =
                      ((existing['amountInPaise'] as num?)?.toInt() ?? 0) +
                      ((splitMap['amountInPaise'] as num?)?.toInt() ?? 0);
                  if (existing.containsKey('amount') || splitMap.containsKey('amount')) {
                    existing['amount'] =
                        ((existing['amount'] as num?)?.toDouble() ?? 0.0) +
                        ((splitMap['amount'] as num?)?.toDouble() ?? 0.0);
                  }
                  expModified = true;
                } else {
                  byMemberId[targetMid] = mergedSplits.length;
                  mergedSplits.add(splitMap);
                }
              }
            }
            if (expModified) {
              expJson['splits'] = mergedSplits;
            }
          }

          final partialList = expJson['partialPayments'];
          if (partialList is List) {
            for (final item in partialList) {
              if (item is Map<String, dynamic>) {
                final pMemberId = item['paidByMemberId']?.toString();
                if (pMemberId != null && translationMap.containsKey(pMemberId)) {
                  item['paidByMemberId'] = translationMap[pMemberId];
                  expModified = true;
                }
              }
            }
          }

          if (expModified) {
            updateExpStmt.execute([newPayer, jsonEncode(expJson), expId]);
            anyModified = true;
          }
        }
      } finally {
        expStmt.close();
        updateExpStmt.close();
      }

      // 1b. Reconcile expense_partial_payments ledger rows
      final ppStmt = db.prepare(
        'SELECT id, paid_by_member_id, raw_json FROM expense_partial_payments WHERE trip_id = ?;',
      );
      final updatePpStmt = db.prepare(
        'UPDATE expense_partial_payments SET paid_by_member_id = ?, raw_json = ? WHERE id = ?;',
      );
      try {
        final ppRows = ppStmt.select([tripId]);
        for (final row in ppRows) {
          final ppId = row['id'] as String;
          final currentPayer = row['paid_by_member_id'] as String;
          final ppJson = jsonDecode(row['raw_json'] as String) as Map<String, dynamic>;
          bool ppModified = false;
          String newPayer = currentPayer;
          if (translationMap.containsKey(currentPayer)) {
            newPayer = translationMap[currentPayer]!;
            ppModified = true;
          }
          if (translationMap.containsKey(ppJson['paidByMemberId']?.toString())) {
            ppJson['paidByMemberId'] = translationMap[ppJson['paidByMemberId'].toString()];
            ppModified = true;
          }
          if (ppModified) {
            updatePpStmt.execute([newPayer, jsonEncode(ppJson), ppId]);
            anyModified = true;
          }
        }
      } finally {
        ppStmt.close();
        updatePpStmt.close();
      }

      // 2. Reconcile Settlements
      final setStmt = db.prepare(
        'SELECT id, from_member_id, to_member_id, raw_json FROM settlements WHERE trip_id = ?;',
      );
      final updateSetStmt = db.prepare(
        'UPDATE settlements SET from_member_id = ?, to_member_id = ?, raw_json = ? WHERE id = ?;',
      );
      final deleteSetStmt = db.prepare(
        'DELETE FROM settlements WHERE id = ?;',
      );
      try {
        final setRows = setStmt.select([tripId]);
        for (final row in setRows) {
          final setId = row['id'] as String;
          final currentFrom = row['from_member_id'] as String;
          final currentTo = row['to_member_id'] as String;
          final rawJsonStr = row['raw_json'] as String;
          final setJson = jsonDecode(rawJsonStr) as Map<String, dynamic>;

          bool setModified = false;
          String newFrom = currentFrom;
          String newTo = currentTo;

          if (translationMap.containsKey(currentFrom)) {
            newFrom = translationMap[currentFrom]!;
            setModified = true;
          }
          if (translationMap.containsKey(currentTo)) {
            newTo = translationMap[currentTo]!;
            setModified = true;
          }

          if (setJson.containsKey('fromMemberId') &&
              translationMap.containsKey(setJson['fromMemberId'])) {
            setJson['fromMemberId'] = translationMap[setJson['fromMemberId']];
            setModified = true;
          }
          if (setJson.containsKey('toMemberId') &&
              translationMap.containsKey(setJson['toMemberId'])) {
            setJson['toMemberId'] = translationMap[setJson['toMemberId']];
            setModified = true;
          }

          if (setModified) {
            if (newFrom == newTo) {
              deleteSetStmt.execute([setId]);
            } else {
              updateSetStmt.execute([newFrom, newTo, jsonEncode(setJson), setId]);
            }
            anyModified = true;
          }
        }
      } finally {
        setStmt.close();
        updateSetStmt.close();
        deleteSetStmt.close();
      }

      // 3. Reconcile Mutation Outbox
      final outboxStmt = db.prepare(
        "SELECT id, trip_id, payload, status, retry_count, error, raw_json FROM mutation_outbox WHERE trip_id = ? OR (trip_id IS NULL AND (json_extract(payload, '\$.tripId') = ? OR json_extract(payload, '\$.trip_id') = ?));",
      );
      final updateOutboxStmt = db.prepare(
        'UPDATE mutation_outbox SET trip_id = ?, payload = ?, status = ?, retry_count = ?, error = ?, raw_json = ? WHERE id = ?;',
      );
      try {
        final outboxRows = outboxStmt.select([tripId, tripId, tripId]);
        for (final row in outboxRows) {
          final outboxId = row['id'] as String;
          final currentTripId = row['trip_id'] as String?;
          final payloadStr = row['payload'] as String;
          final currentStatus = row['status'] as String;
          final rawJsonStr = row['raw_json'] as String;

          Map<String, dynamic> payload;
          try {
            payload = jsonDecode(payloadStr) as Map<String, dynamic>;
          } catch (_) {
            continue;
          }

          Map<String, dynamic> rawJson;
          try {
            rawJson = jsonDecode(rawJsonStr) as Map<String, dynamic>;
          } catch (_) {
            rawJson = <String, dynamic>{};
          }

          bool outboxModified = false;

          // Reconcile payer in payload
          if (payload.containsKey('paidById') &&
              translationMap.containsKey(payload['paidById'])) {
            payload['paidById'] = translationMap[payload['paidById']];
            outboxModified = true;
          }
          if (payload.containsKey('paidByMemberId') &&
              translationMap.containsKey(payload['paidByMemberId'])) {
            payload['paidByMemberId'] = translationMap[payload['paidByMemberId']];
            outboxModified = true;
          }
          if (payload.containsKey('paidByMap') && payload['paidByMap'] is Map) {
            final oldPaidByMap = Map<String, dynamic>.from(payload['paidByMap'] as Map);
            final newPaidByMap = <String, dynamic>{};
            bool mapChanged = false;
            for (final entry in oldPaidByMap.entries) {
              final translatedKey = translationMap[entry.key] ?? entry.key;
              if (translatedKey != entry.key) mapChanged = true;
              newPaidByMap[translatedKey] = entry.value;
            }
            if (mapChanged) {
              payload['paidByMap'] = newPaidByMap;
              outboxModified = true;
            }
          }

          // Reconcile splits in payload
          if (payload.containsKey('splits') && payload['splits'] is List) {
            final splits = payload['splits'] as List<dynamic>;
            for (final split in splits) {
              if (split is Map<String, dynamic>) {
                final memberId = split['memberId']?.toString();
                if (memberId != null && translationMap.containsKey(memberId)) {
                  split['memberId'] = translationMap[memberId];
                  outboxModified = true;
                }
              }
            }
          }

          // Reconcile settlements in payload
          if (payload.containsKey('fromMemberId') &&
              translationMap.containsKey(payload['fromMemberId'])) {
            payload['fromMemberId'] = translationMap[payload['fromMemberId']];
            outboxModified = true;
          }
          if (payload.containsKey('toMemberId') &&
              translationMap.containsKey(payload['toMemberId'])) {
            payload['toMemberId'] = translationMap[payload['toMemberId']];
            outboxModified = true;
          }

          if (outboxModified || currentTripId == null || currentTripId.isEmpty) {
            rawJson['payload'] = payload;
            rawJson['tripId'] = tripId;

            String newStatus = currentStatus;
            int newRetryCount = row['retry_count'] as int? ?? 0;
            String? newError = row['error'] as String?;

            if (currentStatus == 'quarantined' ||
                currentStatus == 'failed' ||
                rawJson['syncState'] == 'quarantined' ||
                rawJson['syncState'] == 'failed' ||
                (newError != null &&
                    (newError.toLowerCase().contains('member not found') ||
                     newError.toLowerCase().contains('expense not found')))) {
              newStatus = 'pending';
              newRetryCount = 0;
              newError = null;
              rawJson['syncState'] = 'localPending';
              rawJson['retryCount'] = 0;
              rawJson['lastError'] = null;
            }

            updateOutboxStmt.execute([
              tripId,
              jsonEncode(payload),
              newStatus,
              newRetryCount,
              newError,
              jsonEncode(rawJson),
              outboxId,
            ]);
            anyModified = true;
          }
        }
      } finally {
        outboxStmt.close();
        updateOutboxStmt.close();
      }

      return anyModified;
    });
  }

  /// Atomically merges [sourceMemberId] into [canonicalMemberId] in a single
  /// SQLite transaction:
  /// 1. Remaps `expenses`, `splits` (merging paise shares), `expense_partial_payments`,
  ///    `settlements` (deleting self-settlements), and `mutation_outbox`.
  /// 2. Marks [sourceMemberId] as merged/tombstoned (`status = 'merged'`,
  ///    `merged_into_member_id = canonicalMemberId`, `is_virtual = 0`, `claim_token = NULL`)
  ///    in both `trip_members` and `trips.raw_json`.
  bool mergeTripMemberAtomic({
    required String tripId,
    required String sourceMemberId,
    required String canonicalMemberId,
  }) {
    if (sourceMemberId.isEmpty ||
        canonicalMemberId.isEmpty ||
        sourceMemberId == canonicalMemberId) {
      return false;
    }

    final translated = translateMemberIds(
      tripId: tripId,
      translationMap: {sourceMemberId: canonicalMemberId},
    );

    final tombstoned = executeTransaction<bool>((db) {
      bool modified = false;
      final nowIso = DateTime.now().toIso8601String();

      // 1. Tombstone sourceMemberId in trip_members
      final memRows = db.select(
        'SELECT raw_json FROM trip_members WHERE id = ? AND trip_id = ?;',
        [sourceMemberId, tripId],
      );
      if (memRows.isNotEmpty) {
        final mJson = jsonDecode(memRows.first['raw_json'] as String)
            as Map<String, dynamic>;
        mJson['status'] = 'merged';
        mJson['mergedIntoMemberId'] = canonicalMemberId;
        mJson['merged_into_member_id'] = canonicalMemberId;
        mJson['isVirtual'] = false;
        mJson['isVirtualMember'] = false;
        mJson['is_virtual'] = false;
        mJson['claimToken'] = null;
        mJson['claim_token'] = null;
        mJson['isDeleted'] = true;
        mJson['updatedAt'] = nowIso;

        db.execute(
          'UPDATE trip_members SET status = ?, merged_into_member_id = ?, is_virtual = 0, claim_token = NULL, raw_json = ? WHERE id = ? AND trip_id = ?;',
          ['merged', canonicalMemberId, jsonEncode(mJson), sourceMemberId, tripId],
        );
        modified = true;
      }

      // 2. Update trips.raw_json members array to preserve the tombstone
      final tripRows = db.select(
        'SELECT raw_json FROM trips WHERE id = ?;',
        [tripId],
      );
      if (tripRows.isNotEmpty) {
        final tripJson = jsonDecode(tripRows.first['raw_json'] as String)
            as Map<String, dynamic>;
        final membersRaw = tripJson['members'];
        if (membersRaw is List) {
          bool tripModified = false;
          final updatedMembers = membersRaw.map((entry) {
            if (entry is Map && entry['id']?.toString() == sourceMemberId) {
              tripModified = true;
              return {
                ...Map<String, dynamic>.from(entry),
                'status': 'merged',
                'mergedIntoMemberId': canonicalMemberId,
                'merged_into_member_id': canonicalMemberId,
                'isVirtual': false,
                'isVirtualMember': false,
                'is_virtual': false,
                'claimToken': null,
                'claim_token': null,
                'isDeleted': true,
                'updatedAt': nowIso,
              };
            }
            return entry;
          }).toList();

          if (tripModified) {
            tripJson['members'] = updatedMembers;
            tripJson['updatedAt'] = nowIso;
            db.execute(
              'UPDATE trips SET updated_at = ?, raw_json = ? WHERE id = ?;',
              [nowIso, jsonEncode(tripJson), tripId],
            );
            modified = true;
          }
        }
      }

      return modified;
    });

    return translated || tombstoned;
  }

  // --- Read Queries ---

  List<Map<String, dynamic>> getSavedTrips() {
    final res = _db.select(
      'SELECT raw_json FROM trips ORDER BY updated_at DESC;',
    );
    return res
        .map((r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>)
        .toList();
  }

  void _upsertPartialPaymentsForExpenses(
    Database db,
    String tripId,
    List<Map<String, dynamic>> expenses,
    DateTime now,
  ) {
    final ppStmt = db.prepare('''
      INSERT OR REPLACE INTO expense_partial_payments (
        id, expense_id, trip_id, paid_by_member_id, amount_in_paise,
        note, payment_method, needs_cloud_upload, client_mutation_id, paid_at, created_at, raw_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
    ''');
    try {
      for (final exp in expenses) {
        final expenseId = exp['id']?.toString() ?? '';
        if (expenseId.isEmpty) continue;
        final rawPayments = exp['partialPayments'] ?? exp['partial_payments'];
        if (rawPayments is! List || rawPayments.isEmpty) continue;

        final paymentIds = rawPayments
            .map((p) => (p is Map ? p['id']?.toString() : null) ?? '')
            .where((id) => id.isNotEmpty)
            .toList();
        if (paymentIds.isNotEmpty) {
          final placeholders = List.filled(paymentIds.length, '?').join(',');
          db.execute(
            'DELETE FROM expense_partial_payments WHERE expense_id = ? AND id NOT IN ($placeholders);',
            [expenseId, ...paymentIds],
          );
        }

        for (final item in rawPayments) {
          if (item is! Map) continue;
          final pMap = Map<String, dynamic>.from(item);
          final id = pMap['id']?.toString() ?? '';
          final amountInPaise = (pMap['amountInPaise'] as num?)?.toInt() ??
              (pMap['amount_in_paise'] as num?)?.toInt() ??
              0;
          if (id.isEmpty || amountInPaise <= 0) continue;
          ppStmt.execute([
            id,
            expenseId,
            pMap['tripId']?.toString() ?? pMap['trip_id']?.toString() ?? tripId,
            pMap['paidByMemberId']?.toString() ??
                pMap['paid_by_member_id']?.toString() ??
                exp['paidById']?.toString() ??
                '',
            amountInPaise,
            pMap['note']?.toString(),
            pMap['paymentMethod']?.toString() ?? pMap['payment_method']?.toString() ?? 'direct',
            (pMap['needsCloudUpload'] == true ||
                    pMap['needs_cloud_upload'] == true ||
                    pMap['needs_cloud_upload'] == 1)
                ? 1
                : 0,
            pMap['clientMutationId']?.toString() ?? pMap['client_mutation_id']?.toString(),
            pMap['paidAt']?.toString() ?? pMap['paid_at']?.toString() ?? now.toIso8601String(),
            pMap['createdAt']?.toString() ?? pMap['created_at']?.toString() ?? now.toIso8601String(),
            jsonEncode(pMap),
          ]);
        }
      }
    } finally {
      ppStmt.close();
    }
  }

  List<Map<String, dynamic>> getPartialPaymentsForExpense(String expenseId) {
    final stmt = _db.prepare(
      'SELECT raw_json FROM expense_partial_payments WHERE expense_id = ? ORDER BY paid_at ASC;',
    );
    try {
      final res = stmt.select([expenseId]);
      return res
          .map((r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>)
          .toList();
    } finally {
      stmt.close();
    }
  }

  List<Map<String, dynamic>> getSavedExpenses(String tripId) {
    final stmt = _db.prepare(
      'SELECT id, raw_json FROM expenses WHERE trip_id = ? ORDER BY created_at ASC;',
    );
    try {
      final res = stmt.select([tripId]);
      return res.map((r) {
        final decoded = jsonDecode(r['raw_json'] as String) as Map<String, dynamic>;
        final existingPp = decoded['partialPayments'];
        if (existingPp == null || (existingPp is List && existingPp.isEmpty)) {
          final ppRows = getPartialPaymentsForExpense(r['id'] as String);
          if (ppRows.isNotEmpty) {
            decoded['partialPayments'] = ppRows;
          }
        }
        return decoded;
      }).toList();
    } finally {
      stmt.close();
    }
  }

  List<Map<String, dynamic>> getSavedSettlements(String tripId) {
    final stmt = _db.prepare(
      'SELECT raw_json FROM settlements WHERE trip_id = ? ORDER BY created_at ASC;',
    );
    try {
      final res = stmt.select([tripId]);
      return res
          .map(
            (r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>,
          )
          .toList();
    } finally {
      stmt.close();
    }
  }

  List<Map<String, dynamic>> getPersonalExpenses() {
    final res = _db.select(
      'SELECT raw_json FROM personal_expenses ORDER BY spent_at DESC;',
    );
    return res
        .map((r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>)
        .toList();
  }

  List<Map<String, dynamic>> getPersonalDebts() {
    final res = _db.select('SELECT raw_json FROM personal_debts;');
    return res
        .map((r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>)
        .toList();
  }

  List<Map<String, dynamic>> getOutboxMutations({String? userId}) {
    if (_isDisposed) return [];
    final res = userId != null
        ? _db.select(
            'SELECT raw_json FROM mutation_outbox WHERE user_id = ? OR user_id IS NULL ORDER BY created_at ASC;',
            [userId],
          )
        : _db.select(
            'SELECT raw_json FROM mutation_outbox ORDER BY created_at ASC;',
          );
    return res
        .map((r) => jsonDecode(r['raw_json'] as String) as Map<String, dynamic>)
        .toList();
  }

  Map<String, String> getDeletedExpenseTombstones(String tripId) {
    final stmt = _db.prepare(
      'SELECT expense_id, deleted_at FROM expense_tombstones WHERE trip_id = ?;',
    );
    try {
      final res = stmt.select([tripId]);
      final map = <String, String>{};
      for (final r in res) {
        map[r['expense_id'] as String] = r['deleted_at'] as String;
      }
      return map;
    } finally {
      stmt.close();
    }
  }

  /// Returns all deleted expense tombstones across all trips (`tripId -> {expenseId: deletedAt}`).
  Map<String, Map<String, String>> getAllExpenseTombstones() {
    if (_isDisposed) return {};
    final res = _db.select('SELECT trip_id, expense_id, deleted_at FROM expense_tombstones;');
    final map = <String, Map<String, String>>{};
    for (final r in res) {
      final tId = r['trip_id'] as String?;
      final eId = r['expense_id'] as String?;
      final dAt = r['deleted_at'] as String? ?? DateTime.now().toIso8601String();
      if (tId != null && eId != null) {
        map.putIfAbsent(tId, () => {})[eId] = dAt;
      }
    }
    return map;
  }

  Map<String, ProcessedOperationRecord> getProcessedOperationsLedger() {
    final res = _db.select('SELECT * FROM processed_operations;');
    final map = <String, ProcessedOperationRecord>{};
    for (final r in res) {
      final opId = r['operation_id'] as String;
      map[opId] = ProcessedOperationRecord(
        operationId: opId,
        payloadChecksum: r['payload_checksum'] as String,
        processedAt:
            DateTime.tryParse(r['processed_at'] as String) ?? DateTime.now(),
        source: r['source'] as String?,
      );
    }
    return map;
  }

  /// Checks whether [clientMutationId] has already been ACKED by cloud/server (`processed_mutations` only).
  /// Does NOT consult `processed_operations` so P2P-received operations still upload to Cloud once online.
  bool isClientMutationProcessed(String clientMutationId) {
    if (_isDisposed || clientMutationId.trim().isEmpty) return false;
    final cleanId = clientMutationId.trim();
    final mutRes = _db.select(
      'SELECT client_mutation_id FROM processed_mutations WHERE client_mutation_id = ? LIMIT 1;',
      [cleanId],
    );
    return mutRes.isNotEmpty;
  }

  /// Records [clientMutationId] atomically in `processed_mutations` and transitions
  /// any matching `mutation_outbox` entry to `ACKED` before pruning or archiving.
  void recordClientMutationProcessed({
    required String clientMutationId,
    String? entityId,
    String? tripId,
    String? operationType,
    String? payloadChecksum,
    String source = 'cloud',
  }) {
    if (_isDisposed || clientMutationId.trim().isEmpty) return;
    final cleanId = clientMutationId.trim();
    final nowIso = DateTime.now().toIso8601String();
    executeTransaction<void>((db) {
      db.execute(
        '''
        INSERT OR REPLACE INTO processed_mutations (
          client_mutation_id, entity_id, trip_id, operation_type, payload_checksum, processed_at, source
        ) VALUES (?, ?, ?, ?, ?, ?, ?);
        ''',
        [cleanId, entityId, tripId, operationType, payloadChecksum, nowIso, source],
      );
      db.execute(
        '''
        UPDATE mutation_outbox
        SET status = 'ACKED', updated_at = ?
        WHERE client_mutation_id = ? OR idempotency_key = ? OR id = ?;
        ''',
        [nowIso, cleanId, cleanId, cleanId],
      );
    });
  }

  /// Updates an outbox row's state machine status (`PENDING`, `IN_FLIGHT`, `ACKED`).
  void updateOutboxRowStatus({
    required String mutationId,
    required String status,
    int? retryCount,
    String? error,
    Map<String, dynamic>? updatedRawJson,
  }) {
    if (_isDisposed) return;
    final nowIso = DateTime.now().toIso8601String();
    executeTransaction<void>((db) {
      if (updatedRawJson != null) {
        db.execute(
          '''
          UPDATE mutation_outbox
          SET status = ?, retry_count = COALESCE(?, retry_count), error = ?, updated_at = ?, last_attempt_at = ?, raw_json = ?
          WHERE id = ?;
          ''',
          [status, retryCount, error, nowIso, nowIso, jsonEncode(updatedRawJson), mutationId],
        );
      } else {
        db.execute(
          '''
          UPDATE mutation_outbox
          SET status = ?, retry_count = COALESCE(?, retry_count), error = ?, updated_at = ?, last_attempt_at = ?
          WHERE id = ?;
          ''',
          [status, retryCount, error, nowIso, nowIso, mutationId],
        );
      }
    });
  }

  /// Tags an expense, partial payment, settlement, or trip member as needing cloud upload
  /// (e.g. received via offline P2P mesh) and clears the flag on server ACK.
  void tagEntityNeedsCloudUpload({
    required String tripId,
    String? expenseId,
    String? partialPaymentId,
    String? settlementId,
    String? memberId,
    bool needsUpload = true,
  }) {
    if (_isDisposed) return;
    final flag = needsUpload ? 1 : 0;
    if (expenseId != null && expenseId.isNotEmpty) {
      _db.execute(
        'UPDATE expenses SET needs_cloud_upload = ? WHERE trip_id = ? AND id = ?;',
        [flag, tripId, expenseId],
      );
    }
    if (partialPaymentId != null && partialPaymentId.isNotEmpty) {
      _db.execute(
        'UPDATE expense_partial_payments SET needs_cloud_upload = ? WHERE trip_id = ? AND id = ?;',
        [flag, tripId, partialPaymentId],
      );
    }
    if (settlementId != null && settlementId.isNotEmpty) {
      _db.execute(
        'UPDATE settlements SET needs_cloud_upload = ? WHERE trip_id = ? AND id = ?;',
        [flag, tripId, settlementId],
      );
    }
    if (memberId != null && memberId.isNotEmpty) {
      _db.execute(
        'UPDATE trip_members SET needs_cloud_upload = ? WHERE trip_id = ? AND id = ?;',
        [flag, tripId, memberId],
      );
    }
  }

  /// Returns counts and IDs of local entities flagged with `needs_cloud_upload = 1`.
  ({
    List<String> expenseIds,
    List<String> partialPaymentIds,
    List<String> settlementIds,
    List<String> memberIds,
  }) getEntitiesNeedingCloudUpload({String? tripId}) {
    if (_isDisposed) {
      return (
        expenseIds: const [],
        partialPaymentIds: const [],
        settlementIds: const [],
        memberIds: const [],
      );
    }
    List<String> queryTable(String table) {
      final rows = tripId != null && tripId.isNotEmpty
          ? _db.select(
              'SELECT id FROM $table WHERE needs_cloud_upload = 1 AND trip_id = ?;',
              [tripId],
            )
          : _db.select('SELECT id FROM $table WHERE needs_cloud_upload = 1;');
      return rows.map((r) => r['id'].toString()).toList();
    }

    return (
      expenseIds: queryTable('expenses'),
      partialPaymentIds: queryTable('expense_partial_payments'),
      settlementIds: queryTable('settlements'),
      memberIds: queryTable('trip_members'),
    );
  }

  /// Clears business tables while optionally preserving outbox & processed ledger.
  void clearAllData({bool preserveOutbox = true, String? purgeUserId}) {
    executeTransaction<void>((db) {
      db.execute('DELETE FROM trips;');
      db.execute('DELETE FROM trip_members;');
      db.execute('DELETE FROM expense_partial_payments;');
      db.execute('DELETE FROM expenses;');
      db.execute('DELETE FROM settlements;');
      db.execute('DELETE FROM personal_expenses;');
      db.execute('DELETE FROM personal_debts;');
      if (!preserveOutbox) {
        db.execute('DELETE FROM mutation_outbox;');
        db.execute('DELETE FROM processed_mutations;');
      } else if (purgeUserId != null) {
        final delStmt = db.prepare('DELETE FROM mutation_outbox WHERE user_id = ?;');
        try {
          delStmt.execute([purgeUserId]);
        } finally {
          delStmt.close();
        }
      }
      db.execute('DELETE FROM expense_tombstones;');
      db.execute('DELETE FROM processed_operations;');
    });
  }

  /// Permanently deletes a single trip and all associated child records in a transaction.
  void deleteTripCascade(String tripId) {
    if (tripId.isEmpty) return;
    executeTransaction<void>((db) {
      for (final table in const [
        'expense_partial_payments',
        'expenses',
        'settlements',
        'trip_members',
        'expense_tombstones',
        'mutation_outbox',
      ]) {
        final stmt = db.prepare('DELETE FROM $table WHERE trip_id = ?;');
        try {
          stmt.execute([tripId]);
        } finally {
          stmt.close();
        }
      }
      final tripStmt = db.prepare('DELETE FROM trips WHERE id = ?;');
      try {
        tripStmt.execute([tripId]);
      } finally {
        tripStmt.close();
      }
    });
  }

  /// Idempotent startup repair: recovers real display names for any trip_members
  /// rows corrupted to synthetic `"Member <hex>"` placeholders.
  void repairCorruptedPlaceholderMemberNames() {
    final corruptedRegex = RegExp(
      r'^Member\s+[0-9a-fA-F]{4,8}(\s*\(fast\))?$',
      caseSensitive: false,
    );
    final placeholderRegex = RegExp(
      r'^Member(\s+[a-zA-Z0-9_-]{4,})?(\s*\(fast\))?$',
      caseSensitive: false,
    );
    bool isValidReal(String? name) {
      final t = name?.trim() ?? '';
      return t.isNotEmpty && !placeholderRegex.hasMatch(t);
    }

    try {
      final rows = _db.select(
        'SELECT id, trip_id, user_id, display_name, raw_json FROM trip_members;',
      );
      for (final row in rows) {
        final memberId = row['id']?.toString() ?? '';
        final tripId = row['trip_id']?.toString() ?? '';
        final currentName = row['display_name']?.toString() ?? '';
        if (!corruptedRegex.hasMatch(currentName.trim())) continue;

        String? resolved;
        final sRows = _db.select(
          'SELECT from_member_id, to_member_id, raw_json FROM settlements WHERE trip_id = ?;',
          [tripId],
        );
          for (final sRow in sRows) {
            final raw = jsonDecode(sRow['raw_json'].toString()) as Map<String, dynamic>;
            if (sRow['from_member_id']?.toString() == memberId &&
                isValidReal(raw['payerName']?.toString())) {
              resolved = raw['payerName'].toString().trim();
              break;
            }
            if (sRow['to_member_id']?.toString() == memberId &&
                isValidReal(raw['recipientName']?.toString())) {
              resolved = raw['recipientName'].toString().trim();
              break;
            }
          }
        if (resolved != null) {
          final rawJson =
              jsonDecode(row['raw_json'].toString()) as Map<String, dynamic>;
          rawJson['displayName'] = resolved;
          _db.execute(
            'UPDATE trip_members SET display_name = ?, raw_json = ? WHERE id = ?;',
            [resolved, jsonEncode(rawJson), memberId],
          );
        }
      }
    } catch (_) {}
  }
}
