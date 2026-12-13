# Kith Launch-Day Readiness & Accountability Sign-Off

**Date:** 2026-12-11  
**Branch:** `feature/airbnb-level-ui-ux-overhaul`  
**Scope:** Original Kith App ([lib/core/](file:///e:/PROJECTS/SplitTrip/lib/core/), [lib/domain/](file:///e:/PROJECTS/SplitTrip/lib/domain/), [lib/data/](file:///e:/PROJECTS/SplitTrip/lib/data/), [lib/presentation/](file:///e:/PROJECTS/SplitTrip/lib/presentation/), [lib/main_prod.dart](file:///e:/PROJECTS/SplitTrip/lib/main_prod.dart), [lib/main_beta.dart](file:///e:/PROJECTS/SplitTrip/lib/main_beta.dart), [server/src/](file:///e:/PROJECTS/SplitTrip/server/src/), [server/migrations/](file:///e:/PROJECTS/SplitTrip/server/migrations/), [android/](file:///e:/PROJECTS/SplitTrip/android/))  
**Track Isolation Preserved:** `lib/v3_social/` and `lib/main_v3.dart` remain strictly isolated with `0` analyzer issues.

---

## Executive Sign-Off Verdict

| Gate Check | Result | Observed Evidence |
| :--- | :---: | :--- |
| Static Analysis — Original Kith (`lib/core`, `lib/domain`, `lib/data`, `lib/presentation`, `main_prod.dart`, `main_beta.dart`) | **PASS** | `No issues found! (ran in 3.7s)` |
| Static Analysis — Isolated V3 Track (`lib/v3_social`, `lib/main_v3.dart`) | **PASS** | `No issues found! (ran in 2.0s)` |
| Static Analysis — Full Repository | **PASS** | `No issues found! (ran in 5.0s)` |
| Complete Flutter Test Suite (`flutter test --reporter compact`) | **PASS** | `1371 passed, 0 failed (2m33s)` (`02:23 +1371: All tests passed!`) |
| Complete Backend Test Suite (`npm test --prefix server`) | **PASS*** | `315 passed, 0 failed, 1 skipped` (64 suites, `24.45s`; live PG 2-session concurrency test skipped cleanly because `SUPABASE_DB_URL`/`DATABASE_URL` env var is unset locally) |

---

## Launch-Day Scenarios Verified & Hardened

### Scenario 1 — Mass Install Spike & Concurrent Account Creation
- **NAT / Shared Wi-Fi Burst Tolerance:** [rate_limiter.js](file:///e:/PROJECTS/SplitTrip/server/src/middleware/rate_limiter.js#L70-L99) tunes short 60s windows (`authLoginLimiter`: `120`, `authSessionLimiter`: `120`, `syncLimiter`: `120`, `mutationLimiter`: `180`, `readLimiter`: `600`), preventing multi-minute `660s` lockouts during shared college/hostel Wi-Fi install spikes; web account deletion (`POST /delete-account` in [web_routes.js](file:///e:/PROJECTS/SplitTrip/server/src/routes/web_routes.js#L733)) is also rate-limited.
- **Unique `Kith ID` & DB Pool Scaling:** [database.js](file:///e:/PROJECTS/SplitTrip/server/src/db/database.js#L312-L321) retries PostgreSQL `23505` `kith_id` unique-constraint conflicts with a freshly generated ID via `_generateUniqueKithId`; [postgres_adapter.js](file:///e:/PROJECTS/SplitTrip/server/src/db/postgres_adapter.js#L21-L28) configures `pg.Pool` with `max: Number(process.env.PG_POOL_MAX) || 25` (`idleTimeoutMillis: 30000`, `connectionTimeoutMillis: 8000`, `statement_timeout: 10000`).
- **Proven By:** `Scenario 1` in [launch_day_readiness.test.js](file:///e:/PROJECTS/SplitTrip/server/test/launch_day_readiness.test.js) (50 concurrent same-IP `POST /api/auth/guest` signups under `X-Test-Rate-Limit: 1` produced `0` HTTP `429` errors and 50 globally unique `KITH-XXXX-XXXX` IDs, plus verified PG `23505` automatic retry).

### Scenario 2 — PostgreSQL Persistence & Render Container Cold-Start Safety
- **Fail-Fast Production DB Guard:** [db_manager.js](file:///e:/PROJECTS/SplitTrip/server/src/db/db_manager.js#L58-L67) throws on boot if `NODE_ENV=production` (`DB_ENGINE !== 'memory'`) lacks `DATABASE_URL`, preventing silent fallback to ephemeral JSON files on Render restarts.
- **Idempotent Cloud Schema Parity Migration:** Added [011_launch_schema_parity.sql](file:///e:/PROJECTS/SplitTrip/server/migrations/011_launch_schema_parity.sql#L1-L37) (`ADD COLUMN IF NOT EXISTS` / `DROP CONSTRAINT IF EXISTS` / `CREATE INDEX IF NOT EXISTS` across `trips`, `trip_members`, `expenses`, and `settlements`).
- **Process Lifecycle & Cold-Start Client Recovery:** [server.js](file:///e:/PROJECTS/SplitTrip/server/src/server.js) exits cleanly in production on `uncaughtException` and handles graceful `SIGTERM`/`SIGINT` shutdown. Client-side [api_client.dart](file:///e:/PROJECTS/SplitTrip/lib/core/network/api_client.dart#L54-L84) separates the fast `4s` `checkServerReachability()` probe from `wakeUpBackendInBackground()` (`15s` timeout) so booting Render containers do not permanently lock online devices offline.
- **Proven By:** `Scenario 2` in [launch_day_readiness.test.js](file:///e:/PROJECTS/SplitTrip/server/test/launch_day_readiness.test.js) and `Scenario 2` in [launch_day_readiness_gate_test.dart](file:///e:/PROJECTS/SplitTrip/test/launch_day_readiness_gate_test.dart).

### Scenario 3 — Expired/Corrupted Session Token & Offline Reconnect Storm
- **Coalesced Single Refresh & Outbox Circuit-Breaker:** [api_client.dart](file:///e:/PROJECTS/SplitTrip/lib/core/network/api_client.dart#L86-L109) coalesces concurrent `401` responses into `_refreshInFlight` (at most 1 silent refresh call), replays pending mutations in chronological order with deterministic `clientMutationId`s, and [sync_service.dart](file:///e:/PROJECTS/SplitTrip/lib/data/services/sync_service.dart) immediately sets `_isAuthPaused = true` on unrecovered `401`/`429` without hammering retries.
- **Remote Purge Observability:** Hardened `SupabaseCloudSync.deleteAccount()` in [supabase_cloud_sync.dart](file:///e:/PROJECTS/SplitTrip/lib/core/services/supabase_cloud_sync.dart#L405-L518) to track and log `failedSteps` explicitly instead of swallowing exceptions with empty `catch (_) {}` blocks, while reporting `false` if both the `kith_delete_account` RPC and primary identity tables (`user_accounts`, `users`) fail.
- **Proven By:** `Scenario 3` & `Scenario 3b` in [launch_day_readiness_gate_test.dart](file:///e:/PROJECTS/SplitTrip/test/launch_day_readiness_gate_test.dart) (`5` queued chronological mutations refresh once with `0` duplicates; permanently invalid sessions halt on the first `401` and wipe cleanly) and `Scenario 3` in [launch_day_readiness.test.js](file:///e:/PROJECTS/SplitTrip/server/test/launch_day_readiness.test.js).

### Scenario 4 — 7-Member Squad Governance, Zero-Drift Math, Custody Transfer & Cross-Trip Security
- **Zero-Drift Integer Paise Math & Netting Modes:** [money_engine.dart](file:///e:/PROJECTS/SplitTrip/lib/domain/engine/money_engine.dart) enforces strict integer paise arithmetic across `Equal`, `Percentage`, `Shares`, and Hamilton remainder `prorateSplitsForPaidAmount()`; [settlement_engine.dart](file:///e:/PROJECTS/SplitTrip/lib/domain/engine/settlement_engine.dart#L296-L425) provides `calculatePairwiseSettlements()` (default) alongside `simplifyDebts()`.
- **Governance, Custody & IDOR Defense:**
  - Active-trip Display Name edits return `409 ACTIVE_TRIP_NAME_LOCKED`; non-creators cannot add virtual members (`403`).
  - Advance custody transfer forwards `remainingCustodianMemberId` cleanly through both `PATCH /api/trips/:tripId/expenses/:expenseId/custody` ([expense_routes.js](file:///e:/PROJECTS/SplitTrip/server/src/routes/expense_routes.js#L179-L210)) and batch outbox sync ([operation_sync_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/operation_sync_service.js#L97-L98)).
  - Settlement creation ([settlement_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/settlement_service.js)) validates caller trip membership and `existing.tripId === tripId` before idempotent replay, and blocks non-participants from spoofing virtual member settlements (`403`).
  - Leaving a trip or deleting an account preserves exact `display_name` (e.g., `"Nil"` / `"Rushi"`, never `"Member <hex>"`), blocks future trip notifications (`_isEligibleNotificationRecipient` in [notification_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/notification_service.js#L8-L46)), remains reclaimable under `CLAIM YOUR SPOT`, and completed-trip notifications auto-purge after 7 days (`Duration(days: 7)` in [local_storage_service.dart](file:///e:/PROJECTS/SplitTrip/lib/data/services/local_storage_service.dart#L1876-L1905) and `purgeExpiredCompletedTripNotifications()` in [notification_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/notification_service.js#L678-L720)).
- **Proven By:** `Scenario 4` in both [launch_day_readiness.test.js](file:///e:/PROJECTS/SplitTrip/server/test/launch_day_readiness.test.js) and [launch_day_readiness_gate_test.dart](file:///e:/PROJECTS/SplitTrip/test/launch_day_readiness_gate_test.dart).

### Scenario 5 — Non-Destructive Existing-User SQLite App Update (`v1` -> `v3`)
- **Two Real Upgrade Bugs Caught & Fixed During Gate Testing:**
  1. Legacy SQLite `v1` schemas missing newer columns caused `SqliteException` on `INSERT OR REPLACE` (`table trips has no column named p2p_trip_secret` and `table trip_members has no column named avatar_url`). Added missing idempotent `_addColumnIfMissing` guards in [local_database_service.dart](file:///e:/PROJECTS/SplitTrip/lib/data/services/local_database_service.dart) across `trips`, `trip_members`, `expenses`, `settlements`, and `mutation_outbox`.
  2. First-time SharedPreferences -> SQLite outbox migration now normalizes any interrupted `IN_FLIGHT` outbox rows back to `PENDING` in [local_database_service.dart](file:///e:/PROJECTS/SplitTrip/lib/data/services/local_database_service.dart#L914-L928) so pre-upgrade interrupted mutations resume safely without stalling.
- **Proven By:** `Scenario 5` in [launch_day_readiness_gate_test.dart](file:///e:/PROJECTS/SplitTrip/test/launch_day_readiness_gate_test.dart) and [app_update_and_security_audit_test.dart](file:///e:/PROJECTS/SplitTrip/test/app_update_and_security_audit_test.dart).

---

## Security & Compact-Screen (`360dp`) Hardening Summary

- **Fresh Per-PIN Crypto Salt:** `SecurityLockService.setPin()` in [security_lock_service.dart](file:///e:/PROJECTS/SplitTrip/lib/core/services/security_lock_service.dart) now generates a fresh 16-byte `Random.secure()` salt embedded inside each `pbkdf2_sha256$100000$<salt>$<hash>` payload instead of reusing a sticky salt.
- **Zero-Overflow `360dp` Mobile Layouts & Dead Import Cleanup:** Fixed RenderFlex overflows in [active_trip_hero_card.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/active_trip_hero_card.dart), [trip_members_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/trip_members_view.dart), [add_expense_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/add_expense/add_expense_view.dart), and [trip_detail_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/trip_detail_view.dart), and removed an unused `PlatformDispatcher` import in [app_bootstrap.dart](file:///e:/PROJECTS/SplitTrip/lib/app_bootstrap.dart).
- **Updated Test Alignment:** Brought stale widget/UI assertions across [flavor_feature_flags_and_offline_guard_test.dart](file:///e:/PROJECTS/SplitTrip/test/flavor_feature_flags_and_offline_guard_test.dart), [offline_zero_duplication_sync_test.dart](file:///e:/PROJECTS/SplitTrip/test/offline_zero_duplication_sync_test.dart), and the 11 redesigned UI widget test files cleanly in sync with current Kith UI structure (preserving strict zero-drift assertions).
