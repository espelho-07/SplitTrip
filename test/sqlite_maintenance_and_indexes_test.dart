import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/data/services/local_database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SQLite creates high-scale composite indexes and runStorageMaintenance purges only old synced outbox rows', () {
    final db = LocalDatabaseService.inMemory();
    final raw = db.rawDb;

    // 1. Verify composite indexes exist
    final rows = raw.select(
      "SELECT name FROM sqlite_master WHERE type = 'index';",
    );
    final indexNames = rows.map((r) => r['name']?.toString()).whereType<String>().toSet();

    expect(indexNames, contains('idx_trip_members_trip_user'));
    expect(indexNames, contains('idx_expenses_trip_created_desc'));
    expect(indexNames, contains('idx_settlements_trip_settled'));
    expect(indexNames, contains('idx_settlements_to_member_settled'));
    expect(indexNames, contains('idx_trip_members_user_id'));

    // 2. Seed old synced outbox row (>30d), recent synced row, and old pending row
    final now = DateTime(2026, 12, 13, 12, 0);
    final oldIso = now.subtract(const Duration(days: 35)).toIso8601String();
    final recentIso = now.subtract(const Duration(days: 5)).toIso8601String();

    raw.execute(
      '''INSERT INTO mutation_outbox (id, mutation_type, payload, raw_json, status, created_at)
         VALUES ('mut_old_synced', 'addExpense', '{}', '{}', 'SYNCED', ?),
                ('mut_recent_synced', 'addExpense', '{}', '{}', 'SYNCED', ?),
                ('mut_old_pending', 'addExpense', '{}', '{}', 'PENDING', ?);''',
      [oldIso, recentIso, oldIso],
    );

    final purged = db.runStorageMaintenance(now: now);
    expect(purged, 1);

    final remainingIds = raw
        .select('SELECT id FROM mutation_outbox ORDER BY id;')
        .map((r) => r['id']?.toString())
        .toList();
    expect(remainingIds, ['mut_old_pending', 'mut_recent_synced']);

    db.dispose();
  });
}
