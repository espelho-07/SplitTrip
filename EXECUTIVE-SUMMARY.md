# Executive Summary — Production Readiness Audit (SplitTrip / Kith)

**Audit Date:** 2026-12-06  
**Mode:** Read-Only Deep Inspection (Zero source files modified)  
**Overall Release Recommendation:** **NO-GO for Production**  

---

## 1. High-Level Assessment

SplitTrip (Kith, `pubspec.yaml:19` `2.0.26+4029`) has strong domain logic for group expense splitting, UPI settlements, offline-first mutation queuing, and P2P sync. Additionally, `flutter analyze` passes with **0 issues** on the core Kith app (`lib/core`, `lib/domain`, `lib/data`, `lib/presentation`, `lib/main_prod.dart`, `lib/main_beta.dart`), all **16 Pillar 1–4 Flutter regression suites (77/77 tests)** pass, and **311/312 Node server tests** pass (1 skipped).

However, the application **is not ready for production release** due to **critical security vulnerabilities, database integrity/concurrency hazards, zero client crash observability, and severe architectural/test debt**.

---

## 2. Severity Breakdown Across Audit Reports

| Severity | Count (Unique Findings) | Key Themes |
| :--- | :---: | :--- |
| **CRITICAL** | **8** | Unauthenticated `/api/auth/nirniq` & `/api/auth/google` account takeover; hardcoded client reviewer backdoor; dormant unauthenticated `v3_social` router; SQLite `INSERT OR REPLACE` cascade deletion of `trip_members`; fire-and-forget async PostgreSQL mirroring + `fs.writeFileSync` event-loop blocking; zero client crash reporting; dual-app (`Kith` vs `Roamore`) & 4,453-line God classes |
| **HIGH** | **17** | Hardcoded App Lock recovery key fallback (`KITH-SEC-9921-8842-7719`); plaintext `SharedPreferences` tokens/recovery keys; predictable offline tokens; `recordSettlement` IDOR; unthrottled `/delete-account`; outbox rewrite race condition & `429` sync stall; DIP/MVVM boundary violations; 187 `catch (_) {}` blocks (incl. `SupabaseCloudSync.deleteAccount`); EOL `sqlite3_flutter_libs`; missing `READ_CONTACTS` & ML Kit ProGuard rule; broken/failing widget & `master_*` test suites |
| **MEDIUM** | **16** | Plaintext SQLite & `SecurityLockService` PIN storage without brute-force lockout; missing TLS pinning & `helmet()`; unsalted SHA-256 recovery keys; WS query-string token; N+1 SQLite query & unconditional startup table scans; broad `context.watch` in 3,400–4,450 line views; unstopped `Timer.periodic`; `320dp` `AddExpenseView` overflow |
| **LOW / INFO** | **9** | Hardcoded legacy Supabase anon key; `debugPrint` key logging; `AppConfig` version drift; untuned `ImageCache`; broad Android permissions & `localeFilters` mismatch |

---

## 3. Top 5 Immediate Blockers (Stop-Ship)

1. **Unauthenticated Account Takeover (`server/src/routes/auth_routes.js:134-169`, `lib/data/services/auth_service.dart:465-467`)**: `/api/auth/nirniq` and `/api/auth/google` issue valid session tokens for any `email` in `req.body` without verifying a Google ID token or Supabase JWT, and the client ships a hardcoded `review.nirniq` / `PLAY-REVW` reviewer backdoor.
2. **Backend Database Split-Brain (`server/src/db/database.js:271-531, 726-741, 934-958`)**: Mutations update an in-memory `Map`, synchronously write entire tables via `fs.writeFileSync`, and fire-and-forget async PostgreSQL writes without `PostgresAdapter.transaction()` — risking silent data loss and event-loop stalls.
3. **Client SQLite Cascade Wipe Hazard (`lib/data/services/local_database_service.dart:119, 177, 1344`)**: `INSERT OR REPLACE INTO trips` triggers `ON DELETE CASCADE` on `trip_members` when `PRAGMA foreign_keys = ON`.
4. **Zero Production Observability (`lib/app_bootstrap.dart`, `server/src/server.js:44-50`)**: No Crashlytics/Sentry, no `FlutterError.onError` / `PlatformDispatcher.instance.onError`, and backend `uncaughtException` swallows fatal errors without exiting.
5. **Test & Dependency Health (`pubspec.yaml:59`, `test/widget/*`, `test/chaos_10_member_workflow_test.dart:700`)**: `sqlite3_flutter_libs: ^0.6.0+eol` is end-of-life, 3 widget test files fail to compile, 20+ legacy UI tests fail, and `AddExpenseView` overflows by `21px` at `320dp`.

---

## 4. Audit Report Index

- [ARCHITECTURE-AUDIT.md](file:///e:/PROJECTS/SplitTrip/ARCHITECTURE-AUDIT.md) — Clean Architecture, SOLID, DI, Provider scoping, dual-app separation
- [SECURITY-AUDIT.md](file:///e:/PROJECTS/SplitTrip/SECURITY-AUDIT.md) — OWASP MASVS / Mobile Top 10, Auth, Storage, Network, Backend API & IDOR
- [CODE-QUALITY-AUDIT.md](file:///e:/PROJECTS/SplitTrip/CODE-QUALITY-AUDIT.md) — God classes, swallowed exceptions, dead code, duplication, timers
- [PERFORMANCE-AUDIT.md](file:///e:/PROJECTS/SplitTrip/PERFORMANCE-AUDIT.md) — SQLite & PG architecture, offline sync races, startup, rebuilds, memory
- [TESTING-AUDIT.md](file:///e:/PROJECTS/SplitTrip/TESTING-AUDIT.md) — Test inventory, compile/UI-drift failures, skipping DB tests, mock quality
- [PRODUCTION-READINESS.md](file:///e:/PROJECTS/SplitTrip/PRODUCTION-READINESS.md) — Go/No-Go gate, EOL dependencies, Android manifest/ProGuard, Crashlytics, ops
- [MASTER-REMEDIATION-ROADMAP.md](file:///e:/PROJECTS/SplitTrip/MASTER-REMEDIATION-ROADMAP.md) — Prioritized Phase 0–3 remediation plan
