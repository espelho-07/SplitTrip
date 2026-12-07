# Database, Offline Sync & Performance Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Audit  
**Scope:** `lib/data/services/`, `lib/app_bootstrap.dart`, `lib/presentation/`, `server/src/db/`, `server/src/services/`  
**Severity Tiers:** `CRITICAL` | `HIGH` | `MEDIUM` | `LOW`  

---

## 1. Database Architecture & Data Integrity

### 1.1 [CRITICAL] [Confirmed] Missing Foreign Keys on Child Tables & `INSERT OR REPLACE` Cascade Deletion Hazard (Client SQLite)
- **Locations:** `lib/data/services/local_database_service.dart:119, 177, 193-216, 255-269, 278-292, 408-414, 1344`
- **Why Problematic:** `PRAGMA foreign_keys = ON;` is enabled at line 119 and `trip_members` declares `FOREIGN KEY (trip_id) REFERENCES trips(id) ON DELETE CASCADE` (line 177). However:
  1. `expenses`, `expense_partial_payments`, `settlements`, and `expense_tombstones` have **no** `FOREIGN KEY` constraints referencing `trips(id)` or `expenses(id)`, allowing orphaned child rows if rows are deleted outside `deleteTripCascade`.
  2. `commitAtomicMutationBatch` uses `INSERT OR REPLACE INTO trips` (line 1344). In SQLite, `INSERT OR REPLACE` performs `DELETE` + `INSERT` on primary-key conflict, which **fires `ON DELETE CASCADE` on `trip_members`**, wiping all `trip_members` rows for that trip whenever `t['members']` is empty or partial (`:1382-1404`).
- **Professional Fix:** Replace `INSERT OR REPLACE INTO` on parent tables (`trips`, `expenses`) with `INSERT INTO ... ON CONFLICT(id) DO UPDATE SET ...` and add `FOREIGN KEY (trip_id) REFERENCES trips(id) ON DELETE CASCADE` to child tables via a versioned migration.

### 1.2 [CRITICAL] [Confirmed] Fire-and-Forget Async PostgreSQL Mirroring & Non-Transactional PG Writes (Backend)
- **Locations:** `server/src/db/database.js:271-531, 934-958`, `server/src/db/postgres_adapter.js:62-78`
- **Why Problematic:** `Database` is an in-memory `Map` + local JSON file store. Every `insert()`, `update()`, and `delete()` mutates memory and calls `this._mirrorToPostgres(...)` **without `await`** (`:287, 313, 328, 364, 396, 440, 458, 482, 500, 527`), ignoring failures via `.catch(() => {})` (`:458, 482, 500, 527`). Meanwhile, `db.runInTransaction(fn)` (`:934-958`) only rolls back in-memory `Map` snapshots and **never** uses `PostgresAdapter.transaction()` (`postgres_adapter.js:62-78`). If a multi-step operation throws mid-way, memory rolls back while PostgreSQL retains partial writes; if a PG write fails, the API still returns `200 OK`.
- **Professional Fix:** Make repository/service methods `async` and execute PostgreSQL reads/writes directly inside `pgAdapter.transaction(...)` as the single source of truth.

### 1.3 [CRITICAL] [Confirmed] Synchronous Full-Table `fs.writeFileSync` on Every Server Mutation
- **Locations:** `server/src/db/database.js:726-741, 831, 878, 890`
- **Why Problematic:** When `inMemory` is false, every single `insert`, `update`, or `delete` serializes the **entire** table (`JSON.stringify(data, null, 2)`) and writes it synchronously via `fs.writeFileSync` + `fs.renameSync`, blocking the Node.js event loop for all concurrent requests.
- **Professional Fix:** Disable local JSON file writes when PostgreSQL is connected (`this.pgAdapter?.isConnected`), and use SQLite (`better-sqlite3`) or debounced async writes for local dev fallback.

### 1.4 [HIGH] [Confirmed] Dual-Write Persistence & Full-List `SharedPreferences` Serialization (Client)
- **Locations:** `lib/data/services/local_storage_service.dart:334-340, 406-424, 519-525`
- **Why Problematic:** `saveTrips`, `saveExpenses`, and `saveMutationQueue` write to SQLite **and** encode the entire list to JSON in `SharedPreferences` (which is loaded into memory on cold start), doubling write amplification and risking SQLite-vs-SharedPreferences divergence.
- **Professional Fix:** Once `isMigratedFromSharedPreferences()` is `true`, stop writing collection blobs back to `SharedPreferences`.

### 1.5 [HIGH] [Confirmed] Incomplete PostgreSQL Startup Hydration & Single-Instance Memory Authority
- **Location:** `server/src/db/database.js:68-219`
- **Why Problematic:** `hydrateFromPostgres()` only loads 8 tables (`users`, `sessions`, `trips`, `trip_members`, `expenses`, `expense_partial_payments`, `settlements`, `processed_mutations`), omitting `activity_logs`, `notifications`, `processed_operations`, `personal_expenses`, `personal_debts`, `trip_completion_requests`, `trip_reopening_requests`, and `trip_lifecycle_history`. Because reads serve from `this.tables` in memory, horizontal scaling across multiple instances will serve stale/divergent data.
- **Professional Fix:** Query PostgreSQL directly as the single authoritative store rather than relying on partial startup hydration into per-process `Map`s.

### 1.6 [HIGH] [Confirmed] Missing Transaction Wrapper on `joinTripByCode` & Limited Optimistic Locking
- **Location:** `server/src/services/trip_service.js:451-641` (contrast with `addMember` at `:644`)
- **Why Problematic:** `joinTripByCode` performs multiple reads and writes (`trip_members` claim check, `db.update('trip_members', ...)`, `logActivity`, `db.update('trips', ...)`) without `db.runInTransaction(...)`. Most mutation endpoints (`updateExpense`, `recordSettlement`, `joinTripByCode`) lack `expectedRevision` / `WHERE revision = $expected` optimistic concurrency checks.
- **Professional Fix:** Wrap `joinTripByCode` in a transaction (`SELECT ... FOR UPDATE` on `trip_members` in PG) to prevent concurrent double-claims, and enforce `revision` checks on state transitions.

### 1.7 [MEDIUM] [Confirmed] Broken Startup Repair Query Referencing Non-Existent `users` Table
- **Location:** `lib/data/services/local_database_service.dart:299, 2567-2633` (specifically `:2595, 2632`)
- **Why Problematic:** `repairCorruptedPlaceholderMemberNames()` executes `SELECT display_name FROM users WHERE id = ? LIMIT 1;` inside the startup transaction, but no `users` table is created in `LocalDatabaseService`. The `SQLiteException` is swallowed at `:2632`.
- **Professional Fix:** Remove the dead `users` query or source the user display name from `LocalStorageService.getSavedUser()`.

### 1.8 [MEDIUM] [Confirmed] N+1 Query in `getSavedExpenses(tripId)`
- **Location:** `lib/data/services/local_database_service.dart:2231-2265` (specifically `:2255`)
- **Why Problematic:** `getSavedExpenses` prepares and executes a separate `getPartialPaymentsForExpense(id)` query per expense whenever `raw_json['partialPayments']` is empty.
- **Professional Fix:** Batch-fetch `SELECT * FROM expense_partial_payments WHERE trip_id = ? ORDER BY paid_at ASC` once and group by `expense_id` in Dart.

---

## 2. Offline Synchronization & Race Conditions

### 2.1 [HIGH] [Confirmed] Outbox Rewrite Race Condition Between `enqueueMutation` and `flushQueue`
- **Locations:** `lib/data/services/sync_service.dart:1012-1164, 1168-1241, 1843-1863`, `lib/data/services/local_database_service.dart:1599-1600, 2408-2438`
- **Why Problematic:** `flushQueue` acquires `runWithTripLock('__outbox_queue__', ...)`, but `enqueueMutation` (`:1012`) and `applyRemoteP2PMutation` (`:1726`) do **not**. Because `saveMutationQueue()` executes `DELETE FROM mutation_outbox` and re-inserts all rows (`local_database_service.dart:1600`), concurrent calls can overwrite `IN_FLIGHT`/`ACKED` statuses or drop newly enqueued mutations.
- **Professional Fix:** Acquire `'__outbox_queue__'` in `enqueueMutation` and `applyRemoteP2PMutation`, and replace full-table rewrites with granular SQLite `INSERT`, `UPDATE` (`updateOutboxRowStatus` at `:2408`), and `DELETE WHERE id = ?`.

### 2.2 [HIGH] [Confirmed] HTTP `429` Rate-Limit Misclassified as `_isAuthPaused = true`
- **Location:** `lib/data/services/sync_service.dart:2524-2540`
- **Why Problematic:** On HTTP `429`, `flushQueue` sets `_isAuthPaused = true` and `SyncStatus.error`. Because `_isAuthPaused` gates `flushQueue` (`:2328`), `startPeriodicSync` (`:788`), `handleConnectivityChange` (`:962`), and `reconcileWithCloud` (`:3157`), a temporary rate limit permanently stalls offline sync until re-auth or app resume.
- **Professional Fix:** Use a dedicated rate-limit cooldown timestamp (respecting `Retry-After` / exponential backoff) instead of `_isAuthPaused = true`.

### 2.3 [MEDIUM] [Confirmed] `pullTripDelta` Passes Empty Pending Sets to `mergeAuthoritativeExpenses`
- **Location:** `lib/data/services/sync_service.dart:3098-3104` (contrast with `reconcileTripWithAllSources` at `:2011-2034`)
- **Why Problematic:** Passing hardcoded empty `pendingDeletedIds` and `pendingUpserts` allows `pullTripDelta` to overwrite or resurrect local offline edits/deletes still queued in `mutation_outbox`.
- **Professional Fix:** Populate both sets from `getPendingMutationsForTrip(tripId)`.

### 2.4 [MEDIUM] [Confirmed] Unsynchronized Concurrent P2P Sync & Per-Call `HttpClient` Creation
- **Location:** `lib/data/services/p2p_sync_service.dart:1686-1814, 1893-1958`
- **Why Problematic:** `syncAllNearbyPeers()` and `syncWithPeer()` lack a per-peer lock and instantiate a new `HttpClient()` on every call (`:1954`).
- **Professional Fix:** Guard `syncWithPeer` with a per-peer/per-trip lock map and reuse a shared `HttpClient` closed in `stop()`.

---

## 3. Performance

### 3.1 [HIGH] [Confirmed] Broad `context.watch` in Large Root `build()` Methods
- **Locations:**
  - `lib/presentation/views/trip/trip_detail_view.dart:1212-1214` (4,453+ lines; watches `TripDetailViewModel`, `TripRepository`, `AuthViewModel` at root `build()`, plus `CascadeOfflineSyncOrchestrator` at `:303` and `ConnectivityService` at `:315, 348`)
  - `lib/presentation/views/add_expense/add_expense_view.dart:448-449` (3,409+ lines; watches `TripDetailViewModel` and `AddExpenseViewModel` at root `build()`)
- **Why Problematic:** Any `notifyListeners()` triggers a full rebuild of the entire multi-thousand-line widget tree.
- **Professional Fix:** Use `context.read` for callbacks and narrow `Selector<VM, T>` / `context.select` scopes around dynamic subtrees.

### 3.2 [MEDIUM] [Confirmed] Unconditional SQLite Startup Scans Before `runApp()`
- **Locations:** `lib/app_bootstrap.dart:81`, `lib/data/services/local_database_service.dart:48, 114-490, 299, 463, 482`
- **Why Problematic:** `PRAGMA user_version` is set to `3` (`:482`) but never checked at startup, so `_configureAndCreateTables()` runs schema checks, `repairCorruptedPlaceholderMemberNames()`, and `_backfillAndDeduplicateExpenseCompositeKeys()` (full table scan + `jsonDecode`) on the main UI isolate on every launch and WorkManager wakeup (`lib/core/services/background_sync_worker.dart:13-49, 75-103`).
- **Professional Fix:** Check `PRAGMA user_version` first and only run DDL/backfill/repair when `existingVersion < currentSchemaVersion`.

### 3.3 [MEDIUM] [Confirmed] 15-Second Foreground Polling Decoding Outbox JSON
- **Location:** `lib/data/services/sync_service.dart:781-794`
- **Why Problematic:** `startPeriodicSync` runs every 15s and calls `getPendingMutations(includeQuarantined: false)` (`:790`), deserializing all `raw_json` blobs in `mutation_outbox` on every tick.
- **Professional Fix:** Use a `SELECT COUNT(*)` query for the poll check and lean on connectivity/enqueue events with a longer fallback interval (e.g., 60s).

### 3.4 [MEDIUM] [Confirmed] Eager `ListView(` Without `.builder` & Sequential Media/ML Kit Processing
- **Locations:**
  - `ListView(children: [...])`: `add_expense_view.dart:890, 1323, 1731`; `trips_home_tab.dart:107, 636`; `notifications_view.dart:442, 548`; `settlement_sheet.dart:929, 1468` (28 total occurrences in `lib/presentation/`)
  - Media/ML Kit: `lib/v3_social/engine/smart_gallery_scanner.dart:117-135` (sequentially awaits `asset.file` and `latlngAsync()` for up to 150 assets), `lib/v3_social/engine/on_device_face_clusterer.dart:182-220` (sequential full-res ML Kit `FaceDetector`), `lib/core/services/receipt_scanner_service.dart:40-41, 59-60`
- **Professional Fix:** Convert dynamic lists to `ListView.builder` with `ValueKey`s, use `thumbnailDataWithSize` / bounded concurrency for gallery scanning, and downsample images before ML Kit inference.

### 3.5 [LOW] [Potential Risk] Default `ImageCache` Limits Untuned
- **Location:** `lib/app_bootstrap.dart` (no `PaintingBinding.instance.imageCache` bounds configured; only manual clear in `master_settings_view.dart:713-714`)
- **Professional Fix:** Configure conservative `maximumSizeBytes` (e.g., 64 MB) at startup and pass `cacheWidth` to `Image.file` thumbnails.
