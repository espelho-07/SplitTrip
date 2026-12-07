# Kith Security, Code Quality & Penetration Audit Report

**Scope:** Original Kith app (`lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`, and `server/src/`).  
**Excluded:** `lib/v3_social/` and `lib/main_v3.dart` (untouched).

---

## 1. Cloudflare Security Audit Lens (API, Auth, Secrets, Transport & Input Hardening)

| Severity | File & Line | Exploit / Bug Description | Status |
| :--- | :--- | :--- | :--- |
| **P1 High** | `server/src/services/settlement_service.js:415-421, 562-564` | **Settlement Re-Vote / Lock Bypass:** `confirmSettlement` and `disputeSettlement` previously allowed a receiver or creator to overwrite an already-confirmed (`isSettled: true`) or already-disputed settlement. | **Fixed** (enforced `409 SETTLEMENT_ALREADY_LOCKED` after authorization checks; preserves `disputed -> confirmed` resolution). |
| **P1 High** | `server/src/config/env.js:62-75` | **Production `TOKEN_SECRET` Fallback:** Previously fell back to `'kith_secure_dev_secret_2026_deterministic'` even when `NODE_ENV === 'production'`. | **Fixed** (fail-fast `Error` on startup when `NODE_ENV === 'production'`, non-test-runner, and `TOKEN_SECRET` is unset). |
| **P1 High** | `server/src/services/expense_service.js:321`, `server/src/services/settlement_service.js:129` | **Unsafe Large Integer Paise Acceptance:** Used `Number.isInteger()` instead of `Number.isSafeInteger()`, allowing values `> Number.MAX_SAFE_INTEGER` (discovered during Strix Test 5). | **Fixed** (switched both validations to `Number.isSafeInteger()`). |
| **P2 Medium** | `lib/core/services/security_lock_service.dart:66-205` | **Weak Static PIN Salt:** Previously used static string prefix `'kith_salt_$pin'` with a single SHA-256 pass. | **Fixed** (migrated to PBKDF2-HMAC-SHA256 with 100,000 iterations, per-device 16-byte `Random.secure()` salt stored in `FlutterSecureStorage`, constant-time comparison, and transparent legacy hash auto-migration). |

### Verified Controls (Pass)
- **Database Fail-Fast (`server/src/db/db_manager.js:59-65`):** Fails fast in `NODE_ENV === 'production'` (unless `DB_ENGINE === 'memory'`) when `DATABASE_URL` is missing.
- **CORS, Rate Limiting & Route Auth (`server/src/app.js:92-99, 162-201`, `server/src/routes/trip_routes.js:22`):** Production CORS restrictions, tiered rate limiters (`authLimiter`, `mutationLimiter`, `readLimiter`), and `authMiddleware` enforced on protected routes (`/api/users/me`, `/api/account`, `/api/settlements/pending`, and all trip routes).
- **Parameterized SQL (`server/src/db/database.js`):** PostgreSQL mirror queries use parameterized `$1, $2` placeholders.
- **Encrypted P2P/QR Sync (`lib/data/sync/trip_sync_security_guard.dart:184, 233, 250, 524-570, 778-825`):** Per-trip HMAC-SHA256 + 12-byte `Random.secure()` nonce + Encrypt-then-MAC (`sha256` ciphertext hash + constant-time HMAC check before decryption).
- **Secure Token Storage (`lib/core/services/secure_id_service.dart:18`):** Uses `FlutterSecureStorage`.

---

## 2. Alibaba Open Code Reviewer Lens (Financial Math, Offline Sync & Architecture)

| Severity | File & Line | Finding / Verification | Status |
| :--- | :--- | :--- | :--- |
| **Pass** | `lib/domain/engine/money_engine.dart:12-209` | Integer paise arithmetic (`~/`, `%`) distributes rounding remainders deterministically; `double` is restricted to percentage input parsing (`money_engine.dart:52, 58`) and legacy `.round()` fallbacks (`deterministic_ledger_reconciler.dart:148`, `hisab_reconciliation.dart:139`). | **Verified** |
| **Pass** | `lib/data/services/sync_service.dart:62-70` | Explicit `OutboxStatus` state machine (`PENDING -> IN_FLIGHT -> ACKED`) paired with server-side `clientMutationId` idempotency. | **Verified** |
| **Pass** | `lib/presentation/views/trip/*.dart` | Zero `"Pay via UPI"`, `"Mark Paid"`, or `"Record Cash"` buttons remain in `Payments & History` (paying/settling lives in `Settle Up`). | **Verified** |

---

## 3. Strix Pentest Simulation Lens

### Backend Adversarial Suite (`server/test/security_and_strix_audit.test.js` — 8/8 Passed)
1. **IDOR (Virtual Member Creation):** Non-creator `POST /api/trips/:tripId/members` with `isVirtual: true` -> `403`.
2. **IDOR (Custody Hijack):** Non-custodian `PATCH /api/trips/:tripId/expenses/:expenseId/custody` -> `403`; former custodian after transfer -> `403`.
3. **Settlement Re-Vote Lock:** Re-confirming or disputing a `confirmed` settlement, or re-disputing a `disputed` settlement -> `409 SETTLEMENT_ALREADY_LOCKED`.
4. **Auth & Active-Trip Name Lock:** Unauthenticated `DELETE /api/account` -> `401`; non-member `/leave` -> `403`; `PATCH /api/users/me` rename during active trip -> `409`.
5. **Malformed / Overflow Paise Payloads:** `-100`, `0`, `12.5`, `NaN`, `Number.MAX_SAFE_INTEGER + 100` -> `400`.
6. **Replay Storm Idempotency:** Duplicate `clientMutationId` on expenses and settlements returns the existing single record.
7. **SQLi Payload Handling:** `"Goa'; DROP TABLE trips; --"` and `"Nil' OR '1'='1"` stored verbatim as literal strings without injection.
8. **Production `TOKEN_SECRET` Guard:** `NODE_ENV=production` with empty `TOKEN_SECRET` exits non-zero on startup.

### Flutter Security & Math Suite (`test/security_and_code_review_audit_test.dart` — 2/2 Passed)
1. **`MoneyEngine` Invariants:** Odd paise equal splits, uneven percentage splits, and advance payment proration preserve exact integer totals.
2. **`TripSyncSecurityGuard` Tamper Resistance:** Rejects wrong secrets, forged HMAC signatures, tampered ciphertexts (before decryption), and empty/virtual `senderId` values.

---

## 4. Verification Command Summary

- **`npm test --prefix server`:** `300 passed, 1 skipped, 0 failed` (across 57 suites, including `server/test/security_and_strix_audit.test.js`).
- **`C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart`:** `No issues found!`.
- **`C:\flutter\bin\flutter.bat test test/security_and_code_review_audit_test.dart test/account_isolation_and_security_hardening_test.dart test/active_trip_name_lock_and_payment_routing_test.dart test/advance_custody_and_transfer_test.dart`:** `12/12 passed`.
