# Testing Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Audit  
**Scope:** `test/`, `integration_test/`, `server/test/`, `test_reports/`  
**Severity Tiers:** `CRITICAL` | `HIGH` | `MEDIUM` | `LOW` | `INFORMATIONAL`  

---

## 1. Test Inventory & Baseline Verification

- **Flutter Unit & Widget Tests (`test/`):** **249** Dart test files across root `test/` and subdirectories (`admin`, `core/design_system`, `core/nirniq`, `offline`, `unit`, `v3_social`, `widget`).
- **Physical Integration Tests (`integration_test/physical/`):** **15** test files. Latest physical report (`test_reports/latest/summary.md:23-24`, `test_reports/latest/failure_details.md:3-8`) shows `SCENARIO_G` (UDP discovery) and `SCENARIO_H` (TCP/HTTP transfer) **BLOCKED** due to single-device test execution.
- **Backend Tests (`server/test/`):** **71** JS test files executed via `node --test --test-concurrency=1 test/*.test.js` (`server/package.json:8`). Latest observed run: **312 tests across 63 suites — 311 passed, 0 failed, 1 skipped**.
- **Pillar 1–4 Flutter Regression Run:** **77/77 passed** across the 16 Pillar 1–4 suites.
- **Full Repo `flutter analyze`:** **38 issues**, all inside `test/` (**0 issues** in `lib/`).

---

## 2. Findings

### 2.1 [HIGH] [Confirmed] Broken / Uncompilable Legacy Design System Widget Tests
- **Locations:**
  - `test/widget/airbnb_design_system_test.dart:15-30, 34-41, 61, 70, 89-91, 97`
  - `test/widget/airbnb_motion_and_micro_interactions_test.dart:188-191`
  - `test/widget/flagship_ui_and_motion_test.dart:26-34, 340-341`
- **Why Problematic:** These suites fail `flutter analyze` and fail to compile because they reference removed `AppRadius` members (`hairline`, `inset`, `button`, `mapCard`, `card`, `sheet`, `modal`, `pill`), removed widgets (`KithSearchBar`, `KithCategoryItem`, `KithCategoryScroller`), and removed `KithNavItem` named parameters (`isCenterBrandMark`, `customIcon`). They also assert outdated hex colors that no longer match `lib/core/theme/app_colors.dart:67-93`. As a result, `flutter test` across the full `test/` tree cannot pass cleanly.
- **Professional Fix:** Archive/delete obsolete Airbnb-era tests or update them to current `AppColors`, `AppRadius`, and `KithNavItem` (`lib/core/widgets/kith_components.dart:1268`) APIs.

### 2.2 [HIGH] [Confirmed] Widespread UI-Copy Drift Failures in `test/master_*` and `test/ux_redesign_responsive_test.dart`
- **Locations:**
  - `test/master_add_expense_view_test.dart:112` (`Found 0 widgets with text "Scan Receipt"`)
  - `test/master_expenses_page_redesign_test.dart:117` (`Found 0 widgets with text "Where to next?"`)
  - `test/master_dark_theme_test.dart:104` (`Found 0 widgets with text "Balances"`)
  - `test/master_trips_home_tab_test.dart:125, 136, 144, 223` (`"Where to next?"`, `"No trips yet"`, `"Your Trips"` missing)
  - `test/ux_redesign_responsive_test.dart:205, 251, 294, 333, 514` (`"Balances"`, `"Total Trip Spend"`, `"Scan Receipt"`, `"Past trips"` missing, plus layout/assertion failures)
- **Why Problematic:** Tests couple directly to mutable UI copy instead of `Key`s or localization tokens, creating noisy chronic failures (14 failed in `master_*`, 6 failed in `ux_redesign_responsive_test.dart`) that mask real regressions.
- **Professional Fix:** Migrate assertions to semantic `Key`s and localization getters on current screens (`AddExpenseView`, `TripsHomeTab`, `TripDetailView`, `ProfileHomeTab`) and remove superseded `master_*` duplicates.

### 2.3 [MEDIUM] [Confirmed] 320dp Compact Viewport Overflow Caught by `chaos_10_member_workflow_test.dart`
- **Locations:** `test/chaos_10_member_workflow_test.dart:700, 709`
- **Why Problematic:** Scenario 10 fails with `FlutterError: A RenderFlex overflowed by 21 pixels on the right` when rendering `AddExpenseView` at `320dp` width.
- **Professional Fix:** Fix the `Row` overflow in `AddExpenseView` using `Expanded`/`Flexible`/`Wrap` and re-run `chaos_10_member_workflow_test.dart`.

### 2.4 [MEDIUM] [Confirmed] PostgreSQL Concurrency Test Silently Skips When `DATABASE_URL` Is Unset
- **Location:** `server/test/postgres_concurrency_two_session.test.js:6-24` (`t.skip(...)` at `:10, 22`)
- **Why Problematic:** The two-session PostgreSQL concurrency/commit-order test is skipped whenever `SUPABASE_DB_URL`/`PG_URL`/`DATABASE_URL` is missing, meaning real PostgreSQL transaction/lock bugs are not caught by default `npm test`.
- **Professional Fix:** Provision an ephemeral PostgreSQL service in CI and fail (rather than skip) when `CI=true` and `DATABASE_URL` is absent.

### 2.5 [MEDIUM] [Confirmed] Heavy Mock/Fake Reliance, Missing Platform Channel Stubs & Shallow OCR Tests
- **Locations:**
  - `test/` (`354` occurrences of `MockClient|mockito|Fake|expect(true, isTrue)`)
  - `test/master_add_expense_view_test.dart`, `test/ux_redesign_responsive_test.dart` (emit repeated `MissingPluginException` for `path_provider` and `flutter_secure_storage`)
  - `test/unit/services/receipt_scanner_service_test.dart:24-61` (only tests non-existent/empty files and deletion, not ML Kit OCR extraction)
- **Why Problematic:** Missing plugin channel stubs cause tests to fall back to degraded error paths; OCR tests do not validate actual receipt parsing integration.
- **Professional Fix:** Standardize `path_provider` and `flutter_secure_storage` mocks in a shared `test/test_helper.dart` and add fixture-backed OCR parser integration tests.

### 2.6 [INFORMATIONAL] Strong Coverage in Core Ledger, Auth, Offline Sync & Server Modules
- Dedicated regression suites exist for session refresh/rate-limit guard (`session_refresh_and_rate_limit_guard_test.dart`), account deletion (`account_delete_session_recovery_test.dart`), join trip (`join_trip_preview_and_code_lookup_test.dart`), 7-member chaos E2E (`seven_member_trip_chaos_e2e_test.dart`, `server/test/seven_member_chaos.test.js`), UPI settlements, P2P discovery, and DB migrations (`server/test/migration_integrity.test.js`).
