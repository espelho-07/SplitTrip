# Kith Release Safety, Database Migration & Security Audit Report

**Scope:** Original Kith app (`lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`, `server/src/`, and `android/`).  
**Excluded:** `lib/v3_social/` and `lib/main_v3.dart` (untouched).

---

## 1. App Update & Zero-Data-Loss Upgrade Audit

| Severity | File & Line | Finding / Risk | Status |
| :--- | :--- | :--- | :--- |
| **P0 Critical** | `lib/data/services/local_database_service.dart:338-348` | **v1/v2 `mutation_outbox` Upgrade Crash:** `CREATE INDEX IF NOT EXISTS idx_mutation_outbox_trip_status ON mutation_outbox(trip_id, status)` failed with `no such column: trip_id` on legacy v1/v2 SQLite databases lacking newer outbox columns. | **Fixed** (added idempotent `_addColumnIfMissing` guards for `mutation_type`, `trip_id`, `user_id`, `entity_id`, `idempotency_key`, `client_mutation_id`, `error` before index creation). |
| **P1 High** | `lib/data/services/local_database_service.dart:143-185, 229` | **v1/v2 `trips`, `trip_members` & `expenses` Missing Upgrade Columns:** Legacy tables lacked `_addColumnIfMissing` for `trips.completed_at`, `trips.completed_by`, `trips.is_deleted_by_creator`, `trip_members.is_claimed`, `trip_members.is_virtual`, `trip_members.status`, `trip_members.claim_token`, `trip_members.merged_into_member_id`, and `expenses.revision`. | **Fixed** (added idempotent `PRAGMA table_info` + `ALTER TABLE ... ADD COLUMN` checks; zero `DROP TABLE` or `DELETE` on upgrade). |
| **Pass** | `server/src/db/db_manager.js:34-65`, `server/migrations/` | **PostgreSQL & Render Persistence Guard:** `NODE_ENV=production` (when `DB_ENGINE !== 'memory'`) strictly requires `DATABASE_URL` and runs idempotent SQL migrations (`009_trip_completed_at.sql`, `010_trip_deletion_lifecycle.sql`) on startup. | **Verified** |
| **Pass** | `lib/core/network/api_client.dart`, `lib/data/services/auth_service.dart`, `server/src/middleware/rate_limiter.js` | **Seamless Legacy Session Upgrade:** Concurrent `401` responses coalesce into 1 silent refresh (`POST /api/auth/refresh`) with 1-minute tiered auth windows (`60s`), preventing `660s` lockouts. | **Verified** |

---

## 2. Multi-Skill Security & Code Quality Audit (Cloudflare + Alibaba + Strix)

| Lens | File & Line | Control / Finding | Status |
| :--- | :--- | :--- | :--- |
| **Cloudflare** | `android/app/src/main/AndroidManifest.xml:33` | `android:allowBackup="false"` enforced to prevent ADB/cloud backup extraction of local SQLite/app state. | **Verified** |
| **Cloudflare** | `lib/core/services/security_lock_service.dart:66-205` | PIN hashing uses PBKDF2-HMAC-SHA256 (`100,000` iterations) + per-device 16-byte `Random.secure()` salt in `FlutterSecureStorage` with constant-time comparison and legacy auto-migration. | **Verified** |
| **Cloudflare** | `server/src/db/database.js`, `server/src/services/notification_service.js` | Parameterized `$1, $2` PostgreSQL queries; left/virtual members excluded from notifications; completed-trip notifications auto-purged after 7 days. | **Verified** |
| **Alibaba** | `lib/domain/engine/money_engine.dart:12-209` | Integer `paise` math (`~/`, `%`) with exact remainder distribution and 0-paisa drift. | **Verified** |
| **Strix** | `test/app_update_and_security_audit_test.dart`, `server/test/upgrade_and_security_audit.test.js` | Simulated v1/v2 SQLite upgrade with active trip + partial expense + pending outbox, cross-trip `TripSyncSecurityGuard` secret isolation, cross-trip IDOR (`403`), `" xk6png "` normalization, and `Nil` virtual name preservation. | **Verified** |

---

## 3. Verification Summary

- **`flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart`:** **No issues found!**
- **`flutter test test/app_update_and_security_audit_test.dart`:** **2/2 passed**
- **`npm test --prefix server`:** **310 passed, 1 skipped, 0 failed** across 62 suites.
