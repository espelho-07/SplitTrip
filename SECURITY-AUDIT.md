# Security Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Security Audit  
**Standards:** OWASP MASVS & OWASP Mobile Top 10  
**Scope:** `lib/`, `android/`, `server/src/`  
**Severity Tiers:** `CRITICAL` | `HIGH` | `MEDIUM` | `LOW` | `INFORMATIONAL`  

---

## 1. Critical Security Findings

### 1.1 [CRITICAL] [Confirmed] Unauthenticated Account Takeover on `/api/auth/nirniq` and `/api/auth/google`
- **Locations:** `server/src/routes/auth_routes.js:134-169`, `server/src/services/auth_service.js:370-480`
- **Why Problematic:** `POST /api/auth/nirniq` and `POST /api/auth/google` have **no authentication middleware** and **do not verify any Google ID token or Supabase JWT**. They trust `email`, `nirniqId`, `googleId`, `supabaseUserId`, and `currentGuestUserId` directly from `req.body`. Any attacker who knows a victim's email address can call `POST /api/auth/google` with `{"email": "victim@gmail.com"}` and receive a valid session `token` and `recoveryKey` for that victim's account, and can even trigger `currentGuestUserId` migration (`auth_service.js:414-416`).
- **Professional Fix:** Require a cryptographically verified Google ID token (verified server-side via `google-auth-library`) or Supabase access JWT (verified against Supabase JWKS/JWT secret) on both endpoints, and derive `email`, `sub`/`googleId`, and `supabaseUserId` exclusively from verified token claims.

### 1.2 [CRITICAL] [Confirmed] Unauthenticated Hardcoded Reviewer Backdoor in Client
- **Locations:** `lib/data/services/auth_service.dart:465-467, 661-678`
- **Why Problematic:** `recoverUser()` intercepts any recovery input containing `review.nirniq` or `PLAY-REVW` and invokes `loginWithReviewerEmail()`, logging the client into a hardcoded account (`id: 'usr_play_reviewer'`, `recoveryKey: 'KITH-PLAY-REVW'`, `anonymousToken: 'kith_sess_play_reviewer_token'`) without credential verification.
- **Professional Fix:** Remove `loginWithReviewerEmail()` and the `review.nirniq` / `PLAY-REVW` bypass from production builds, or gate behind `kDebugMode` / compile-time flavor flags with server-issued ephemeral credentials.

### 1.3 [CRITICAL] [Potential Risk] Dormant Unauthenticated `v3_social` Router (IDOR, Spoofing, Full Data Dump)
- **Locations:** `server/src/v3_social/social_router.js:27-427` *(currently not mounted in `server/src/app.js`)*
- **Why Problematic:** `createV3SocialRouter` has **zero `authMiddleware`** on all routes (`POST /posts`, `POST /posts/:postId/vote`, `POST /sync`, `POST /trips/join`, `GET /sync/delta`). If mounted in production, any unauthenticated caller could impersonate any `authorId`/`userId`, inject arbitrary trip/expense/settlement/diary mutations, join any trip, and dump all `v3_diary_entries` (including `private_only`) and `v3_trips` via `GET /sync/delta`.
- **Professional Fix:** Enforce `authMiddleware` on all `v3_social` routes, derive `authorId`/`userId` from `req.user.id` (never `req.body`), and scope `GET /sync/delta` and `POST /sync` to trips where `req.user.id` is an authorized member.

---

## 2. High Security Findings

### 2.1 [HIGH] [Confirmed] Hardcoded Fallback Recovery Key in App Lock PIN Reset
- **Location:** `lib/presentation/views/security/app_lock_screen.dart:89`
- **Why Problematic:** `_showRecoveryKeyResetDialog()` sets `final actualKey = authVm.currentUser?.recoveryKey ?? 'KITH-SEC-9921-8842-7719';`. If `currentUser` is null or unhydrated when the lock screen renders, an attacker can reset the 4-digit App Lock PIN using the static hardcoded string `'KITH-SEC-9921-8842-7719'`.
- **Professional Fix:** Fail closed if `authVm.currentUser?.recoveryKey` (and `SecureIdService.getPersistedRecoveryKey()`) is null or empty; never fall back to a hardcoded recovery key.

### 2.2 [HIGH] [Confirmed] Predictable / Non-Cryptographic Offline Session Tokens
- **Locations:** `lib/data/services/auth_service.dart:267, 546, 696, 776`
- **Why Problematic:** Offline fallback paths construct `anonymousToken` deterministically from `secureId`, `accountId`, or `cleanEmail.hashCode.abs()` (e.g., `'kith_sess_${cleanEmail.hashCode.abs()}'`). Dart's `String.hashCode` is non-cryptographic and predictable.
- **Professional Fix:** Generate client-side fallback tokens using a CSPRNG (`Random.secure()`, 32 bytes base64url/hex) and require server-issued cryptographic tokens before authenticating API calls.

### 2.3 [HIGH] [Confirmed] Sensitive Session Token & Recovery Key Stored in Plaintext `SharedPreferences`
- **Locations:** `lib/data/services/local_storage_service.dart:172-178, 198-216`, `lib/data/services/auth_service.dart:404, 435, 560, 749, 1158`
- **Why Problematic:** `LocalStorageService.saveUser()` persists the full `GuestUser.toJson()` (including `anonymousToken`, `recoveryKey`, `email`, `upiId`) into plaintext `SharedPreferences` (`kith_guest_user`). `saveUserToRecoveryVault()` strips `anonymousToken` (`:210-212`) but still stores `recoveryKey` and PII in plaintext `SharedPreferences` (`kith_recovery_vault`).
- **Professional Fix:** Strip `anonymousToken` and `recoveryKey` from `SharedPreferences` payloads and read them exclusively from `FlutterSecureStorage` (`SecureIdService`).

### 2.4 [HIGH] [Confirmed] IDOR / Missing Authorization on `recordSettlement` Client-Supplied `id` Replay
- **Locations:** `server/src/services/settlement_service.js:111-127`, `server/src/routes/trip_routes.js:432-465`
- **Why Problematic:** When a client supplies `id` in `POST /api/trips/:id/settle` or `POST /api/trips/:id/settlements`, `recordSettlement()` looks up `db.get('settlements', id)` and returns `existing` **before** verifying that `existing.tripId === tripId` or that `user.id` is a member of `tripId` / `existing.tripId` (membership is only checked at `:140`).
- **Professional Fix:** Perform trip existence and `authMember` membership checks **before** the `id` idempotency check, and verify `existing.tripId === tripId` before returning `existing`.

### 2.5 [HIGH] [Confirmed] Unauthenticated Account Status Enumeration & Unthrottled Web Deletion Route
- **Locations:** `server/src/routes/auth_routes.js:209-248`, `server/src/routes/web_routes.js:732-741`
- **Why Problematic:**
  1. `POST /api/auth/status` and `GET /api/auth/status` allow unauthenticated callers to enumerate whether any `userId` or `recoveryKey` is `ACTIVE`, `DELETED`, or `NOT_FOUND`.
  2. `POST /delete-account` in `web_routes.js:732` calls `authService.deleteAccountByEmailOrKey(identifier)` **without `recoveryRateLimiter`** (unlike `/api/auth/web-delete-request` at `auth_routes.js:262`), enabling brute-force deletion attempts against `KITH-XXXX-XXXX` recovery keys.
- **Professional Fix:** Require `authMiddleware` on `/api/auth/status`, apply `recoveryRateLimiter` to `web_routes.js` `POST /delete-account`, and return generic non-enumerating responses.

### 2.6 [HIGH] [Potential Risk] Live Production Credentials Present in Local `server/.env` & Weak Keystore Passwords in `android/key.properties`
- **Locations:** `server/.env:11-30`, `android/key.properties:1-4` *(verified via `git ls-files` that neither file is tracked in Git)*
- **Why Problematic:** `server/.env` on disk contains a live Firebase Admin SDK RSA private key (`FIREBASE_PRIVATE_KEY`), `IPO_GURU_API_KEY`, `FINAPI_API_KEY`, and `CRON_SECRET`. `android/key.properties` uses weak passwords (`storePassword=kithpass123`, `keyPassword=kithpass123`).
- **Professional Fix:** Rotate any secrets that may have been exposed outside the production secret manager; use strong, unique keystore passwords injected via CI/CD secrets rather than local `key.properties`.

---

## 3. Medium & Low Security Findings

### 3.1 [MEDIUM] [Confirmed] App Lock State & PIN Hash in Plaintext `SharedPreferences` + No PIN Brute-Force Lockout
- **Locations:** `lib/core/services/security_lock_service.dart:12-16, 48-49, 73-78, 100-102, 170, 176-213, 235, 244, 280-283`
- **Why Problematic:** `kith_vault_pin_hash`, `kith_app_lock_enabled`, and `kith_biometrics_enabled` live in plaintext `SharedPreferences`, `_loadOrCreateDeviceSalt` falls back to `SharedPreferences` if `FlutterSecureStorage` throws (`:74-78`), `verifyPin()` (`:176-213`) has no failed-attempt lockout for a 4-digit PIN (10,000 combinations), and `unlock()` (`:280-283`) is public without internal verification.
- **Professional Fix:** Store PIN hash, salt, and lock state exclusively in `FlutterSecureStorage`, enforce exponential backoff/lockout in `verifyPin()`, and restrict `unlock()`.

### 3.2 [MEDIUM] [Confirmed] Incomplete Session Token Cleanup on Logout / Account Deletion
- **Locations:** `lib/data/services/auth_service.dart:93, 1160, 1198`, `lib/core/services/secure_id_service.dart:110-120`
- **Why Problematic:** `logout()` calls `_secureId.clearSecureIdentity()`, which deletes `_guestIdKey`, `_kithIdKey`, and `_recoveryKeySecure`, leaving `kith_secure_session_token_<accountId>` behind in `FlutterSecureStorage`.
- **Professional Fix:** Delete all `kith_secure_session_token_*` keys inside `clearSecureIdentity()` / `logout()`.

### 3.3 [MEDIUM] [Confirmed] Unencrypted Local SQLite Database (MASVS-STORAGE-1)
- **Locations:** `lib/data/services/local_database_service.dart:88, 96, 171`
- **Why Problematic:** `kith_production_v2.db` is opened with plain `sqlite3.open(dbPath)` without SQLCipher encryption, leaving financial records, personal debts, and `claim_token`s in plaintext on disk.
- **Professional Fix:** Migrate to `sqlcipher_flutter_libs` / encrypted SQLite with a key stored in `FlutterSecureStorage`.

### 3.4 [MEDIUM] [Potential Risk] Missing TLS Certificate Pinning (MASVS-NETWORK-2)
- **Locations:** `android/app/src/main/res/xml/network_security_config.xml:1-9`, `lib/core/network/api_client.dart:17`
- **Why Problematic:** Cleartext HTTP is properly disabled (`cleartextTrafficPermitted="false"`), and `allowBackup="false"` is set (`AndroidManifest.xml:33`), but no `<pin-set>` or SPKI pinning is configured for `splittrip-4es6.onrender.com`.
- **Professional Fix:** Add `<pin-set>` (with backup pin) in `network_security_config.xml` or SPKI pinning in `ApiClient`.

### 3.5 [MEDIUM] [Confirmed] Unsalted SHA-256 Recovery Key Hashing on Backend
- **Location:** `server/src/services/auth_service.js:30-33`
- **Why Problematic:** `_hashKey(key)` uses unsalted SHA-256, making 8-character recovery keys vulnerable to fast offline brute-force if the `users` table leaks.
- **Professional Fix:** Use per-user salted `crypto.scryptSync` or `argon2` (or HMAC-SHA256 with server pepper + per-user salt).

### 3.6 [MEDIUM] [Confirmed] WebSocket Token in URL Query String & Missing Session Expiration Check
- **Locations:** `server/src/realtime/websocket_hub.js:24-41, 110-131`, `server/src/app.js:118`
- **Why Problematic:** `?token=` query string tokens are logged in plaintext by `app.js:118` (`req.originalUrl`) and reverse proxies, and `websocket_hub.js:29, 112` does not check `session.expiresAt` (unlike `auth.js:46`).
- **Professional Fix:** Authenticate WebSockets solely via the post-connect `auth` message frame and enforce `session.expiresAt`.

### 3.7 [MEDIUM] [Confirmed] Missing `helmet` Security Headers & Non-Prod Reviewer Endpoint
- **Locations:** `server/src/app.js:19-23`, `server/src/routes/auth_routes.js:251-259`, `server/src/services/auth_service.js:810-816`
- **Why Problematic:** `app.js` omits `Strict-Transport-Security`, `Content-Security-Policy`, and `Referrer-Policy` headers; `POST /api/auth/reviewer-login` remains active in non-production environments.
- **Professional Fix:** Add `helmet()` in `server/src/app.js` and remove or secret-gate `reviewer-login`.

### 3.8 [LOW] [Confirmed] Hardcoded Legacy Supabase URL/Anon Key & Recovery Key `debugPrint` Logs
- **Locations:** `lib/core/config/supabase_config.dart:17-19`, `lib/data/services/auth_service.dart:474`, `lib/core/services/secure_id_service.dart:54`
- **Why Problematic:** Hardcoded Supabase defaults prevent key rotation without an app release; `debugPrint` logs recovery keys/IDs unless guarded by `kDebugMode`.
- **Professional Fix:** Inject Supabase config via `--dart-define` and guard/redact diagnostic logs with `kDebugMode`.

### 3.9 [INFORMATIONAL] Verified Safe Controls
- **Parameterized SQL:** `server/src/db/postgres_adapter.js` uses `$1, $2` parameterized queries; `server/src/db/database.js:72` only interpolates internal table names.
- **CORS & Rate Limiting:** `server/src/app.js:91-99` restricts production CORS via `CORS_ORIGIN` (defaulting to `false`), and `server/src/middleware/rate_limiter.js` enforces tiered rate limits (note: in-memory only; use Redis if horizontally scaled).
- **Android Manifest:** `android:allowBackup="false"` (`AndroidManifest.xml:33`) and `cleartextTrafficPermitted="false"` (`network_security_config.xml:4`).
