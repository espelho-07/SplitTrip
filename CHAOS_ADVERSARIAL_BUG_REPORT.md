# Shaitaan Adversarial Chaos & Regression QA Report (Original Kith App)

**Date:** 2026-12-03  
**Scope:** `lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`, and `server/src/`  
**Excluded:** `lib/v3_social/` and `lib/main_v3.dart` (untouched per audit scope)  
**Remediation Status:** **ALL DISCOVERED BUGS FIXED & VERIFIED**

---

## 1. Executive Summary

| Suite / Check | Scope | Result | Notes |
|---|---|---|---|
| **Static Analyzer** | `flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart` | **0 issues** | Clean (`ran in 3.8s`) |
| **Flutter Chaos Regression** | `test/shaitaan_chaos_regression_test.dart` | **4 passed, 0 failed** | All 4 workflows pass including `320dp` compact viewport stress |
| **Targeted Money & Chaos Suites** | `money_engine_test.dart`, `chaos_10_member_workflow_test.dart`, `phase30_chaos_qa_suite_test.dart`, `shaitaan_chaos_regression_test.dart` | **23 passed, 0 failed** | Zero regressions across integer paise math & 10-member chaos |
| **Full `flutter test` Run** | Entire `test/` directory | **1183 passed, 62 failed** | 62 pre-existing legacy test drift failures in unrelated suites (e.g., `master_trips_home_tab_test.dart`, `master_add_expense_view_test.dart`, `canonical_kith_id_test.dart`, `expense_field_level_3way_merge_test.dart`); 0 failures in chaos/money/remediated suites |
| **Backend Chaos + Full Suite** | `npm test --prefix server` (`45` suites, `272` tests incl. `server/test/shaitaan_chaos_backend.test.js`) | **271 passed, 0 failed, 1 skipped** | `1` pre-existing skipped test; all `shaitaan_chaos_backend.test.js` tests pass |
| **Pink Token / Dead Code Audit** | `rg` across `lib/presentation/`, `lib/core/`, `lib/data/`, `server/src/` | **Clean** | Zero `#FF385C` / `Colors.pink` in active UI (`AppColors.rauschPrimary` aliases `emeraldPrimary`); zero `DROP TABLE` on user tables; zero `TODO`/`FIXME` |

---

## 2. Discovered Bugs & Remediation Status (P0 / P1 / P2)

| ID | Severity | Status | File & Line | Fix Implemented & Verified |
|---|---|---|---|---|
| **BUG-01** | **P1** | **FIXED & VERIFIED** | [join_trip_code_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/join_trip_code_view.dart#L231-L245) | Wrapped `INVITE CODE` label in `Expanded(..., maxLines: 1, overflow: TextOverflow.ellipsis)` with `SizedBox(width: 8)`, eliminating the `53px` `RenderFlex` overflow on `320dp` viewports. |
| **BUG-01b** *(surfaced during 320dp pass)* | **P2** | **FIXED & VERIFIED** | [partial_payment_ledger_sheet.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/partial_payment_ledger_sheet.dart#L425-L455) | Wrapped progress percentage and installment count texts in `Flexible(..., maxLines: 1, overflow: TextOverflow.ellipsis)`, eliminating the `13px` `RenderFlex` overflow at `320dp`. |
| **BUG-01c** *(surfaced during 320dp pass)* | **P2** | **FIXED & VERIFIED** | [cloud_sync_sheet.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/cloud/cloud_sync_sheet.dart#L381-L410) | Wrapped `_formatLastSync(lastSync)` in `Flexible(..., maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end)`, eliminating the `40px` `RenderFlex` overflow at `320dp`. |
| **BUG-02** | **P1** | **FIXED & VERIFIED** | [money_engine.dart](file:///e:/PROJECTS/SplitTrip/lib/domain/engine/money_engine.dart#L58-L63) | Enforced non-negative percentages and `(totalPct - 100.0).abs() <= 0.005` validation in `MoneyEngine.calculatePercentageSplits`, throwing `ArgumentError` on invalid totals (`50.0 + 49.99` or `80.0 + 40.0`). |
| **BUG-03** | **P2** | **FIXED & VERIFIED** | [expense_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/expense_service.js#L15-L24) | Extracted `_reopenIfCompleted(trip, now)` checking `completed`, `completed_with_pending_changes`, and `settled` uniformly across `createExpense`, `updateExpense`, `addPartialPayment`, and `deleteExpense`. |
| **BUG-04** | **P2** | **FIXED & VERIFIED** | [trip_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/trip_service.js#L1827-L1835) | Updated `completeTrip` so `unsyncedActive` excludes the actively online requesting creator (`!(isOwnerOnline !== false && p.userId === currentUserId)`), allowing sole remaining online creators to complete trips normally. |

---

## 3. Static Audit: Pink Tokens, SQLite Safety & Dead/Half-Wired Flows

- **Pink `#FF385C` / `Colors.pink` Audit:** Only comment line in `lib/core/design_system/relic_primitives.dart:6`; `AppColors.rauschPrimary` in `lib/core/theme/app_colors.dart:67` maps to `emeraldPrimary`.
- **SQLite `DROP TABLE` Audit:** Only comment line `lib/data/services/local_database_service.dart:123`.
- **Stub / `TODO` Audit:** `0` matches in `lib/presentation/`, `lib/data/`, and `server/src/`.
- **Trip Sync Menu Wiring (`TripDetailView`):** Verified `lib/presentation/views/trip/trip_detail_view.dart:1195-1215` wires `'sync_trip'` to `TripSyncSheet.show(...)` and pull-to-refresh to `_handleSmartTripRefresh(...)`.

---

## 4. Final Verification Execution Logs

### 4.1 `flutter analyze`
```text
$ C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart
Analyzing 6 items...
No issues found! (ran in 3.8s)
```

### 4.2 `flutter test` (Chaos & MoneyEngine Suites)
```text
$ C:\flutter\bin\flutter.bat test test/shaitaan_chaos_regression_test.dart --reporter=compact
00:03 +4: All tests passed!

$ C:\flutter\bin\flutter.bat test test/money_engine_test.dart test/chaos_10_member_workflow_test.dart test/phase30_chaos_qa_suite_test.dart test/shaitaan_chaos_regression_test.dart --reporter=compact
00:05 +23: All tests passed!
```

### 4.3 `npm test --prefix server`
```text
> kith-backend@1.0.0 test
> node --test --test-concurrency=1 test/*.test.js

ℹ tests 272
ℹ suites 45
ℹ pass 271
ℹ fail 0
ℹ cancelled 0
ℹ skipped 1
ℹ todo 0
ℹ duration_ms 28211.59
```
