# Full-App Bug, Architecture & Flow Audit Report

**Scope:** Entire repository (`lib/`, `server/`, `supabase/`, `android/`, `test/`) across both the **original Kith app** (`lib/main_prod.dart`, `lib/main_beta.dart`, `lib/app_bootstrap.dart`, `lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`) and the isolated **Roamore / Kith v3 app** (`lib/main_v3.dart`, `lib/v3_social/`).  
**Status:** Static & architectural audit complete. No production code modified in this pass.

---

## Executive Summary

- **Original Kith App:** Core architecture (offline-first SQLite, 4-layer cascade sync, `TripSyncSecurityGuard`, `MoneyEngine`, `AppConfig` `/ipo` isolation, and zero `#FF385C` leftovers) is strong, **but** several critical runtime/data risks remain:
  - `ApiClient.onSessionRevoked` is never wired in `AuthService`, and `refreshSession()` hits `/auth/nirniq` instead of `/auth/google`.
  - `LocalDatabaseService.commitAtomicMutationBatch` has a SQL `NOT IN (SELECT ...)` NULL trap and an `INSERT OR REPLACE INTO trips` cascade-wipe risk on `trip_members`.
  - `confirmSettlementVerification` omits `SettlementRecordedEvent` emission, and `removeMember` / `mergeMembers` / `translateMemberIds` skip `expense_partial_payments`.
  - Multiple `BuildContext` across async gaps, post-`Navigator.pop()` `ScaffoldMessenger`/`GoRouter` calls, and undisposed dialog `TextEditingController`s.
- **Roamore / Kith v3 App & Backend:** Currently **disconnected end-to-end**:
  - `server/src/v3_social/social_router.js` is **never mounted** in `server/src/app.js` (every `/api/v3/social/*` call 404s).
  - `supabase/migrations_v3/20261129000001_v3_social_travel_schema.sql` sits outside `supabase/migrations/` and `server/migrations/` and lacks RLS policies, plus has enum/column mismatches (`hiddenGem` vs `hidden_gem`, `privateOnly` vs `private_only`).
  - `V3SocialLocalStore.init()` marks `_initialized = true` before opening SQLite, locking persistence off if `open` fails.
- **Backend Security & Production Durability:**
  - `server/src/db/db_manager.js` allows `DB_ENGINE=memory` in `NODE_ENV=production` to bypass `DATABASE_URL` and silently fall back to local JSON storage (`database.js` also initializes local storage eagerly at module import).
  - Unauthenticated endpoints exist on `POST /api/app/version`, `POST /api/auth/fcm-token` (IDOR via `req.body.userId`), and `ipo_routes.js` (when `ENABLE_IPO_MODULE=true`).
  - `android/app/proguard-rules.pro` lacks a `-keep` rule for `com.google.mlkit.vision.face.**`, and `android/app/build.gradle.kts` has a debug-signing fallback + hardcoded `"kithpass123"`.

---

## 1. Critical Bugs, Crash Risks & Lifecycle Leaks

### 1.1 `BuildContext` Across `async` Gaps & Post-`Navigator.pop()` Assertions
| File & Line | Root Cause | Concrete Fix |
|---|---|---|
| `lib/presentation/views/payment/payment_verification_dialog.dart:86-95, 142-151` | Calls `Navigator.pop(context, ...)` then `ScaffoldMessenger.of(context).showSnackBar(...)` on the popped dialog's deactivated context. | Capture `final messenger = ScaffoldMessenger.of(context);` before `Navigator.pop(...)` and invoke `messenger.showSnackBar(...)`. |
| `lib/presentation/views/home/widgets/profile_sheet.dart:613-614, 646-647, 666-667, 686-687, 706-707` | Five `ListTile.onTap` handlers call `Navigator.pop(context)` then use the popped sheet's `context` for `context.push(...)` or `InteractiveTutorialSheet.show(context)`. | Capture `final router = GoRouter.of(context);` and parent `Navigator` context before popping. |
| `lib/presentation/views/admin/sections/admin_feature_requests_section.dart:38-49` | `_loadFeatures()` awaits `_service.fetchFeatureRequests()` and calls `setState` in `try`/`catch`/`finally` with no `mounted` check. | Add `if (!mounted) return;` after `await` and guard `catch`/`finally` `setState` calls. |
| `lib/presentation/views/add_expense/add_expense_view.dart:3356-3364` | Awaits `showDatePicker(...)` then calls `setState` without `if (!mounted) return;`. | Guard with `if (picked != null && mounted)`. |
| `lib/presentation/views/trip/qr_scanner_view.dart:258-262` | Awaits `_scannerController.toggleTorch()` then calls `setState` without `mounted` check. | Wrap in `try/catch` and check `if (!mounted) return;`. |
| `lib/presentation/views/trip/trip_detail_view.dart:143, 652` | Passes `context` across async `PaymentVerificationManager.checkAndPrompt(context)` calls without `mounted` guards. | Check `if (!mounted) return;` before/after `await`. |

### 1.2 Undisposed Controllers, Subscriptions & Camera Leaks
- **QR Camera Leak (`lib/presentation/views/trip/qr_scanner_view.dart:86-99`):** `_startOrRestartCamera()` awaits `_scannerController.dispose()` and allocates a new `MobileScannerController` before checking `if (!mounted) return;`. Check `if (!mounted) return;` immediately after `dispose()`.
- **Undisposed Local `TextEditingController`s in Original Kith:**
  - `lib/presentation/views/admin/sections/admin_announcements_section.dart:35-36` (`titleCtrl`, `msgCtrl`)
  - `lib/presentation/views/security/app_lock_screen.dart:85-86` (`keyController`, `newPinController`)
  - `lib/presentation/views/trip/trip_detail_view.dart:406` (`nameController`)
  - `lib/presentation/views/add_expense/receipt_review_view.dart:128-130, 234-237, 352, 986-988`
  - `lib/presentation/views/add_expense/voice_review_view.dart:66, 147-149, 331-332`
  - `lib/presentation/views/payment/payment_methods_view.dart:232-233`
  - `lib/presentation/views/trip/manage_members_view.dart:526`
  - **Fix:** Dispose in `showDialog(...).whenComplete(...)` or encapsulate each dialog in a `StatefulWidget`.
- **Undisposed Local `TextEditingController`s in Roamore v3:**
  - `lib/v3_social/views/profile/profile_v3_view.dart:481-482` (`kithIdCtrl`, `nameCtrl`)
  - `lib/v3_social/views/trip/trips_hub_v3_view.dart:365, 1115` (`codeCtrl`)
  - `lib/v3_social/views/trip/trip_v3_workspace.dart:746, 842-843, 919, 1985-1989`
- **App-Lifetime Static Listeners (`lib/core/widgets/offline_mode_notice_dialog.dart:22, 57-63`):** `_syncResetSub` and `_connResetListener` are only cancelled in `resetSessionForTesting()`; add a production `disposeSessionListeners()` hook.

### 1.3 Unhandled Exceptions & Crash Risks
- **Camera / Torch Crashes (`qr_scanner_view.dart:258-270`, `offline_qr_sync_sheet.dart:847-861, 894`):** `toggleTorch()` and `switchCamera()` lack `try/catch`, and `OfflineQrSyncSheet`'s `MobileScanner` lacks `errorBuilder` and pre-mount camera permission check.
- **Roamore Empty-Members Crash (`lib/v3_social/views/trip/add_trip_item_v3_page.dart:75`):** `widget.trip.members.first.id` throws `StateError` if `members` is empty. Use `firstOrNull?.id ?? ''` and guard submit.
- **Roamore SQLite Initialization & Corrupt Row Crash (`lib/v3_social/data/v3_social_local_store_io.dart:21-34, 303, 370, 458, 572, 593, 631`):** `init()` sets `_initialized = true` before opening SQLite and swallows errors; `load*()` methods call `jsonDecode` without per-row `try/catch`.

### 1.4 Broad `context.watch` Rebuild Bottlenecks
- **`lib/presentation/views/trip/trip_detail_view.dart:247 & 278-286`:** `_buildCascadeSyncCard` calls `context.watch<CascadeOfflineSyncOrchestrator>()` right above a `Selector<CascadeOfflineSyncOrchestrator, ...>`, defeating the `Selector`. Replace line 247 with `context.read<CascadeOfflineSyncOrchestrator>()`.
- **Root `context.watch` (`trip_detail_view.dart:921-923`, `add_expense_view.dart:447-448`, `home_view.dart:387-388`):** Narrow root listeners to `context.select` or push `Consumer`/`Selector` to leaf widgets.
- **Cold Startup (`lib/app_bootstrap.dart:80-85`):** Verified clean—only `LocalStorageService.init()` and `LocalMigrationRunner` run pre-`runApp()`.

---

## 2. End-to-End User Flow & Edge-Case Continuity

### Journey A: Cold Launch → Auth / Kith ID Recovery
1. **Unwired 401 Recovery (`lib/core/network/api_client.dart:13, 248`; `lib/data/services/auth_service.dart:57-71`):** `ApiClient.onSessionRevoked` is never wired in `AuthService`, and `ApiClient` does not retry a 401 request after silent refresh (only `TripRepository.joinTrip` manually calls `ensureValidSession()`).
2. **Wrong Refresh Endpoint (`lib/data/services/auth_service.dart:948` vs `714`):** `refreshSession()` posts to `/auth/nirniq` instead of `/auth/google` and swallows errors (`catch (_) {}`, line 969).
3. **Guest-to-Google Linking (`lib/data/services/auth_service.dart:728-745, 764-782`):** `signInWithNirniq` updates `storage.saveUser` and `persistKithId`, but never calls `_secureId.persistGuestIdentity(user.id, user.recoveryKey)` or `storage.saveUserToRecoveryVault(...)`.
4. **Keystore Corruption (`lib/core/services/secure_id_service.dart:18-23, 86-107`):** `EncryptedSharedPreferences` with `resetOnError: false` can fail permanently with `AEADBadTagException` after Android backup restore; `persistSessionToken`/`getPersistedSessionToken` are unused.

### Journey B: Create Trip → Invite & Join Trip
1. **Unreachable Offline Merge (`lib/data/repositories/trip_repository.dart:1683-1744`):** `on NetworkException { rethrow; }` makes the offline local merge fallback unreachable and never enqueues a merge mutation.
2. **Partial Payments Ignored on Member Remove/Merge/Translate:**
   - `TripRepository.removeMember` (`1522-1549`) and `mergeMembers` (`1632-1658, 1690-1716`) ignore `expense_partial_payments` (`paidByMemberId`) and `paidByMap`.
   - `LocalStorageService.translateMemberIds` (`1310-1350`) skips `item['partialPayments']`.

### Journey C: Daily Expense Loop
1. **Split Rounding & Negative-Split Risk (`lib/domain/engine/money_engine.dart:50-125`):** `calculatePercentageSplits` and `calculateSharesSplits` dump remainder onto the last member using `.round()` without validating negative values or sum > 100%, risking negative `amountInPaise` for the last member. Use largest-remainder allocation.
2. **Receipt OCR Tax/Savings Leak (`lib/domain/engine/receipt_parser_engine.dart:86-127`):** Pass 1 doesn't filter `Total GST` / `Total Savings`; Pass 2 lacks quantity/tax/savings exclusion and omits `\$`.
3. **Voice AI Status Race (`lib/core/services/voice_speech_service.dart:129-133, 264-275`):** `onStatus('done')` overwrites `VoiceInputState.processing` / `cancelled` to `confirmation` even when `cancelListening()` was called or no words were recognized.

### Journey D: Offline → Nearby/QR → Cloud Sync
1. **Composite Deduplication Orphan Mutation (`lib/data/services/sync_service.dart:1681-1727`):** When `_upsertRemoteExpenseIntoStorage` picks a smaller `canonicalId = incomingExpense.id`, pending outbox mutations for `localExpense.id` are not retargeted or tombstoned, causing a duplicate server expense on flush.
2. **401 Quarantine Risk in `flushOutbox` (`lib/data/services/sync_service.dart:2157`):** If `ensureValidSession()` returns `null`, `flushQueue()` can proceed and increment `retryCount` on 401s unless `_isAuthPaused` is enforced.
3. **Verified Working:** `CascadeOfflineSyncOrchestrator` (`459-475`) bypasses local P2P when `!_hasOtherRealDevices`, and `TripSyncSecurityGuard` (`675-838`) validates HMAC-SHA256 and `clientMutationIds`.

### Journey E: Settle Up, UPI & Notifications
1. **Missing EventBus Emission & Zero-Amount Settlement (`lib/data/repositories/expense_repository.dart:868-957`):** `confirmSettlementVerification` never emits `SettlementRecordedEvent(tripId: tripId)` and defaults missing `amountInPaise` to `0`.
2. **Popup Deduplication (`lib/data/services/local_storage_service.dart:1743-1772`):** Verified clean—deduplicates by `id`/`settlementId` and blocks terminal status downgrades.

---

## 3. Disconnected, Unwired, or Orphaned Code Audit

### 3.1 Original Kith Unwired Files (`lib/core/`, `lib/presentation/`)
Not imported anywhere in `lib/` (note: `P2PHardwareService` is also not registered in `app_bootstrap.dart`, forcing `peer_to_peer_guidance_sheet.dart:115` to instantiate a fallback):
- `lib/presentation/views/home/widgets/balances_home_tab.dart`
- `lib/presentation/views/search/kith_search_accordion_view.dart`
- `lib/presentation/views/trip/widgets/expense_detail_loading_sheet.dart`
- `lib/core/widgets/kith_numeric_keypad.dart`, `kith_text_keypad.dart`, `tactile_bottom_sheet.dart`
- `lib/core/nirniq/models/nirniq_legacy_mapping.dart`, `lib/core/nirniq/services/nirniq_identity_service_impl.dart`
- `lib/presentation/controllers/sync_controller.dart`
- `lib/presentation/widgets/offline/offline_status_banner.dart`

### 3.2 Roamore v3 Unwired / Broken Integration
- **`server/src/v3_social/social_router.js` is NOT mounted in `server/src/app.js`** — all Flutter calls to `/api/v3/social/*` (`v3_remote_sync_service.dart:81, 117, 177`) return 404, and `HttpSupabaseV3Transport` sends no `Authorization` header.
- **`V3RemoteSyncService.pullDelta()` & `joinTripByCode()`** (`121-168, 194-240`) drop `diaryEntries`, `moments`, and `posts` returned by the server.
- **Dead v3 UI:** `CreateTripV3Sheet` (`trips_hub_v3_view.dart:875`), `V3DynamicMorphSheet` (`v3_dynamic_morph_sheet.dart:8`), and 4 duplicated "Join Shared Trip" sheets (`trips_hub_v3_view.dart:365, 600, 775, 1110`).

### 3.3 Backend ↔ Flutter Route Mismatches
- **Broken Flutter Call:** `lib/data/services/auth_service.dart:1188` calls `PUT /users/${current.id}/payment-info`, which does not exist in `server/src/` (only `/api/auth/payment` exists).
- **Orphaned Backend Routes:** `GET /api/notifications/unread-count`, `POST /api/trips/:tripId/expenses/settle`, `POST /api/trips/:id/settle`, `GET /api/auth/status`, `POST /api/auth/reviewer-login`, `POST /api/auth/web-delete-request`, `GET /api/auth/upi/:userId`, `PUT /api/personal/budget`, `POST /api/app/version`, and `social_router.js` (`GET /communities`, `POST /posts`, `POST /posts/:postId/vote`).

### 3.4 `#FF385C` Pink & `/api/ipo` Isolation Check
- **Verified Clean:** `0` occurrences of `#FF385C` / `ff385c` across `lib/`, and `/ipo` routes are gated by `AppConfig.enableIpoModule` (`app_router.dart:325-334`).

---

## 4. Schema, Security & Database Parity Check

1. **SQLite `LocalDatabaseService` Traps (`lib/data/services/local_database_service.dart`):**
   - `1397-1403`: `id NOT IN (SELECT json_extract(payload, '$.id') FROM mutation_outbox WHERE trip_id = ?)` evaluates to `UNKNOWN` (deletes 0 rows) if any outbox row lacks `$.id`.
   - `1395, 1451`: `if (incomingIds.isNotEmpty)` skips cleanup when all expenses/settlements are deleted.
   - `148, 1308`: `INSERT OR REPLACE INTO trips` triggers `ON DELETE CASCADE` on `trip_members`.
   - `164, 253, 275, 287`: `REAL` amount columns instead of `INTEGER` paise.
2. **v3 Schema Isolation & Drift:**
   - `supabase/migrations_v3/20261129000001_v3_social_travel_schema.sql` is outside `supabase/migrations/` and `server/migrations/`, and has **no RLS policies** on any of its 13 `v3_*` tables.
   - Enum & column drift: `categoryTag` (`hiddenGem` vs `hidden_gem`), `visibility` (`privateOnly` vs `private_only`), `body_note`/`location_name` vs `notes`/`location_pin`/`privacy`, `v3_communities.tagline` vs `hero_tagline`, `v3_trips.invite_code` `INSERT OR REPLACE` collision risk.
3. **Production `DATABASE_URL` Enforcement (`server/src/db/db_manager.js:59`, `database.js:8, 55, 68-210`):**
   - `DB_ENGINE=memory` in `NODE_ENV=production` bypasses the `DATABASE_URL` check and falls back to local JSON storage (`_initStorage()` also runs eagerly at module import).
   - `hydrateFromPostgres()` only hydrates 8 of 24 tables, and `_mirrorToPostgres()` still swallows errors with `.catch(() => {})` at lines `390, 414, 432, 459, 462`.
4. **Unauthenticated Backend Endpoints (Security / IDOR):**
   - `server/src/routes/version_routes.js:25-42`: `POST /api/app/version` & `/config` have no auth/admin guard.
   - `server/src/routes/auth_routes.js:272-299`: `POST /api/auth/fcm-token` has no `authMiddleware` and accepts `req.body.userId`.
   - `server/src/routes/ipo_routes.js:207, 256, 275, 298`: No `authMiddleware` / ownership check when `ENABLE_IPO_MODULE=true`.
   - `server/src/v3_social/social_router.js:68, 118, 165, 328, 392, 395`: Trusts `req.body.userId`/`authorId` without auth, `new Date(since)` throws 500 on invalid dates, and `payload.vote || 1` breaks un-voting.
5. **Android Release Build (`android/app/proguard-rules.pro:28-34`, `build.gradle.kts:88-103`):**
   - Missing `-keep class com.google.mlkit.vision.face.** { *; }` for R8 release builds.
   - Hardcoded `"kithpass123"` fallback keystore password and debug-signing fallback for release builds.

---

## 5. Prioritized Fix Roadmap (`P0` → `P1` → `P2`)

### Ranked Summary Table

| ID | App | Severity | Category | File & Line | Summary of Issue & Exact Fix |
|---|---|---|---|---|---|
| **P0-1** | Backend | **P0** | Security / Data | `server/src/db/db_manager.js:59`, `database.js:8,55,68-210` | Reject `DB_ENGINE=memory` in `NODE_ENV=production`, defer `_initStorage()`, hydrate all 24 tables, log all `_mirrorToPostgres` errors. |
| **P0-2** | Backend | **P0** | Security / IDOR | `server/src/routes/version_routes.js:25-42`, `auth_routes.js:272-299`, `ipo_routes.js:207-298` | Add admin/auth middleware to `/api/app/version`, `POST /api/auth/fcm-token` (derive `userId` from JWT), and `/api/ipo/*` user routes. |
| **P0-3** | Kith | **P0** | SQLite / Data | `lib/data/services/local_database_service.dart:148,1308,1395-1451` | Fix `NOT IN (SELECT ...)` NULL trap (`IS NOT NULL`), handle empty incoming IDs, replace `INSERT OR REPLACE INTO trips` with `ON CONFLICT DO UPDATE`. |
| **P0-4** | Kith | **P0** | Auth / Session | `lib/data/services/auth_service.dart:57-71,728-782,948`, `api_client.dart:13,248` | Wire `apiClient.onSessionRevoked` + 401 single-retry, fix `/auth/nirniq` → `/auth/google` in `refreshSession()`, re-anchor `SecureIdService` on linking. |
| **P0-5** | Kith | **P0** | Sync / Dedup | `lib/data/services/sync_service.dart:1681-1727,2157` | Retarget/tombstone pending outbox mutations when `canonicalId != localExpense.id`; pause auth on 401 without incrementing `retryCount`. |
| **P0-6** | Roamore + Backend | **P0** | Wiring / Schema | `server/src/app.js`, `social_router.js:291,395`, `supabase/migrations_v3/20261129000001_v3_social_travel_schema.sql` | Mount `social_router.js` with `authMiddleware`, move v3 SQL into `supabase/migrations/` with RLS, fix snake_case enums & `since` date validation. |
| **P1-1** | Kith | **P1** | Lifecycle / Crash | `payment_verification_dialog.dart:86-95,142-151`, `profile_sheet.dart:613-707`, `qr_scanner_view.dart:86-99,258-270`, `offline_qr_sync_sheet.dart:847-894` | Capture `ScaffoldMessenger`/`GoRouter` before `Navigator.pop`, add `mounted` checks & `try/catch` around `MobileScanner` torch/camera, add `errorBuilder`. |
| **P1-2** | Kith | **P1** | Domain / Math | `lib/domain/engine/money_engine.dart:50-125`, `receipt_parser_engine.dart:86-127`, `voice_speech_service.dart:129-133,264-275` | Use largest-remainder allocation in `%`/shares splits, exclude tax/savings/discount lines + add `\$` in OCR, guard `VoiceSpeechService.onStatus` race. |
| **P1-3** | Kith | **P1** | Trip / Settlement | `trip_repository.dart:1522-1744`, `local_storage_service.dart:1310-1350`, `expense_repository.dart:868-957` | Fix unreachable `mergeMembers` offline fallback, include `partialPayments` in remove/merge/translate, emit `SettlementRecordedEvent` in `confirmSettlementVerification`. |
| **P1-4** | Kith | **P1** | Keystore / Route | `lib/core/services/secure_id_service.dart:18-23,86-107`, `auth_service.dart:1188` | Recover from `AEADBadTagException` in `SecureIdService`, persist `anonymousToken`, fix `/users/:id/payment-info` → `/auth/payment`. |
| **P1-5** | Roamore | **P1** | Crash / SQLite | `add_trip_item_v3_page.dart:75`, `v3_social_local_store_io.dart:21-34,112,303-631`, `v3_remote_sync_service.dart:81-240` | Guard `members.firstOrNull`, fix `_initialized` flag + per-row `jsonDecode` `try/catch` in `V3SocialLocalStore`, attach Bearer token & parse `diaryEntries`/`moments`. |
| **P1-6** | Android | **P1** | Release Build | `android/app/proguard-rules.pro:28-34`, `android/app/build.gradle.kts:88-103` | Add ML Kit Face `-keep` rule; fail release builds if keystore is missing instead of debug-signing fallback. |
| **P2-1** | Kith + Roamore | **P2** | Performance / Leaks | `trip_detail_view.dart:247,406,921`, `add_expense_view.dart:447`, `admin_announcements_section.dart:35`, `app_lock_screen.dart:85`, `profile_v3_view.dart:481`, `trips_hub_v3_view.dart:365` | Remove redundant `context.watch` above `Selector`, narrow root watchers, and dispose all dialog/sheet `TextEditingController`s. |
| **P2-2** | Kith + Roamore + Backend | **P2** | Dead Code | `lib/core/widgets/kith_*`, `balances_home_tab.dart`, `kith_search_accordion_view.dart`, `trips_hub_v3_view.dart:875`, orphaned backend routes | Prune or wire unreferenced views/widgets/routes and consolidate duplicated v3 join-trip modals. |

---

### Recommended Fix Batches (Dependency-Ordered)

1. **Batch A — Backend Security & Production Durability (`P0-1`, `P0-2`)**
   - Enforce `DATABASE_URL` in `db_manager.js` / `database.js`, hydrate remaining tables, log PG mirror errors, and lock down `/api/app/version`, `/api/auth/fcm-token`, and `/api/ipo/*`.
2. **Batch B — Kith SQLite, Auth & Sync Integrity (`P0-3`, `P0-4`, `P0-5`, `P1-4`)**
   - Fix `LocalDatabaseService.commitAtomicMutationBatch` (`NOT IN` NULL trap + `ON CONFLICT` for `trips`), wire `onSessionRevoked` + `refreshSession()` `/auth/google` + `SecureIdService` recovery, and retarget orphan outbox mutations on composite dedup.
3. **Batch C — Kith Domain, Lifecycle & Crash Hardening (`P1-1`, `P1-2`, `P1-3`)**
   - Fix post-pop context & `MobileScanner` error handling, `MoneyEngine` largest-remainder splits, OCR tax/savings filtering, `VoiceSpeechService` state race, `partialPayments` member propagation, and `SettlementRecordedEvent` emission.
4. **Batch D — Roamore v3 End-to-End Wiring & Android Release Hardening (`P0-6`, `P1-5`, `P1-6`)**
   - Mount `social_router.js` with auth, promote v3 migration with RLS + enum parity, harden `V3SocialLocalStore` + `V3RemoteSyncService`, and add ML Kit Face ProGuard rules + strict release signing.
5. **Batch E — Rebuild Performance, Controller Cleanup & Dead-Code Pruning (`P2-1`, `P2-2`)**
   - Fix `context.watch` bottlenecks, dispose all modal/dialog controllers, and remove confirmed dead files/routes.
