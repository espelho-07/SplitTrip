const fs = require('fs');
const path = require('path');

class MigrationRunner {
  /**
   * Splits a PostgreSQL migration script into executable non-empty statements:
   * - Strips UTF-8 BOM
   * - Strips `--` line comments and `/* ... *\/` block comments outside quotes
   * - Preserves single-quoted strings (`'...'`), double-quoted identifiers (`"..."`),
   *   and dollar-quoted PL/pgSQL blocks (`$$ ... $$` / `$tag$ ... $tag$`)
   * - Drops blank / whitespace-only statements so `""` is never executed
   */
  static splitSqlStatements(rawSql) {
    if (!rawSql || typeof rawSql !== 'string') return [];
    const sql = rawSql.replace(/^\uFEFF/, '');
    const statements = [];
    let current = '';
    let i = 0;
    let inSingleQuote = false;
    let inDoubleQuote = false;
    let dollarTag = null;

    while (i < sql.length) {
      const ch = sql[i];
      const next = sql[i + 1];

      // Inside dollar-quoted block ($tag$ ... $tag$)
      if (dollarTag !== null) {
        if (sql.startsWith(dollarTag, i)) {
          current += dollarTag;
          i += dollarTag.length;
          dollarTag = null;
          continue;
        }
        current += ch;
        i += 1;
        continue;
      }

      // Inside single-quoted string
      if (inSingleQuote) {
        current += ch;
        if (ch === "'" && next === "'") {
          current += next;
          i += 2;
          continue;
        }
        if (ch === "'") {
          inSingleQuote = false;
        }
        i += 1;
        continue;
      }

      // Inside double-quoted identifier
      if (inDoubleQuote) {
        current += ch;
        if (ch === '"' && next === '"') {
          current += next;
          i += 2;
          continue;
        }
        if (ch === '"') {
          inDoubleQuote = false;
        }
        i += 1;
        continue;
      }

      // Line comment: -- ... \n
      if (ch === '-' && next === '-') {
        i += 2;
        while (i < sql.length && sql[i] !== '\n') {
          i += 1;
        }
        continue;
      }

      // Block comment: /* ... */
      if (ch === '/' && next === '*') {
        i += 2;
        while (i < sql.length && !(sql[i] === '*' && sql[i + 1] === '/')) {
          i += 1;
        }
        i += 2;
        continue;
      }

      // Start of dollar-quoted block: $$ or $tag$
      if (ch === '$') {
        const match = sql.slice(i).match(/^\$([A-Za-z_][A-Za-z0-9_]*)?\$/);
        if (match) {
          dollarTag = match[0];
          current += dollarTag;
          i += dollarTag.length;
          continue;
        }
      }

      if (ch === "'") {
        inSingleQuote = true;
        current += ch;
        i += 1;
        continue;
      }

      if (ch === '"') {
        inDoubleQuote = true;
        current += ch;
        i += 1;
        continue;
      }

      if (ch === ';') {
        const trimmed = current.trim();
        if (trimmed.length > 0) {
          statements.push(trimmed);
        }
        current = '';
        i += 1;
        continue;
      }

      current += ch;
      i += 1;
    }

    const trailing = current.trim();
    if (trailing.length > 0) {
      statements.push(trailing);
    }

    return statements;
  }

  static async runMigrations(adapter, migrationsDir = path.join(__dirname, '..', '..', 'migrations')) {
    if (!adapter.isConnected) {
      throw new Error('Cannot run migrations without an active database connection');
    }

    await adapter.query(`
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version VARCHAR(255) PRIMARY KEY,
        applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );
    `);

    const files = fs.readdirSync(migrationsDir)
      .filter((f) => f.endsWith('.sql'))
      .sort();

    const appliedResult = await adapter.query('SELECT version FROM schema_migrations');
    const appliedVersions = new Set(appliedResult.rows.map((r) => r.version));

    const newlyApplied = [];

    for (const file of files) {
      if (!appliedVersions.has(file)) {
        const filePath = path.join(migrationsDir, file);
        const sql = fs.readFileSync(filePath, 'utf8');
        const statements = MigrationRunner.splitSqlStatements(sql);

        await adapter.transaction(async (client) => {
          for (const stmt of statements) {
            await client.query(stmt);
          }
          await client.query('INSERT INTO schema_migrations (version) VALUES ($1) ON CONFLICT (version) DO NOTHING', [file]);
        });

        newlyApplied.push(file);
      }
    }

    return {
      totalFiles: files.length,
      newlyApplied,
      alreadyApplied: appliedVersions.size,
    };
  }
}

module.exports = MigrationRunner;
