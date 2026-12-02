# Shaitaan Adversarial Chaos & Regression QA Report (Original Kith App)

**Date:** 2026-12-03  
**Scope:** `lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`, and `server/src/`  
**Excluded:** `lib/v3_social/` and `lib/main_v3.dart` (untouched per audit scope)

---

## 1. Executive Summary

| Suite / Check | Scope | Result | Notes |
|---|---|---|---|
| **Static Analyzer** | `flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart` | **0 issues** | Clean (`ran in 3.6s`) |
| **Flutter Chaos Regression** | `test/shaitaan_chaos_regression_test.dart` (4 chaos test groups) | **3 passed, 1 failed** | `Workflow 12` caught a real `RenderFlex overflowed by 53 pixels on the right` in `JoinTripCodeView` at `320dp` |
| **Backend Chaos + Full Suite** | `npm test --prefix server` (`45` suites, `272` tests incl. `server/test/shaitaan_chaos_backend.test.js`) | **271 passed, 0 failed, 1 skipped** | `1` pre-existing skipped test; `4/4` new `shaitaan_chaos_backend.test.js` tests pass |
| **Pink Token / Dead Code Audit** | `rg` across `lib/presentation/`, `lib/core/`, `lib/data/`, `server/src/` | **Clean** | Zero `#FF385C` / `Colors.pink` in active UI (`AppColors.rauschPrimary` aliases `emeraldPrimary`); zero `DROP TABLE` on user tables; zero `TODO`/`FIXME` |

**Overall Readiness Assessment:** Core money math (`MoneyEngine`, `BalanceEngine`, `SettlementEngine`), cryptographic sync envelope verification (`TripSyncSecurityGuard`), account deletion (`DELETE /api/account` -> `VIRTUAL_CONVERTED`), and server idempotency are solid, **but 4 concrete P1/P2 bugs were exposed** that should be fixed before production release.

---

## 2. Discovered Bugs & Edge-Case Flaws (Ranked P0 / P1 / P2)

| ID | Severity | Area | File & Line | Repro Steps | Actual vs Expected | Recommended Fix |
|---|---|---|---|---|---|---|
| **BUG-01** | **P1** | Compact Viewport UI (`320dp`) | [join_trip_code_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/join_trip_code_view.dart#L231-L278) | Open `JoinTripCodeView` on a `320dp` wide screen (e.g., iPhone SE 1st-gen / split-screen Android) via `test/shaitaan_chaos_regression_test.dart:273`. | **Actual:** `FlutterError: A RenderFlex overflowed by 53 pixels on the right.`<br>**Expected:** Zero layout overflow at `320dp`. | Wrap the `INVITE CODE` label in `Expanded` / `Flexible` and/or use `Wrap` on `Row`s inside `JoinTripCodeView` so narrow screens never overflow. |
| **BUG-02** | **P1** | Financial Split Validation | [money_engine.dart](file:///e:/PROJECTS/SplitTrip/lib/domain/engine/money_engine.dart#L50-L84) | Call `MoneyEngine.calculatePercentageSplits(totalPaise: 10000, percentages: {'m1': 50.0, 'm2': 49.99})` or `{'m1': 80.0, 'm2': 40.0}`. | **Actual:** Does not validate that percentages sum to `100.0` (±epsilon); silently assigns `totalPaise - accumulatedPaise` to the last member (producing **negative** paise if prior percentages exceed 100%).<br>**Expected:** Throw `ArgumentError` when percentages deviate from `100%` beyond tolerance or produce negative allocations. | Validate `(sumPct - 100.0).abs() <= 0.01` and `allocated >= 0` inside `calculatePercentageSplits`, or enforce caller-side validation before persisting. |
| **BUG-03** | **P2** | Trip Lifecycle State Machine | [expense_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/expense_service.js#L672-L674), [L1211-L1213](file:///e:/PROJECTS/SplitTrip/server/src/services/expense_service.js#L1211-L1213), [L1339-L1341](file:///e:/PROJECTS/SplitTrip/server/src/services/expense_service.js#L1339-L1341) | 1. Force-complete a trip (`lifecycleState = 'completed_with_pending_changes'`).<br>2. Update an expense, add a partial payment, or delete an expense. | **Actual:** `createExpense` (line 300) checks `completed \|\| completed_with_pending_changes \|\| settled` and reopens the trip to `active`, but `updateExpense`, `addPartialPayment`, and `deleteExpense` only check `completed \|\| settled`, leaving the trip stuck in `completed_with_pending_changes` after financial edits.<br>**Expected:** Consistent lifecycle reopening across all expense mutations. | Extract a shared `_reopenIfCompleted(trip, now)` helper checking all three terminal states (`completed`, `completed_with_pending_changes`, `settled`). |
| **BUG-04** | **P2** | Trip Completion Guard | [trip_service.js](file:///e:/PROJECTS/SplitTrip/server/src/services/trip_service.js#L1827-L1835) | 1. Creator creates a trip and another member deletes their account (`VIRTUAL_CONVERTED`).<br>2. Creator calls `POST /api/trips/:id/complete` with `{}` without a prior sync heartbeat. | **Actual:** Returns `400 Bad Request` (`Cannot complete trip normally: one or more participants have un-synced changes`) because the creator's own `syncStatus !== 'synced'`.<br>**Expected:** Either document `forceComplete: true` clearly in client UI or treat the online requesting creator as synced for the completion call. | Exclude the requesting `currentUserId` (who is actively online making the `/complete` request) from the `unsyncedActive` check when `isOwnerOnline !== false`. |

---

## 3. Static Audit: Pink Tokens, SQLite Safety & Dead/Half-Wired Flows

- **Pink `#FF385C` / `Colors.pink` Audit:**
  - `rg -n "FF385C|Colors\.pink" lib/presentation/ lib/core/` matched **only** a comment in `lib/core/design_system/relic_primitives.dart:6`.
  - `AppColors.rauschPrimary` in `lib/core/theme/app_colors.dart:67` maps to `emeraldPrimary` (zero pink rendered in UI).
- **SQLite `DROP TABLE` Audit:**
  - `rg -n "DROP TABLE" lib/data/services/local_database_service.dart` matched **only** a comment on line 123 (`// inside a single ACID transaction (never DROP TABLE on user tables).`).
- **Stub / `TODO` Audit:**
  - `rg -n "TODO|FIXME|NotImplemented|Unimplemented" lib/presentation/ lib/data/ server/src/` returned **0 matches**.
- **Trip Sync Menu Wiring (`TripDetailView`):**
  - Verified `lib/presentation/views/trip/trip_detail_view.dart:1195-1215`: `'sync_trip'` popup menu item opens `TripSyncSheet.show(...)`, and pull-to-refresh invokes `_handleSmartTripRefresh(...)`.

---

## 4. Exact Test Execution Logs

### 4.1 `flutter analyze`
```text
$ C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart
Analyzing 6 items...
No issues found! (ran in 3.6s)
```

### 4.2 `flutter test test/shaitaan_chaos_regression_test.dart --reporter=compact`
```text
00:04 +0: Workflow 3: MoneyEngine boundary conditions & zero 1-paisa leak
00:04 +1: Workflow 3: MoneyEngine boundary conditions & zero 1-paisa leak
00:04 +1: Workflow 4 & 6: Partial payment Hisab reconciliation & circular debt zero-sum
00:04 +2: Workflow 4 & 6: Partial payment Hisab reconciliation & circular debt zero-sum
00:04 +2: Workflow 8: TripSyncSecurityGuard rejects tampered HMAC & wrong-trip payloads
00:04 +3: Workflow 8: TripSyncSecurityGuard rejects tampered HMAC & wrong-trip payloads
00:04 +3: Workflow 12: Compact 320dp viewport renders key views without RenderFlex overflow
══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════
The following TestFailure was thrown running a test:
Expected: null
  Actual: FlutterError:<A RenderFlex overflowed by 53 pixels on the right.>
...
  file:///E:/PROJECTS/SplitTrip/test/shaitaan_chaos_regression_test.dart line 273
The test description was:
  Workflow 12: Compact 320dp viewport renders key views without RenderFlex overflow
00:05 +3 -1: Some tests failed.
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
ℹ duration_ms 18484.1931
```
