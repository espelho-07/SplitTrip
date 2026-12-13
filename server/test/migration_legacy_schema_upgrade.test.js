const { describe, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const MigrationRunner = require('../src/db/migration_runner');

/**
 * Lightweight mock PostgreSQL adapter that simulates a legacy production `users`
 * table WITHOUT the `kith_id` column and enforces column existence before CREATE INDEX.
 */
function createLegacySchemaMockAdapter() {
  const executed = [];
  const applied = new Set();
  const tableColumns = {
    users: new Set(['id', 'display_name']), // NO kith_id initially!
    trips: new Set(['id', 'name']),
    trip_members: new Set(['id', 'trip_id', 'user_id']),
    expenses: new Set(['id', 'trip_id', 'created_at']),
    settlements: new Set(['id', 'trip_id', 'to_member_id']),
    notifications: new Set(['id']),
    processed_mutations: new Set(['id']),
    sessions: new Set(['id']),
  };
  const usersRows = [
    { id: 'usr_legacy_1', kith_id: null },
    { id: 'usr_legacy_2', kith_id: null },
  ];

  const handleSql = async (sql, params = []) => {
    const trimmed = sql.trim();
    executed.push(trimmed);

    if (trimmed.startsWith('SELECT version FROM schema_migrations')) {
      return { rows: Array.from(applied).map((v) => ({ version: v })) };
    }
    if (trimmed.startsWith('INSERT INTO schema_migrations')) {
      applied.add(params[0]);
      return { rows: [], rowCount: 1 };
    }

    const alterMatch = trimmed.match(/ALTER TABLE\s+(\w+)\s+ADD COLUMN IF NOT EXISTS\s+(\w+)/i);
    if (alterMatch) {
      const [, table, col] = alterMatch;
      if (!tableColumns[table]) tableColumns[table] = new Set();
      tableColumns[table].add(col.toLowerCase());
      return { rows: [], rowCount: 0 };
    }

    if (/^UPDATE\s+users\s+SET\s+kith_id\s*=/i.test(trimmed)) {
      if (!tableColumns.users.has('kith_id')) {
        throw new Error('column "kith_id" does not exist');
      }
      usersRows.forEach((u, idx) => {
        if (!u.kith_id) {
          u.kith_id = `KITH-LEG${idx}-000${idx}`;
        }
      });
      return { rows: [], rowCount: usersRows.length };
    }

    const idxMatch = trimmed.match(/CREATE\s+(?:UNIQUE\s+)?INDEX\s+IF\s+NOT\s+EXISTS\s+\w+\s+ON\s+(\w+)\s*\(([^)]+)\)/i);
    if (idxMatch) {
      const [, table, colsRaw] = idxMatch;
      const cols = colsRaw.split(',').map((c) => c.trim().split(/\s+/)[0].toLowerCase());
      const existing = tableColumns[table];
      if (!existing) throw new Error(`relation "${table}" does not exist`);
      for (const col of cols) {
        if (!existing.has(col)) {
          throw new Error(`column "${col}" does not exist`);
        }
      }
      return { rows: [], rowCount: 0 };
    }

    return { rows: [], rowCount: 0 };
  };

  return {
    isConnected: true,
    executed,
    tableColumns,
    usersRows,
    applied,
    async query(sql, params) {
      return handleSql(sql, params);
    },
    async transaction(cb) {
      return cb({ query: (sql, params) => handleSql(sql, params) });
    },
  };
}

describe('Legacy Production Schema Migration Upgrade (kith_id guard)', () => {
  test('012_scale_indexes_and_ttl.sql adds missing kith_id BEFORE backfill and UNIQUE index', async () => {
    const tmpDir = path.join(__dirname, '..', 'migrations');
    const adapter = createLegacySchemaMockAdapter();

    // Pre-mark 001..011 as already applied (simulating an existing Render/Supabase DB)
    const files = fs.readdirSync(tmpDir).filter((f) => f.endsWith('.sql')).sort();
    for (const f of files) {
      if (f < '012_') adapter.applied.add(f);
    }

    const result = await MigrationRunner.runMigrations(adapter, tmpDir);
    assert.deepEqual(result.newlyApplied, ['012_scale_indexes_and_ttl.sql']);

    // kith_id column was added & all legacy users safely backfilled
    assert.equal(adapter.tableColumns.users.has('kith_id'), true);
    const backfilledIds = new Set(adapter.usersRows.map((u) => u.kith_id));
    assert.equal(backfilledIds.size, 2);
    for (const id of backfilledIds) {
      assert.match(id, /^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/);
    }

    // Confirm ordering: ALTER TABLE users ADD COLUMN IF NOT EXISTS kith_id runs BEFORE UPDATE & CREATE UNIQUE INDEX
    const alterIdx = adapter.executed.findIndex((s) => /ALTER TABLE\s+users\s+ADD COLUMN IF NOT EXISTS\s+kith_id/i.test(s));
    const updateIdx = adapter.executed.findIndex((s) => /UPDATE\s+users\s+SET\s+kith_id/i.test(s));
    const createIdx = adapter.executed.findIndex((s) => /CREATE UNIQUE INDEX IF NOT EXISTS\s+idx_users_kith_id/i.test(s));
    assert.ok(alterIdx !== -1 && updateIdx > alterIdx && createIdx > updateIdx);
  });
});
