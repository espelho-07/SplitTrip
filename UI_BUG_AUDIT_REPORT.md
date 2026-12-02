# UI Bug, Overflow, Layout & Interaction Audit Report

**Scope:** Original Kith App (`lib/presentation/`, `lib/core/design_system/`, `lib/main_prod.dart`, `lib/main_beta.dart`) — excluding `lib/v3_social/` and `lib/main_v3.dart`.  
**Date:** 2026-12-02

---

## 1. Text Clipping, Ellipsis & `RenderFlex` Overflow Bugs
- **Found & Fixed — `DashboardTab` Header Row (`lib/presentation/views/home/widgets/dashboard_tab.dart:182`):**
  - **Root Cause:** Greeting `Column` inside `Row` lacked `Expanded` and `Flexible`/`TextOverflow.ellipsis`, causing `A RenderFlex overflowed by 120 pixels on the right` on `360dp` viewports.
  - **Fix:** Wrapped the greeting `Column` in `Expanded`, wrapped `l10n.dashGreeting(displayName)` in `Flexible(..., maxLines: 1, overflow: TextOverflow.ellipsis)`, and constrained `dashGreetingSub` with `maxLines: 1, overflow: TextOverflow.ellipsis`.
- **Found & Fixed — `DashboardTab` Active Trip Net Balance Row (`lib/presentation/views/home/widgets/dashboard_tab.dart:356`):**
  - **Root Cause:** Net-balance `Column` inside `Row` lacked `Expanded` and `FittedBox`, causing `A RenderFlex overflowed by 77 pixels on the right` on `360dp` viewports.
  - **Fix:** Wrapped the net-balance `Column` in `Expanded` and the `₹` amount `Text` in `FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft)`.
- **Verified Zero Overflow Across Viewports:** `test/responsive_adaptive_layout_test.dart` (**16/16 passed**) verified `TripsHomeTab`, `CreateTripView`, `AddExpenseView`, `TripDetailView`, `ProfileHomeTab`, `SettlementSheet`, `OfflineSynchronizationSheet`, `OfflineQrSyncSheet`, and `MergeMembersSheet` across `320x640 @ 1.2x`, `360x800`, `430x932`, and `768x1024`.

---

## 2. Keyboard Overlap & Bottom Safe-Area Insets (`MediaQuery.viewInsets`)
- Verified all interactive modal bottom sheets (`offline_qr_sync_sheet.dart`, `merge_members_sheet.dart`, `partial_payment_dialog.dart`, `join_preview_sheet.dart`, `trip_filter_sheet.dart`, `trip_sync_sheet.dart`, `trip_reopen_sheet.dart`, `add_journey_moment_sheet.dart`, `add_journey_stop_sheet.dart`, `nearby_trip_friends_radar_sheet.dart`, `balances_home_tab.dart`) pad their bottom inset with `MediaQuery.viewInsetsOf(context).bottom` / `MediaQuery.of(context).viewInsets.bottom`.

---

## 3. Colors, Borders & Leftover Artifacts
- Static grep across `lib/core/` and `lib/presentation/` for `#FF385C`, `#E00B41`, and `#FFF0F3` confirmed **0 leftover pink/coral hex codes** in UI code.
- Harmonized design tokens and new primitives in `lib/core/design_system/relic_primitives.dart` (`#F8FAFC` Pearl Canvas, `#FFFFFF` Crisp Surface, `#0F172A` Slate Ink, `#0D9488` Ocean Teal, `#16A34A` Emerald, `#E2E8F0` Hairline Border).

---

## 4. Tap Targets & Double-Tap Guards
- `RelicButton` (`48dp` default height), `RelicTactileScale` (`0.97` scale in `80ms`, spring release in `160ms` with `HapticFeedback.selectionClick()`), and `DashboardTab` notification button (`GlassSpacing.touchTargetConstraints`, `48x48dp`) enforce accessible hit targets.
- `OfflineQrSyncSheet` pauses `MobileScannerController` (`_isCameraPausedForNext`) immediately on detection to prevent double-scans.

---

## 5. Clean Empty & Connectivity States
- `OfflineStatusBanner` and `GlobalSyncStatusBar` collapse to `SizedBox.shrink()` whenever `isOnline == true` and display strictly `"Your device is offline"` when `isOnline == false`.

---

## 6. Verification Results
- `flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart` → **0 issues**.
- `flutter test test/responsive_adaptive_layout_test.dart` → **16/16 passed**.
- `flutter test test/kith_motion_and_transitions_test.dart` → **6/6 passed**.
- `flutter test test/deterministic_ledger_reconciliation_test.dart` → **18/18 passed**.
- `flutter test test/virtual_member_merge_sync_test.dart` → **4/4 passed**.
