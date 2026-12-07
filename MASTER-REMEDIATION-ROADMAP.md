# Master Remediation Roadmap — SplitTrip (Kith)

**Goal:** Resolve all `CRITICAL` and `HIGH` production blockers in priority order before any Play Store / production rollout, followed by `MEDIUM` and `LOW` hardening.

---

## Phase 0 — Immediate Security & Data-Loss Blockers (Must Fix Before Release)

1. **Enforce Token Verification on `/api/auth/nirniq` & `/api/auth/google`** (`SECURITY-AUDIT.md` 1.1)
   - Verify Google ID tokens (`google-auth-library`) or Supabase JWTs server-side in `server/src/routes/auth_routes.js:134-169` & `server/src/services/auth_service.js:370-480`. Never trust `email`/`googleId` from raw `req.body`.
2. **Remove Client Reviewer Backdoor & App Lock Hardcoded Key** (`SECURITY-AUDIT.md` 1.2, 2.1)
   - Remove `review.nirniq` / `PLAY-REVW` bypass (`lib/data/services/auth_service.dart:465-467, 661-678`) from production builds.
   - Fail closed in `lib/presentation/views/security/app_lock_screen.dart:89` instead of falling back to `'KITH-SEC-9921-8842-7719'`.
3. **Fix Client SQLite `INSERT OR REPLACE` Cascade Deletion & Missing FKs** (`PERFORMANCE-AUDIT.md` 1.1)
   - Replace `INSERT OR REPLACE INTO` on `trips`/`expenses` in `lib/data/services/local_database_service.dart:1344` with `INSERT INTO ... ON CONFLICT(id) DO UPDATE SET ...`. Add missing child FKs via versioned migration.
4. **Replace Fire-and-Forget PG Mirroring & Synchronous `fs.writeFileSync`** (`PERFORMANCE-AUDIT.md` 1.2, 1.3)
   - Make `server/src/db/database.js` + services execute transactional PostgreSQL queries directly via `PostgresAdapter.transaction()` (`server/src/db/postgres_adapter.js:62-78`) when PG is active, and disable synchronous full-table `fs.writeFileSync` (`database.js:726-741`).
5. **Add Client Crash Reporting & Global Error Handlers** (`PRODUCTION-READINESS.md` 2.1)
   - Integrate `firebase_crashlytics` (or `sentry_flutter`) and wire `FlutterError.onError` + `PlatformDispatcher.instance.onError` in `lib/app_bootstrap.dart`.
   - Fix `server/src/server.js:44-50` so `uncaughtException` logs and calls `process.exit(1)`.
6. **Lock Down or Remove Dormant `v3_social` Router** (`SECURITY-AUDIT.md` 1.3)
   - Add `authMiddleware` and member-scoped authorization to `server/src/v3_social/social_router.js:27-427` before ever mounting it.

---

## Phase 1 — High-Priority Auth, Sync, Build & Compliance Fixes

1. **Fix Backend IDOR & Auth Enumeration / Rate-Limit Gaps** (`SECURITY-AUDIT.md` 2.4, 2.5)
   - Enforce trip membership + `existing.tripId === tripId` before `id` replay in `server/src/services/settlement_service.js:111-127`.
   - Protect `/api/auth/status` (`server/src/routes/auth_routes.js:209-248`) and apply `recoveryRateLimiter` to `web_routes.js:732` `POST /delete-account`.
   - Wrap `joinTripByCode` (`server/src/services/trip_service.js:451-641`) in a transaction with `SELECT ... FOR UPDATE`.
2. **Harden Client Session Storage & Offline Tokens** (`SECURITY-AUDIT.md` 2.2, 2.3, 3.1, 3.2)
   - Strip `anonymousToken` and `recoveryKey` from `SharedPreferences` (`local_storage_service.dart:172-216`); use `Random.secure()` for offline fallback tokens (`auth_service.dart:267, 546, 696, 776`).
   - Clear all `kith_secure_session_token_*` keys on logout (`secure_id_service.dart:110-120`).
   - Move `SecurityLockService` PIN hash/salt/enabled state exclusively to `FlutterSecureStorage` and add brute-force lockout in `verifyPin()` (`security_lock_service.dart:176-213`).
   - Rotate secrets in `server/.env` / `android/key.properties` if exposed outside CI/secret manager.
3. **Fix Outbox Race Condition & `429` Sync Stall** (`PERFORMANCE-AUDIT.md` 1.4, 2.1, 2.2)
   - Acquire `'__outbox_queue__'` lock in `enqueueMutation` and `applyRemoteP2PMutation` (`sync_service.dart:1012, 1726`) and use granular SQLite outbox updates instead of full-table delete/re-insert (`local_database_service.dart:1600`).
   - Replace `_isAuthPaused = true` on HTTP `429` (`sync_service.dart:2524-2540`) with a backoff cooldown timer.
   - Stop dual-writing collection JSON to `SharedPreferences` once SQLite migration is complete (`local_storage_service.dart:334-525`).
4. **Upgrade EOL `sqlite3_flutter_libs` & Fix Android Manifest / ProGuard** (`PRODUCTION-READINESS.md` 2.3, 2.4)
   - Migrate from `sqlite3_flutter_libs: ^0.6.0+eol` (`pubspec.yaml:59`) to `sqlcipher_flutter_libs` (also encrypting local SQLite) or supported `sqlite3` build hooks.
   - Add `com.google.mlkit.vision.face.**` keep rule in `android/app/proguard-rules.pro:31-38`, resolve `READ_CONTACTS` manifest mismatch, and re-enable Android release lint (`android/app/build.gradle.kts:140-144`).
5. **Fix `SupabaseCloudSync.deleteAccount` Silent Swallowing** (`CODE-QUALITY-AUDIT.md` 2)
   - Replace the 11 `catch (_) {}` blocks in `lib/core/services/supabase_cloud_sync.dart:454-527` so failures are logged and `deleteAccount()` does not falsely return `true`.
6. **Repair Test Suite & Fix 320dp Overflow** (`TESTING-AUDIT.md` 2.1–2.3)
   - Fix or remove the 3 uncompilable Airbnb/flagship widget tests, update/prune stale `master_*` & `ux_redesign_responsive_test.dart`, and fix the 21px `AddExpenseView` overflow at `320dp`.

---

## Phase 2 — Architecture Decoupling & Performance Optimization (Medium)

1. **Separate `v3_social` (`Roamore`) from `Kith` & Remove Dead Modules** (`ARCHITECTURE-AUDIT.md` 1, 6)
   - Extract `lib/v3_social/` + `lib/main_v3.dart` into a separate package/branch; remove unused `lib/core/nirniq/` and `lib/presentation/controllers/sync_controller.dart`.
2. **Enforce Clean Architecture & Scope ViewModels** (`ARCHITECTURE-AUDIT.md` 2–5)
   - Move `NotificationService` impl out of `domain/` and `material.dart` out of `domain/enums/`.
   - Remove `data/` and `core/network/` imports and fallback service instantiation from `trip_detail_view.dart`, `settlement_sheet.dart`, `offline_synchronization_sheet.dart`, `payment_methods_view.dart`.
   - Scope screen-level ViewModels to GoRouter routes instead of root `MultiProvider`.
3. **Decompose God Classes & Narrow `context.watch` Rebuilds** (`CODE-QUALITY-AUDIT.md` 1, `PERFORMANCE-AUDIT.md` 3.1–3.4)
   - Break up `trip_detail_view.dart`, `add_expense_view.dart`, `settlement_sheet.dart`, `sync_service.dart`, and `trip_service.js`.
   - Replace root `context.watch` with `Selector`/`context.select`, convert eager `ListView(...)` to `ListView.builder`, gate SQLite startup scans behind `PRAGMA user_version`, fix `getSavedExpenses` N+1 query, and optimize 15s outbox polling to `SELECT COUNT(*)`.
4. **Backend & Security Hardening** (`SECURITY-AUDIT.md` 3.4–3.7, `PRODUCTION-READINESS.md` 2.6)
   - Add `helmet()`, TLS `<pin-set>`, scrypt/argon2 recovery key hashing, WS post-connect frame auth + `expiresAt` check, and `SIGTERM` DB pool cleanup.

---

## Phase 3 — Polish & Verification (Low / Continuous)

1. Remove dead-code `COMING SOON` tabs behind `FeatureFlags` (`add_expense_view.dart:851, 1282`).
2. Align `AndroidManifest.xml` permissions (`READ_MEDIA_VIDEO`, `RECORD_AUDIO`) and `localeFilters` (`build.gradle.kts:52`) with shipped features.
3. Configure `ImageCache` bounds (`64 MB`) and `package_info_plus` for `AppConfig.appVersion`.
4. Wire `DATABASE_URL` into CI so `server/test/postgres_concurrency_two_session.test.js` never skips.
