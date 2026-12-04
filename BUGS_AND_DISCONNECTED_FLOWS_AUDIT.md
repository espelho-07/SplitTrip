# Kith (Original App) — Bugs & Disconnected Flows Audit Report

> **Scope:** Original Kith app (`lib/core/`, `lib/domain/`, `lib/data/`, `lib/presentation/`, `lib/main_prod.dart`, `lib/main_beta.dart`, and `server/src/`). `lib/v3_social/` and `lib/main_v3.dart` were strictly excluded.

---

## 1. Audit Scorecard

| Area | Command / Check | Result | Notes |
| --- | --- | --- | --- |
| **Static Analysis (Flutter)** | `flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart` | **PASS (0 issues)** | Ran in 8.3s |
| **Flutter Chaos & Wiring Audit** | `flutter test test/full_app_chaos_and_disconnect_audit_test.dart --reporter=compact` | **PASS (5/5)** | Covers `MoneyEngine`, `SettlementEngine`, `KithCalculatorEngine`, `kith://` deep links, fast boot, `AccountNotFoundCartoon`, `VerificationLockedCartoon` |
| **Backend Full Suite** | `npm test --prefix server` | **PASS (273 pass, 0 fail, 1 skipped)** | 46 suites (`20.47s`) |
| **Backend Chaos Audit** | `node --test server/test/full_backend_chaos_audit.test.js` | **PASS (1/1)** | Legacy join, `clientMutationId` idempotency, `DELETE /api/account` virtual conversion |
| **Color Audit (`#FF385C`)** | Static scan across `lib/presentation/` & `lib/core/` | **PASS (0 executable hits)** | Only doc comment at `lib/core/design_system/relic_primitives.dart:6` |
| **Overall Stability Verdict** | — | **CONDITIONALLY STABLE (P0/P1 items documented below)** | Core trip/expense/payment flows pass; security & math edge cases require targeted hardening |

---

## 2. All Discovered Bugs (`P0 Critical` | `P1 High` | `P2 Medium`)

| Bug ID | Severity | Workflow | File & Line | Exact Reproduction | Actual vs. Expected | Fix Plan |
| --- | --- | --- | --- | --- | --- | --- |
| **BUG-01** | **P0 Critical** | Backend Admin / Version Config Auth | `server/src/routes/version_routes.js:28-45` | Send unauthenticated `POST /api/app/version` or `POST /api/version/config` with `{ minimumSupportedVersion: "99.0.0" }`. | **Actual:** Succeeds without auth and overwrites `latestVersion`, `minimumSupportedVersion`, `storeUrl`, and `featureFlags`, locking out all users.<br>**Expected:** Must require admin/secret authentication (`401`/`403`). | Add admin/API-key auth middleware to `POST /api/app/version` and `POST /api/version/config`. |
| **BUG-02** | **P0 Critical** | Push Notification / FCM Registration Auth | `server/src/routes/auth_routes.js:276-327` | Send unauthenticated `POST /api/auth/fcm-token` with `{ userId: "<victimUserId>", fcmToken: "<attackerToken>", deviceId: "..." }`. | **Actual:** Falls back to `req.body.userId` (line 282) when no `Bearer` token is supplied and overwrites/deactivates victim device tokens.<br>**Expected:** Require `authMiddleware` and bind strictly to `req.user.id`. | Enforce `authMiddleware` on `POST /api/auth/fcm-token` and remove `req.body.userId` fallback. |
| **BUG-03** | **P1 High** | Member Tap Navigation in Trip Detail | `lib/presentation/views/trip/trip_detail_view.dart:3840-3843` | Tap member action pushing `/person-ledger?name=...&userId=...`. | **Actual:** `/person-ledger` does not exist in `AppRouter.router` (`lib/presentation/router/app_router.dart`), so GoRouter hits `errorBuilder` (`app_router.dart:316-319`) and dumps user onto `HomeView()`.<br>**Expected:** Route to an in-trip member breakdown sheet/filter or remove the dead `/person-ledger` push. | Replace `/person-ledger` push with an in-trip member balance/expense filter sheet. |
| **BUG-04** | **P1 High** | `MoneyEngine` Percentage / Shares Rounding | `lib/domain/engine/money_engine.dart:74-81, 114-121` | Call `MoneyEngine.calculatePercentageSplits(totalPaise: 1, percentages: {'a': 50.0, 'b': 50.0, 'c': 0.0})` (or equivalent shares `{1, 1, 0}`). | **Actual:** First `N-1` entries use `.round()` (`0.5.round() == 1` twice), forcing the last zero-share entry `c` to `totalPaise - accumulatedPaise = -1` paisa.<br>**Expected:** Non-negative splits summing to `totalPaise` with largest-remainder / `0%`-skipping distribution. | Skip `0%` / `0-share` entries from remainder allocation and use floor + largest-remainder distribution. |
| **BUG-05** | **P1 High** | `SettlementEngine` Overpayment Zero-Sum | `lib/domain/engine/settlement_engine.dart:135-137, 179-191` | Create a partial-payment expense where `paidAmountInPaise > amountInPaise`. | **Actual:** `paidMap` is credited with `paidAmountInPaise` while `shareMap` is debited with `amountInPaise`, breaking zero-sum (`sum(netBalances) > 0`).<br>**Expected:** Clamp `effectivePaid` to `[0, amountInPaise]` (matching `hisab_reconciliation.dart:69`). | Clamp `paidAmountInPaise` to `expense.amountInPaise` inside `computeTripNetBalances`. |
| **BUG-06** | **P1 High** | `HisabReconciliation` Multi-Payer & 3rd-Party Payer | `lib/domain/engine/hisab_reconciliation.dart:90-133` | Inspect Detailed Hisab between A and B for an expense paid by C (or via `paidByMap`). | **Actual:** Checks only `exp.paidById` (ignoring `paidByMap` and `partialPayments[i].paidByMemberId`) and sets `involvesPair = true` whenever `(aSplit != null && bSplit != null)`, including 3rd-party-paid expenses in pair partial totals.<br>**Expected:** Only attribute partial-payment pair lines when A or B actually paid. | Check `paidByMap` / `partialPayments[i].paidByMemberId` and require payer ∈ `{A, B}`. |
| **BUG-07** | **P1 High** | `MoneyEngine.prorateSplitsForPaidAmount` Deficit Cap | `lib/domain/engine/money_engine.dart:161-197` | Call `prorateSplitsForPaidAmount` when `splitSum == 0` or `deficit > splits.length`. | **Actual:** Line 194 (`k < deficit && k < indices.length`) caps remainder distribution at 1 paisa per member, so `sum(prorated) != paidAmountInPaise`.<br>**Expected:** Distribute full `deficit` across eligible indices using `~/ ` + `%`. | Use `deficit ~/ indices.length` + `deficit % indices.length` distribution. |
| **BUG-08** | **P2 Medium** | `POST /api/trips/join` Snake-Case Body & Prefix Match | `server/src/routes/trip_routes.js:69-72`, `server/src/services/trip_service.js:345` | Send `{ invite_code: "MNL123" }` or a 1–2 char prefix like `{ code: "ab" }`. | **Actual:** Route destructures camelCase `inviteCode, code, tripCode` only (ignoring `invite_code`), while `shortId.startsWith(cleanCode)` can match unintended trips for short strings.<br>**Expected:** Accept `invite_code` / `trip_code` and require minimum length (e.g. `>= 4`) for prefix fallback. | Add `invite_code` / `trip_code` aliases in `trip_routes.js` and enforce `cleanCode.length >= 4` for prefix match. |
| **BUG-09** | **P2 Medium** | `DELETE /api/account` When Remaining Members Are All Virtual | `server/src/services/auth_service.js:602, 628-631` | User deletes account in a trip whose only other members are unclaimed virtual members (`userId == null`). | **Actual:** `remainingOtherMembers` counts virtual members, so the trip is kept with `nextOwner?.userId == null` and `trip.creatorId` still pointing to the deleted user.<br>**Expected:** Only preserve trips with at least one other real/claimed user (or clear `creatorId`). | Filter `remainingRealMembers` (`m.userId != null`) when deciding trip preservation/ownership transfer. |
| **BUG-10** | **P2 Medium** | `HomeView` Quick Action `"Scan Receipt"` Stub | `lib/presentation/views/home/widgets/dashboard_tab.dart:659-665`, `lib/presentation/views/add_expense/add_expense_view.dart:783, 844-857, 1275-1288` | Tap **Scan Receipt** on Home Quick Actions (or Voice/Receipt tabs in `AddExpenseView`). | **Actual:** Opens `AddExpenseView(tab: 1)` which immediately returns a `'COMING SOON'` card (`dead_code` on lines 858+ and 1289+).<br>**Expected:** Either wire active OCR/Voice or hide/label stubbed Quick Action cleanly. | Either enable the underlying receipt/voice widgets or remove the stub Quick Action until ready. |
| **BUG-11** | **P2 Medium** | Unauthenticated Web Deletion & IPO Error Bypass | `server/src/routes/web_routes.js:732-741`, `server/src/routes/ipo_routes.js:158-319` | `POST /delete-account` in `web_routes.js` or IPO endpoints when `ENABLE_IPO_MODULE=true`. | **Actual:** `web_routes.js:735` omits `realtimeHub` (skipping active WS revocation); `ipo_routes.js` lacks `authMiddleware` and bypasses `errorHandler`.<br>**Expected:** Pass `realtimeHub` and route errors through `next(e)`. | Pass `realtimeHub` in `web_routes.js` and wrap `ipo_routes.js` with `authMiddleware` + `next(e)`. |

---

## 3. Disconnected / Half-Wired / Dead Flows Table

| Component / Symbol | Type | Location | Current State & Issue |
| --- | --- | --- | --- |
| `/person-ledger` push | UI Route Call | `lib/presentation/views/trip/trip_detail_view.dart:3840-3843` | Target route missing from `AppRouter.router`; falls back to `HomeView()`. |
| `/search-accordion` | GoRouter Route | `lib/presentation/router/app_router.dart:434` | Defined in router with zero `context.go` / `context.push` callers in `lib/`. |
| `/trip/:tripId/memories` | GoRouter Subroute | `lib/presentation/router/app_router.dart:695` | Only reachable via `parseDeepLinkToRoute`; zero in-app navigation callers. |
| `Receipt Scan` & `Voice AI` tabs | Stubbed UI Tabs | `lib/presentation/views/add_expense/add_expense_view.dart:844-857, 1275-1288` | Return `'COMING SOON'` placeholder immediately; real implementations below are `// ignore: dead_code`. |
| `PUT /users/:id/payment-info` | Client API Fallback | `lib/data/services/auth_service.dart:1328` | Fallback inside `catch` of `POST /auth/payment` calls `/users/${current.id}/payment-info`, which is not mounted in `server/src/app.js`. |
| `WaxSealButton` | Unused Widget | `lib/core/widgets/wax_seal_button.dart:7` | Zero references in `lib/presentation/` or `lib/core/` (reverted to standard `AlertDialog` in `profile_home_tab.dart` & `profile_sheet.dart`). |
| `whatsapp_share_helper.dart` SnackBar `OK` | No-Op Handler | `lib/core/utils/whatsapp_share_helper.dart:75-79` | `SnackBarAction(label: 'OK', onPressed: () {})` has empty callback (harmless, relies on auto-dismiss). |
| Orphaned Express Routes | Unused Backend Endpoints | `server/src/routes/trip_routes.js:57,135,146,414,552`, `expense_routes.js:23,148,194`, `notification_routes.js:20`, `personal_routes.js:15,60,109,119`, `auth_routes.js:71..266` | Exposed on Express server with no callers in the non-v3 Flutter client (retained for backward compatibility / legacy clients / v3). |

---

## 4. Command Verification Logs

### 1. Flutter Static Analysis
```text
$ C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart
Analyzing 6 items...
No issues found! (ran in 8.3s)
```

### 2. Flutter Full App Chaos & Disconnect Audit
```text
$ C:\flutter\bin\flutter.bat test test/full_app_chaos_and_disconnect_audit_test.dart --reporter=compact
00:07 +5: All tests passed!
```

### 3. Backend Full Test Suite (`server/`)
```text
$ npm test --prefix server
ℹ tests 274
ℹ suites 46
ℹ pass 273
ℹ fail 0
ℹ cancelled 0
ℹ skipped 1
ℹ todo 0
ℹ duration_ms 20471.3537
```

### 4. Backend Chaos Audit Suite
```text
$ node --test server/test/full_backend_chaos_audit.test.js
▶ Full Backend Chaos Audit
  ✔ Legacy join, duplicate clientMutationId idempotency & DELETE /api/account virtual conversion (163.9983ms)
✔ Full Backend Chaos Audit (177.3231ms)
ℹ tests 1
ℹ suites 1
ℹ pass 1
ℹ fail 0
```
