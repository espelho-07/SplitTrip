# Flutter Skills 360° Architecture, Performance, UI/UX, State & Reliability Audit Report

**Repository:** `e:\PROJECTS\SplitTrip` (Original Kith + isolated `lib/v3_social/` / `lib/main_v3.dart`)  
**Skills Source:** `https://github.com/ariaramin/flutter-skills.git` (installed into `.agent/skills/`, temporary clone cleaned up)  
**Date:** 2026-12-07  

---

## 1. Installed Skills Inventory (`72` Skills Loaded from `ariaramin/flutter-skills`)

All 72 skills were installed into `.agent/skills/` and inspected:

1. **Architecture, Design Patterns & Engineering Foundations (8):**
   `senior-flutter-architecture`, `senior-mobile-architecture`, `flutter-production-engineering`, `flutter-expert-tips`, `flutter-mobile-development`, `flutter-plugin-style-architecture`, `flutter-dart-package-engineering`, `shvets-design-patterns`
2. **State, Equality, Codegen & DI (5):**
   `dart-flutter-equatable-engineering`, `freezed-production-engineering`, `hydrated-bloc`, `flutter-get-it-injectable-dependency-injection`, `dart-meta`
3. **Navigation, Deep Links & URLs (3):**
   `flutter-go-router-engineering`, `flutter-app-links-deep-link-engineering`, `flutter-url-launcher-engineering`
4. **UI Performance, Jank, Memory & Concurrency (8):**
   `flutter-ui-performance-engineering`, `flutter-performance-jank-optimization`, `flutter-memory-leak-engineering`, `flutter-concurrency-memory-performance`, `flutter-squadron-concurrency-engineering`, `flutter-image-performance`, `flutter-caching-engineering`, `mobile-api-caching`
5. **Animations, Motion, Media & Design Systems (12):**
   `flutter-animations-production-engineering`, `flutter-motion-engineering`, `lottie-flutter`, `rive-flutter`, `flutter-confetti-engineering`, `flutter-skeletonizer-engineering`, `flutter-svg-engineering`, `flutter-design-system-from-design-md`, `figma-to-flutter-expert`, `html-to-flutter`, `react-to-flutter`, `flutter-pro-image-editor-engineering`
6. **Persistence, Storage & Backend SDKs (7):**
   `flutter-drift-persistence-engineering`, `flutter-hive-persistence-engineering`, `flutter-path-provider-production-storage`, `flutter-supabase-engineering`, `flutter-firebase-core-engineering`, `flutter-firebase-analytics`, `flutter-firebase-messaging`
7. **Networking & Native/FFI/Camera/Scanner Plugins (12):**
   `flutter-dio-engineering`, `flutter-dio-cache-interceptor-engineering`, `dart-flutter-ffi-systems-engineering`, `camerawesome-flutter`, `document-camera-frame`, `document-scan-flutter`, `flutter-doc-scanner`, `flutter-image-picker-production-engineering`, `flutter-local-notifications-production-engineering`, `flutter-permission-handler-engineering`, `flutter-pinput`, `flutter-share-plus-engineering`, `flutter-video-player-production-engineering`, `flutter-webview-production-engineering` *(14 total across networking/plugins)*
8. **Security, Hardening, Build, Lints, Logging & Testing (15):**
   `flutter-application-security-engineering`, `flutter-app-hardening-reverse-engineering`, `flutter-secure-storage-security-engineering`, `flutter-production-build-release`, `mobile-app-shrinking-and-release-optimization`, `flutter-multi-environment`, `flutter-lints-static-analysis-engineering`, `flutter-production-logging`, `flutter-sentry-engineering`, `flutter-app-icon-engineering`, `flutter-native-splash-engineering`, `test-before-deploy`, `dart-args-production-cli`, `persian-number-utility`

*(Total verified: 72 skills in `.agent/skills/`.)*

---

## 2. Fixes Applied During This Audit (Both Tracks Strictly Isolated)

| Track | Status | File & Line | Fix Applied & Skill Basis |
| :--- | :---: | :--- | :--- |
| **Original Kith** | **FIXED** | `lib/data/services/local_database_service.dart:1342-1368` | Replaced `INSERT OR REPLACE INTO trips` with `INSERT INTO trips (...) VALUES (...) ON CONFLICT(id) DO UPDATE SET ...`. Prevents SQLite `PRAGMA foreign_keys = ON` + `ON DELETE CASCADE` on `trip_members` from wiping members during trip metadata updates (`senior-flutter-architecture`, `flutter-production-engineering`). |
| **Original Kith** | **FIXED** | `lib/data/services/local_database_service.dart:2585-2615` | Removed dead `SELECT display_name FROM users WHERE id = ? LIMIT 1;` query that threw and swallowed `SQLiteException` on every cold start because no `users` table exists in `LocalDatabaseService` (`flutter-production-engineering`). |
| **Original Kith** | **FIXED** | `lib/presentation/views/security/app_lock_screen.dart:89-99` | Removed hardcoded fallback recovery key `'KITH-SEC-9921-8842-7719'`; now fails closed with a user snackbar when `currentUser?.recoveryKey` is null/empty (`flutter-application-security-engineering`, `flutter-app-hardening-reverse-engineering`). |
| **Original Kith** | **FIXED** | `lib/presentation/views/security/app_lock_screen.dart:183-336` | Wrapped the keypad `Column` in `LayoutBuilder` + `SingleChildScrollView` + `ConstrainedBox` + `IntrinsicHeight`, eliminating a `7.0px` `RenderFlex` bottom overflow on compact screens (`flutter-ui-performance-engineering`). |
| **Original Kith** | **FIXED** | `lib/core/services/secure_id_service.dart:54, 110-136` | Guarded `debugPrint` with `if (kDebugMode)` (avoiding guest ID leakage in release logs), added `_safeDelete` helper so `Future.wait` never leaks unhandled `MissingPluginException`, and cleared `kith_secure_session_token_*` keys in `clearSecureIdentity()` (`flutter-secure-storage-security-engineering`). |
| **Original Kith** | **FIXED** | `lib/core/logging/diagnostic_logger.dart:175-190`, `lib/app_bootstrap.dart:73-102, 422-429` | Added `DiagnosticLogger.logUnhandledError()`, wired `FlutterError.onError` and `PlatformDispatcher.instance.onError` in `bootstrapAndRunKithApp`, bounded `imageCache.maximumSizeBytes` to `64 << 20` (64 MB), and stopped `SyncService.stopPeriodicSync()` on `_KithAppState.dispose()` (`flutter-production-engineering`, `flutter-production-logging`, `flutter-image-performance`, `flutter-memory-leak-engineering`). |
| **Isolated `v3_social`** | **FIXED** | `lib/main_v3.dart:1-38` | Wired `FlutterError.onError`, `PlatformDispatcher.instance.onError`, and `PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20` inside `main()` while keeping zero imports from Original Kith (`flutter-production-engineering`, `flutter-image-performance`). |
| **Android Build** | **FIXED** | `android/app/proguard-rules.pro:31-36` | Added `-keep class com.google.mlkit.vision.face.** { *; }` so R8 release builds do not strip ML Kit Face Detection (`flutter-production-build-release`, `mobile-app-shrinking-and-release-optimization`). |
| **Regression Tests** | **FIXED** | `test/flutter_skills_audit_regressions_test.dart` | Added 3 regression tests verifying `ON CONFLICT DO UPDATE` member preservation, `DiagnosticLogger.logUnhandledError`, and `AppLockScreen` fail-closed recovery + zero-overflow layout (`test-before-deploy`). |

---

## 3. Skill-by-Skill Audit Findings (`PASS` / `FIXED` / `RECOMMENDED`)

### A. Architecture, State & DI Skills
- **`senior-flutter-architecture` / `senior-mobile-architecture` / `flutter-production-engineering`:**
  - **PASS:** Original Kith (`lib/main_prod.dart`, `lib/main_beta.dart`, `lib/app_bootstrap.dart`) and `lib/v3_social/` (`lib/main_v3.dart`) remain strictly isolated with zero cross-imports. `MoneyEngine` (`lib/domain/engine/money_engine.dart`) and `BalanceEngine` (`lib/domain/engine/balance_engine.dart`) enforce integer `paise` math.
  - **RECOMMENDED:**
    - Extract `NotificationService` implementation (`lib/domain/services/notification_service.dart:3-5`) out of `domain/` into `data/services/`, and remove `package:flutter/material.dart` from `lib/domain/enums/expense_category.dart:1` and `lib/domain/enums/trip_lifecycle.dart:1`.
    - Remove direct `data/` and `core/network/` imports and fallback service instantiation from UI views (`lib/presentation/views/trip/trip_detail_view.dart:38-48, 1103-1118`, `lib/presentation/views/sync/offline_synchronization_sheet.dart:176-199`, `lib/presentation/views/trip/widgets/settlement_sheet.dart:20-22`).
    - Decompose oversized God files (`trip_detail_view.dart` 4,453+ lines, `sync_service.dart` 3,856 lines, `add_expense_view.dart` 3,409+ lines, `settlement_sheet.dart` 3,017 lines, `v3_social_controller.dart` 2,345 lines, `trip_v3_workspace.dart` 2,616 lines).
- **`flutter-go-router-engineering` / `flutter-app-links-deep-link-engineering`:**
  - **PASS:** `AndroidManifest.xml:47-84` scopes `https://kith.app/join` (`autoVerify="true"`), `kith://`, and `kithv3://` cleanly.
  - **RECOMMENDED:** Move screen-scoped ViewModels (`CreateTripViewModel`, `JoinTripViewModel`, `AddExpenseViewModel`, `Admin*ViewModel`) from root `MultiProvider` (`lib/app_bootstrap.dart:324-400`) into route-scoped `GoRouter` `pageBuilder` providers.
- **`flutter-get-it-injectable-dependency-injection` / `freezed-production-engineering` / `dart-flutter-equatable-engineering` / `hydrated-bloc` / `flutter-dio-*` / `flutter-drift-*` / `flutter-hive-*`:**
  - **PASS (N/A — Repo Convention):** App uses `Provider` + `ChangeNotifier`, `http`, `sqlite3`, and `SharedPreferences`. Per `senior-flutter-architecture`, project conventions are preserved rather than forcing unnecessary package migrations.
- **`shvets-design-patterns` / `dart-meta` / `flutter-expert-tips`:**
  - **PASS:** Repositories (`TripRepository`, `ExpenseRepository`, `UserRepository`) and 4-layer `CascadeOfflineSyncOrchestrator` follow Facade/Strategy separation cleanly.

### B. Rendering Performance, Memory, Concurrency & Media Skills
- **`flutter-ui-performance-engineering` / `flutter-performance-jank-optimization`:**
  - **FIXED:** `AppLockScreen` layout overflow (`app_lock_screen.dart:183-336`).
  - **RECOMMENDED:**
    - Replace broad root-level `context.watch` in `trip_detail_view.dart:1212-1214` and `add_expense_view.dart:448-449` with `context.read` + targeted `Selector` / `context.select` widgets.
    - Convert eager `ListView(children: [...])` calls (`add_expense_view.dart:890, 1323, 1731`, `trips_home_tab.dart:107, 636`, `notifications_view.dart:442, 548`, `settlement_sheet.dart:929, 1468`) to `ListView.builder` with `ValueKey`s.
    - Fix the `21px` `RenderFlex` overflow in `AddExpenseView` at `320dp` width caught by `test/chaos_10_member_workflow_test.dart:700, 709`.
- **`flutter-memory-leak-engineering`:**
  - **FIXED:** Wired `SyncService.stopPeriodicSync()` into `_KithAppState.dispose()` (`lib/app_bootstrap.dart:422-429`).
  - **PASS:** Widget `AnimationController`, `TextEditingController`, `ScrollController`, `FocusNode`, `PageController`, `TabController`, and `StreamSubscription` fields have matching `.dispose()`/`.cancel()` calls and `mounted` guards across async gaps.
- **`flutter-image-performance` / `flutter-caching-engineering` / `mobile-api-caching`:**
  - **FIXED:** Set `PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20` in both `lib/app_bootstrap.dart` and `lib/main_v3.dart`.
  - **RECOMMENDED (`lib/v3_social/`):** `SmartGalleryScanner.queryAssetsInRange` (`lib/v3_social/engine/smart_gallery_scanner.dart:117-135`) sequentially awaits full-res `asset.file` and `latlngAsync()` for up to 150 assets, and `OnDeviceFaceClusterer.clusterTripMedia` (`lib/v3_social/engine/on_device_face_clusterer.dart:182-220`) runs ML Kit `FaceDetector` sequentially without thumbnail downscaling. Switch to `thumbnailDataWithSize` / bounded concurrency.
- **`flutter-concurrency-memory-performance` / `flutter-squadron-concurrency-engineering`:**
  - **RECOMMENDED:** Gate SQLite startup scans (`local_database_service.dart:114-490`, `PRAGMA user_version`) so warm launches and WorkManager wakeups do not re-scan/decode every expense on the UI isolate; optimize `SyncService.startPeriodicSync` (`sync_service.dart:781-794`) to query `SELECT COUNT(*)` instead of decoding all `raw_json` blobs every 15s; acquire `'__outbox_queue__'` lock in `enqueueMutation` (`sync_service.dart:1012`) and `applyRemoteP2PMutation` (`sync_service.dart:1726`).
- **`flutter-animations-production-engineering` / `flutter-motion-engineering` / `lottie-flutter` / `rive-flutter` / `flutter-confetti-engineering` / `flutter-skeletonizer-engineering` / `flutter-svg-engineering`:**
  - **PASS:** Custom relic/motion primitives (`KithSegmentedControl`, `KithMotionDurations`) use `RepaintBoundary` and compositor transforms (`AnimatedPositioned`, `AnimatedScale`, `AnimatedSwitcher`).

### C. Security, Persistence, Build & Observability Skills
- **`flutter-application-security-engineering` / `flutter-app-hardening-reverse-engineering`:**
  - **FIXED:** Removed hardcoded `AppLockScreen` recovery key fallback (`app_lock_screen.dart:89-99`).
  - **RECOMMENDED (CRITICAL/HIGH):**
    - Remove client reviewer backdoor `review.nirniq` / `PLAY-REVW` (`lib/data/services/auth_service.dart:465-467, 661-678`) from production builds.
    - Replace deterministic `hashCode`-based offline fallback tokens (`auth_service.dart:267, 546, 696, 776`) with `Random.secure()` CSPRNG tokens.
    - Strip `anonymousToken` and `recoveryKey` from plaintext `SharedPreferences` (`local_storage_service.dart:172-216`) and move `SecurityLockService` PIN hash/salt/enabled state exclusively to `FlutterSecureStorage` with brute-force lockout (`security_lock_service.dart:12-16, 176-213`).
    - Enforce server-side Google ID token / Supabase JWT verification on `POST /api/auth/nirniq` and `POST /api/auth/google` (`server/src/routes/auth_routes.js:134-169`).
    - Encrypt local SQLite (`local_database_service.dart:88, 96`) with `sqlcipher_flutter_libs` (replacing EOL `sqlite3_flutter_libs: ^0.6.0+eol` in `pubspec.yaml:59`) and add TLS `<pin-set>` in `network_security_config.xml`.
- **`flutter-secure-storage-security-engineering`:**
  - **FIXED:** `SecureIdService.clearSecureIdentity()` now clears `kith_secure_session_token_*` keys safely without leaking `Future.wait` `MissingPluginException`s (`lib/core/services/secure_id_service.dart:110-136`).
- **`flutter-supabase-engineering`:**
  - **RECOMMENDED:** `SupabaseCloudSync.deleteAccount()` (`lib/core/services/supabase_cloud_sync.dart:454-527`) has 11 consecutive `catch (_) {}` blocks and returns `true` unconditionally; track and surface deletion errors.
- **`flutter-production-logging` / `flutter-sentry-engineering` / `flutter-firebase-*`:**
  - **FIXED:** Wired `FlutterError.onError` and `PlatformDispatcher.instance.onError` to `DiagnosticLogger.logUnhandledError` in `lib/app_bootstrap.dart` and `lib/main_v3.dart`.
  - **RECOMMENDED:** Integrate `firebase_crashlytics` or `sentry_flutter` so fatal crashes and non-fatal sync errors upload in release builds.
- **`flutter-production-build-release` / `mobile-app-shrinking-and-release-optimization` / `flutter-multi-environment` / `flutter-permission-handler-engineering`:**
  - **FIXED:** Added `com.google.mlkit.vision.face.**` ProGuard keep rule (`android/app/proguard-rules.pro:34`).
  - **PASS:** `prod` (`com.nirniq.kith`) and `beta` (`com.nirniq.kith.beta`) flavors, release signing guard, and `cleartextTrafficPermitted="false"` are configured.
  - **RECOMMENDED:** Upgrade `sqlite3_flutter_libs: ^0.6.0+eol`, add `<uses-permission android:name="android.permission.READ_CONTACTS"/>` if `kith_contacts_service.dart:37` is kept, re-enable `checkReleaseBuilds = true` (`android/app/build.gradle.kts:140-144`), and align `localeFilters` (`build.gradle.kts:52`) with all 13 app locales.
- **`flutter-lints-static-analysis-engineering` / `test-before-deploy`:**
  - **PASS (Production Code):** `0` analyzer issues across all of `lib/`.
  - **RECOMMENDED (`test/`):** Repair or archive 3 uncompilable Airbnb-era widget test files (`test/widget/airbnb_design_system_test.dart`, `test/widget/airbnb_motion_and_micro_interactions_test.dart`, `test/widget/flagship_ui_and_motion_test.dart`), migrate stale `test/master_*` / `test/ux_redesign_responsive_test.dart` copy assertions to `Key`s, and investigate `test/v3_social/cinematic_recap_and_wrapped_test.dart` (`YearlyWrappedCurator` pre-existing failure).

---

## 4. Final Verification Results (Post-Edit)

- **Static Analysis (Both Tracks + New Regression Test):**
  `C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart lib/v3_social lib/main_v3.dart test/flutter_skills_audit_regressions_test.dart`
  -> **0 issues found (`No issues found!`, exit code 0)**
- **Flutter Regression & E2E Suites (Post-Edit):**
  1. `test/flutter_skills_audit_regressions_test.dart` + `test/session_refresh_and_rate_limit_guard_test.dart` + `test/account_delete_session_recovery_test.dart` + `test/join_trip_preview_and_code_lookup_test.dart`: **12/12 passed (exit code 0)**
  2. `test/seven_member_trip_chaos_e2e_test.dart` + `test/five_member_trip_full_scenario_test.dart` + `test/offline_trip_completion_sync_test.dart` + `test/member_name_no_hex_fallback_test.dart` + `test/leave_trip_and_creator_cartoon_test.dart` + `test/trip_delete_lifecycle_and_cartoon_test.dart` + `test/app_update_and_security_audit_test.dart`: **25/25 passed (exit code 0)**
  3. `test/v3_social/`: **51/52 passed, 1 pre-existing failure** (`test/v3_social/cinematic_recap_and_wrapped_test.dart` — `YearlyWrappedCurator`).
- **Node.js Backend Suite (`npm test --prefix server`):**
  -> **312 tests across 63 suites: 311 passed, 0 failed, 1 skipped** (`postgres_concurrency_two_session.test.js` skipped when `DATABASE_URL` is unset).
