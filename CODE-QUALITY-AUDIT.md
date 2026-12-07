# Code Quality Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Audit  
**Scope:** `lib/`, `server/src/`, `analysis_options.yaml`  
**Severity Tiers:** `CRITICAL` | `HIGH` | `MEDIUM` | `LOW` | `INFORMATIONAL`  

---

## Static Analysis Baseline

- `flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart`: **0 issues** (`No issues found!`).
- Full-repo `flutter analyze`: **38 issues**, all in `test/` (**0 issues** in `lib/`): compile errors in `test/widget/airbnb_design_system_test.dart`, `test/widget/airbnb_motion_and_micro_interactions_test.dart`, `test/widget/flagship_ui_and_motion_test.dart`, plus unused imports/lints in 8 test files.

---

## Findings

### 1. [CRITICAL] [Confirmed] Extreme God Classes / Oversized Source Files
- **Locations (`lib/`):**
  - `lib/presentation/views/trip/trip_detail_view.dart` — **4,453+ lines**
  - `lib/data/services/sync_service.dart` — **3,856 lines**
  - `lib/presentation/views/add_expense/add_expense_view.dart` — **3,409+ lines**
  - `lib/presentation/views/trip/widgets/settlement_sheet.dart` — **3,017 lines**
  - `lib/v3_social/views/trip/trip_v3_workspace.dart` — **2,616 lines**
  - `lib/data/services/local_database_service.dart` — **2,470 lines**
  - `lib/v3_social/state/v3_social_controller.dart` — **2,345 lines**
  - `lib/data/services/p2p_sync_service.dart` — **2,284 lines**
  - `lib/data/repositories/trip_repository.dart` — **2,274 lines**
- **Locations (`server/src/`):**
  - `server/src/services/trip_service.js` — **2,351 lines**
  - `server/src/services/expense_service.js` — **1,547 lines**
  - `server/src/services/auth_service.js` — **1,077 lines**
- **Why Problematic:** Monolithic files >2,000–4,400 lines combine UI layout, business logic, networking, and persistence in single classes, drastically increasing cognitive load, merge conflicts, and regression risk.
- **Professional Fix:** Decompose `TripDetailView` into tab/header sub-widgets and coordinators; split `SyncService` into `OutboxQueue`, `SyncTransport`, and `ConflictResolver`; split `V3SocialController` by bounded context (`V3FeedController`, `V3TripController`, `V3MediaController`).

### 2. [HIGH] [Confirmed] Widespread Swallowed Exceptions & Silent Failures (187 in `lib/`, 10 in `server/src/`)
- **Locations:**
  - `lib/core/services/supabase_cloud_sync.dart:454, 461, 467, 473, 482, 489, 496, 503, 509, 515, 521, 523-527` (11 consecutive `try { ... } catch (_) {}` blocks in `deleteAccount()`, followed by `debugPrint('Successfully purged...')` and `return true;` even if every deletion failed)
  - `lib/data/services/auth_service.dart:123, 129, 173, 176` (17 empty `catch (_) {}` blocks across `auth_service.dart`)
  - `lib/data/services/sync_service.dart:774` (17 empty `catch (_) {}` blocks across `sync_service.dart`)
  - `lib/data/services/local_database_service.dart:2632` (13 empty `catch (_) {}` blocks across `local_database_service.dart`, including swallowing the broken `SELECT display_name FROM users` query at `:2595`)
  - `lib/presentation/views/payment/payment_methods_view.dart:130, 136, 144, 147` (entire `_persistUpis()` wrapped in `catch (_) {}`, silently dropping persistence failures)
  - `lib/app_bootstrap.dart:443, 454, 458, 463` (silently swallows lifecycle sync errors)
  - `server/src/db/database.js:530, 739`, `server/src/realtime/websocket_hub.js:36, 400, 415`, `server/src/services/auth_service.js:675, 981`, `server/src/services/trip_service.js:1072`
- **Why Problematic:** Silent `catch (_) {}` blocks mask data loss, failed GDPR/account deletions (`deleteAccount()` falsely returning `true`), failed UPI saves, and broken SQL queries.
- **Professional Fix:** Log all caught errors with structured context (`DiagnosticLogger` / server logger), track per-step success in `deleteAccount()` instead of returning `true` unconditionally, and surface persistence errors to the UI.

### 3. [HIGH] [Confirmed] Dead / Disabled Production Features Short-Circuited Behind `// ignore: dead_code`
- **Locations:**
  - `lib/presentation/views/add_expense/add_expense_view.dart:851-858` (Receipt Scan tab unconditionally returns `_buildFeatureWorkingOnItCard(..., featureTitle: 'Receipt Scan')` showing `'COMING SOON'` at `:783`, followed by `// ignore: dead_code`)
  - `lib/presentation/views/add_expense/add_expense_view.dart:1282-1289` (Voice AI tab unconditionally returns `_buildFeatureWorkingOnItCard(..., featureTitle: 'Voice AI')`, followed by `// ignore: dead_code`)
- **Why Problematic:** Hundreds of lines of unreachable OCR and Voice UI code remain compiled in production behind `// ignore: dead_code`, while users encounter dead-end "COMING SOON" tabs.
- **Professional Fix:** Gate unfinished tabs behind `FeatureFlags` so disabled tabs are hidden rather than rendering dead-end placeholders, or remove unreachable code if deprecated.

### 4. [MEDIUM] [Confirmed] Duplicated Orchestration & Modal Boilerplate
- **Locations:**
  - `lib/presentation/views/trip/trip_detail_view.dart:1103-1118` vs `lib/presentation/views/sync/offline_synchronization_sheet.dart:176-199` (duplicated fallback construction of `CascadeOfflineSyncOrchestrator`, `BleGattSyncLayer`, and `NearbyLanAutoLayer`)
  - `lib/v3_social/views/trip/trips_hub_v3_view.dart:366-450, 600-685, 775-830` (repeated dialog/error-state boilerplate across three modal builders)
- **Why Problematic:** Duplicated wiring and modal validation increase maintenance cost and drift risk.
- **Professional Fix:** Centralize `CascadeOfflineSyncOrchestrator` creation in `app_bootstrap.dart` and extract shared modal/form components.

### 5. [MEDIUM] [Potential Risk] Unstopped Background `Timer.periodic` & Long-Lived Service Timers
- **Locations:**
  - `lib/data/services/sync_service.dart:781-801` (`_periodicSyncTimer` started in `lib/app_bootstrap.dart:259`; `stopPeriodicSync()` at `:796` is never wired into `Provider.dispose` or `KithApp.dispose` at `lib/app_bootstrap.dart:312, 422-425`)
  - `lib/data/services/p2p_sync_service.dart:1227, 1241` (`_beaconTimer`, `_cleanupTimer`)
- **Why Problematic:** Timers on root `Provider.value` services can outlive hot restarts, tests, or sign-out transitions unless explicitly cancelled.
- **Professional Fix:** Wire `dispose` callbacks for services in `app_bootstrap.dart` and stop periodic timers on logout and `KithAppState.dispose()`.

### 6. [INFORMATIONAL] Widget Controller Disposal & `mounted` Guard Hygiene
- Automated inspection of `_fields` (`AnimationController`, `TextEditingController`, `ScrollController`, `FocusNode`, `PageController`, `TabController`, `StreamSubscription`) across `lib/` confirmed matching `.dispose()`/`.cancel()` calls in defining files, and spot-checked async gaps (`add_expense_view.dart:136, 197`, `trip_detail_view.dart:677, 866, 900, 949, 1129`, `admin_users_section.dart:61, 100`, `walkthrough_view.dart:43`) properly check `mounted`/`context.mounted`.
