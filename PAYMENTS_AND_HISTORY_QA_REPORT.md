# Payments & History Tabs — Senior Fintech & Adversarial QA Report

**Date:** 2026-12-03  
**Scope:** Original Kith App (`lib/presentation/views/trip/`, `lib/presentation/views/payment/`, `lib/presentation/views/home/`, `lib/domain/`, `lib/data/`, `server/src/`)  
**Excluded:** `lib/v3_social/` and `lib/main_v3.dart` (untouched)

---

## 1. 7-Point Adversarial Audit Matrix

| # | Audit Area | Status | Verification Evidence |
|---|---|---|---|
| **1** | **Zero Repetitive Popup Guarantee** | **PASS** | `PaymentVerificationManager.checkAndPrompt` silenced to background sync only; 5 consecutive sync/resume cycles in `payments_and_history_chaos_audit_test.dart` produce `0` `AlertDialog`/`Dialog` popups. |
| **2** | **Action-Only `Payments` Tab Isolation (Inbox Zero)** | **PASS** | `TripPaymentsTab` renders only actionable payables, incoming verifications, and outgoing pending items; tapping `Received ✓` removes item from `Payments` and moves it to `History`; empty state renders `"All payments settled • Inbox zero"`. |
| **3** | **Partial Settlement & Overpayment Guardrails** | **PASS** | Fixed P1 overpayment & partial-cover bugs; paying `₹600` out of `₹1,800` leaves `₹1,200` payable in `Payments`, and entering `₹1,801` is rejected inline (`"Amount cannot exceed ₹1,800.00 owed"`). |
| **4** | **Screenshot Proof Upload & Full-Screen Viewer** | **PASS** | `showPaymentProofViewer` handles local files, base64 data URIs, network URLs, and missing/deleted local paths cleanly with `_ProofFallbackPlaceholder` and zero image exceptions. |
| **5** | **Double-Tap & Concurrent Sync Race Conditions** | **PASS** | Added `_busyKeys` async lock in `_TripPaymentsTabState`; rapid 20ms double-taps on `Received ✓` invoke `onConfirmReceived` strictly once (`confirmCalls == 1`). Backend `client_mutation_id` idempotency verified in `npm test --prefix server`. |
| **6** | **Virtual & Account-Deleted Member Settlements** | **PASS** | Fixed P1 virtual-member stall in `TripDetailView`; settling with a `VIRTUAL` / `VIRTUAL_CONVERTED` member sets `paymentStatus: 'confirmed'` immediately so it moves straight to `History`. |
| **7** | **Compact Viewport (`320dp`) & Palette Check** | **PASS** | `TripPaymentsTab` + `TripHistoryTab` render at `320dp` with `0` `RenderFlex` overflows and zero `#FF385C` / `Colors.pink` tokens. |

---

## 2. Bugs Discovered & Remediated During Audit

| Bug ID | Severity | File & Line | Reproduction | Fix Applied |
|---|---|---|---|---|
| **PAY-01** | **P1** | [trip_payments_tab.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/trip_payments_tab.dart#L254-L265) | Open `Mark Paid` for `₹1,800` owed and enter `1801`. | Added `paise > widget.defaultAmountInPaise` validation in `MarkPaidProofSheet._submit()` rejecting overpayments inline. |
| **PAY-02** | **P1** | [trip_payments_tab.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/trip_payments_tab.dart#L425-L450) | Record a partial `₹600` payment on a `₹1,800` debt; `coveredPairs` hid the remaining `₹1,200` payable. | Replaced boolean `coveredPairs` filter with `_computeRemainingPayables` subtracting `inFlightSum` from `s.amountInPaise`. |
| **PAY-03** | **P1** | [trip_payments_tab.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/trip_payments_tab.dart#L485-L505) | Rapidly double-tap `Received ✓` or `Not Received` before `vm.refresh` completes. | Converted `TripPaymentsTab` to `StatefulWidget` with `_busyKeys` + `_runLocked` disabling card action buttons while async work is in flight. |
| **PAY-04** | **P1** | [trip_detail_view.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/trip_detail_view.dart#L2531-L2552) | Tap `Mark Paid` on a `VIRTUAL` or `VIRTUAL_CONVERTED` member; settlement stayed stuck in `Awaiting confirmation`. | Added `isVirtualRecipient` check setting `paymentStatus: 'confirmed'` for virtual/deleted-account recipients. |
| **PAY-05** | **P2** | [trip_payments_tab.dart](file:///e:/PROJECTS/SplitTrip/lib/presentation/views/trip/widgets/trip_payments_tab.dart#L21-L51) | Open `showPaymentProofViewer` with a deleted local image path or malformed base64 URI. | Wrapped base64 decode in `try/catch` and added `errorBuilder` on `Image.memory` and `Image.file`. |

---

## 3. Verification Execution Results

- `C:\flutter\bin\flutter.bat analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart`: **0 issues**
- `C:\flutter\bin\flutter.bat test test/payments_and_history_chaos_audit_test.dart --reporter=compact`: **5 passed, 0 failed**
- `C:\flutter\bin\flutter.bat test test/payments_and_history_tabs_test.dart --reporter=compact`: **2 passed, 0 failed**
- `npm test --prefix server`: **271 passed, 0 failed, 1 pre-existing skipped** (`272` tests across `45` suites)
- **Device hot-restart:** Not run (no device/emulator currently attached via `adb devices`).
