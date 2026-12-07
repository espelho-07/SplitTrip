# Architecture Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Audit  
**Scope:** `lib/`, `server/src/`  
**Severity Tiers:** `CRITICAL` | `HIGH` | `MEDIUM` | `LOW` | `INFORMATIONAL`  

---

## Executive Summary of Architecture Findings

The Kith application (`lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`) exhibits a solid foundation in offline-first persistence, SQLite WAL usage, and explicit P2P/cloud sync separation. However, the codebase has accumulated severe architectural debt:
1. **Dual-app coexistence** (`Kith` vs `Roamore` / `v3_social`) in a single repository and `pubspec.yaml`.
2. **Layer boundary violations** where `domain/` imports `data/` and `flutter/material.dart`, and `presentation/views/` directly import `data/repositories/` and `data/services/`, bypassing ViewModels.
3. **Oversized God classes** (`trip_detail_view.dart` at 4,453+ lines, `sync_service.dart` at 3,856 lines, `add_expense_view.dart` at 3,409+ lines, `settlement_sheet.dart` at 3,017 lines, `trip_service.js` at 2,351 lines).
4. **Root-scoped ViewModels** that keep screen-level state alive for the entire app lifetime.

---

## Findings

### 1. [CRITICAL] [Confirmed] Dual-App Coexistence in One Repository (`Kith` vs `Roamore` / `v3_social`)
- **Locations:**
  - `lib/main_v3.dart:10-35` (`KithV3App`, title `'Roamore'`, isolated `V3SocialController`)
  - `lib/v3_social/` (`state/v3_social_controller.dart`, `views/`, `data/`, `engine/`, `models/`, `services/`, `theme/`)
  - `lib/main.dart:1-6`, `lib/main_prod.dart:5-8`, `lib/main_beta.dart:5-8` -> `lib/app_bootstrap.dart:68-405`
  - `server/src/v3_social/social_router.js:27-427`
- **Why Problematic:** `lib/v3_social/` has **0 imports** from the rest of `lib/` outside `lib/main_v3.dart` and `lib/v3_social/`. It maintains its own parallel SQLite cache (`V3SocialLocalStore`), sync service (`V3RemoteSyncService`), theme (`V3Palette`), and hardcoded traveler profile (`lib/v3_social/state/v3_social_controller.dart:79-86` `'Darpan Parmar'` / `'KITH-DARPAN-09'` / `'darpan@okicici'`). Shipping both in one package inflates build/analysis scope, duplicates domain/sync logic, and risks accidental coupling or dead-code drift.
- **Professional Fix:** Extract `v3_social` into a separate workspace package or dedicated repository/branch if actively developed, or archive/remove it if deprecated.

### 2. [HIGH] [Confirmed] Domain Layer Violates Dependency Inversion Principle (DIP)
- **Locations:**
  - `lib/domain/services/notification_service.dart:3-5` (imports `../../core/network/api_client.dart`, `../../core/network/realtime_client.dart`, `../../data/services/local_storage_service.dart`)
  - `lib/domain/enums/expense_category.dart:1` (imports `package:flutter/material.dart`)
  - `lib/domain/enums/trip_lifecycle.dart:1` (imports `package:flutter/material.dart`)
- **Why Problematic:** Clean Architecture requires `domain/` to be pure Dart with zero dependencies on `data/`, `core/network/`, or Flutter UI (`material.dart`). Coupling domain services to concrete `ApiClient` and `LocalStorageService` prevents unit testing domain rules without infrastructure mocks and violates DIP.
- **Fix:** Move `NotificationService` implementation to `lib/data/services/` while keeping an abstract interface in `lib/domain/services/`. Move `Color`/`IconData` UI extensions for `ExpenseCategory` and `TripLifecycle` into `lib/presentation/` or `lib/core/theme/`.

### 3. [HIGH] [Confirmed] Presentation Views Directly Depend on Data Layer & Bypass ViewModels
- **Locations:**
  - `lib/presentation/views/trip/trip_detail_view.dart:38-48, 75-76, 861, 890, 3004-3075` (imports `TripRepository`, `ExpenseRepository`, `LocalStorageService`, `BleDiscoveryService`, `P2PSyncService`, `SyncService`, `BleGattSyncLayer`, `NearbyLanAutoLayer`, `ApiClient`, `ConnectivityService`, `CascadeOfflineSyncOrchestrator`; calls `expenseRepo.getExpenses`, `syncPendingVerifications`, `recordSettlement`, `submitSettlementProof`, `confirmSettlementVerification`, `disputeSettlementVerification` directly inside UI callbacks)
  - `lib/presentation/views/trip/widgets/settlement_sheet.dart:20-22, 34` (imports `ExpenseRepository`, `UserRepository`, `LocalStorageService`, `NotificationService`)
  - `lib/presentation/views/home/home_view.dart:8-17` (imports `core/network/*` and `data/*`)
  - `lib/presentation/views/payment/payment_methods_view.dart:13, 118-147` (reads/writes `LocalStorageService` directly to serialize and persist UPI JSON)
- **Why Problematic:** Violates Single Responsibility and MVVM separation. Business logic, network/sync orchestration, and repository mutations live inside UI widgets, making them hard to test and risking state divergence between ViewModels and direct repository calls.
- **Fix:** Expose all trip, settlement, sync, and payment operations through dedicated ViewModel methods (`TripDetailViewModel`, `PaymentMethodsViewModel`) and remove all `data/` and `core/network/` imports from `lib/presentation/views/`.

### 4. [HIGH] [Confirmed] Direct Service Instantiation Inside UI Widgets (Broken DI)
- **Locations:**
  - `lib/presentation/views/sync/offline_synchronization_sheet.dart:176-199` (when `CascadeOfflineSyncOrchestrator` is null in Provider, widget directly instantiates `BleDiscoveryService()`, `P2PSyncService(...)`, `ConnectivityService(...)`, `BleGattSyncLayer(...)`, `NearbyLanAutoLayer(...)`, `CascadeOfflineSyncOrchestrator(...)`)
  - `lib/presentation/views/trip/trip_detail_view.dart:1103-1118` (widget directly instantiates fallback `CascadeOfflineSyncOrchestrator`, `BleGattSyncLayer`, `NearbyLanAutoLayer`)
  - `lib/presentation/views/add_expense/add_expense_view.dart:196` (instantiates `LocationService()` directly inside `State`)
- **Why Problematic:** Bypasses dependency injection, creates duplicate unmanaged service instances (with their own `ConnectivityService` / BLE adapters), and breaks widget testability.
- **Fix:** Always provide `CascadeOfflineSyncOrchestrator` and `LocationService` via the DI container / `Provider` in `app_bootstrap.dart` and remove fallback service construction from UI widgets.

### 5. [MEDIUM] [Confirmed] Screen-Scoped ViewModels Registered as App-Lifetime Root Singletons
- **Locations:**
  - `lib/app_bootstrap.dart:324-400` (`MultiProvider` at app root instantiates `HomeViewModel`, `TripDetailViewModel`, `CreateTripViewModel`, `JoinTripViewModel`, `AddExpenseViewModel`, and all 5 `Admin*ViewModel`s)
- **Why Problematic:** Screen-scoped ViewModels (`CreateTripViewModel`, `JoinTripViewModel`, `AddExpenseViewModel`, `Admin*ViewModel`) are never disposed on route pop, retaining state and listeners for the entire app session and requiring manual state reset (`init`/`initForEdit`) instead of clean lifecycle scoping.
- **Fix:** Scope screen-specific ViewModels to their `GoRouter` route `pageBuilder` via route-level `ChangeNotifierProvider`, keeping only true app-wide state (`AuthViewModel`, `ThemeViewModel`, `LocaleViewModel`, `CurrencyViewModel`, `HomeViewModel`) at the root.

### 6. [MEDIUM] [Confirmed] Dead / Unused Modules in `lib/`
- **Locations:**
  - `lib/core/nirniq/` (10 files across `config/`, `models/`, `repositories/`, `services/` — **0 references** outside `lib/core/nirniq/`)
  - `lib/presentation/controllers/sync_controller.dart` (**0 references** anywhere in `lib/`)
- **Why Problematic:** Unused abstractions add cognitive load and create ambiguity around which auth/sync path is authoritative.
- **Fix:** Remove `lib/core/nirniq/` and `lib/presentation/controllers/sync_controller.dart` if superseded by `AuthService` and `CascadeOfflineSyncOrchestrator`/`SyncService`.

### 7. [LOW] [Confirmed] Hardcoded Version Drift Between `AppConfig` and `pubspec.yaml`
- **Locations:**
  - `lib/core/config/app_config.dart:60` (`static const String appVersion = '2.0.25';`)
  - `pubspec.yaml:19` (`version: 2.0.26+4029`)
- **Why Problematic:** Hardcoded app version constants drift from actual release metadata.
- **Fix:** Read runtime version dynamically via `package_info_plus` or `--dart-define`.
