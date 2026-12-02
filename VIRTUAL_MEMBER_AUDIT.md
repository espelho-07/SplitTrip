# Virtual Members, Member Claiming & Member Merging — Static Audit Report

**Scope:** Original Kith App (`lib/domain/`, `lib/data/`, `lib/presentation/`, `server/src/`, `supabase/`) — excluding `lib/v3_social/` and `lib/main_v3.dart`.  
**Date:** 2026-12-02

---

## 1. UI Entry Points (`Members`, `TripDetailView`, `JoinPreviewSheet`, `TripPreviewView`)

| Flow | UI Entry Point | Downward Call Chain | Audit Findings |
| :--- | :--- | :--- | :--- |
| **Add Virtual Member** | Trip creation (`CreateTripView`) & `ManageMembersView` | `TripRepository.createTrip` (`lib/data/repositories/trip_repository.dart:322-342`) / `TripRepository.addMember` (`:1246-1330`) | Creates `TripMember` with `isVirtualMember: true`, `isClaimed: false`, `userId: 'unclaimed_...'`, `claimToken: 'clm_...'`, and atomically writes `MutationType.addMember` to `mutation_outbox`. **Healthy.** |
| **Claim Virtual Member (`"Join as [Name]"`)** | `JoinPreviewSheet` (`lib/presentation/views/trip/widgets/join_preview_sheet.dart:299`) & `TripPreviewView` (`:489`) | `JoinTripViewModel` → `TripRepository.joinTrip(..., claimMemberId, claimToken)` (`:600-680`) → `_processLocalJoin` (`:687-774`) | Online `POST /trips/join` works when connected. Offline `NetworkException` at `:600` rethrows instead of falling back to `_processLocalJoin`, blocking offline virtual-spot claims even when the trip is cached locally. |
| **Merge Duplicate / Virtual Member** | `MergeMembersSheet._executeMerge` (`lib/presentation/views/trip/widgets/merge_members_sheet.dart:560-575`) | `TripDetailViewModel.mergeMembers` (`lib/presentation/viewmodels/trip_detail_viewmodel.dart:712-720`) → `TripRepository.mergeMembers` (`:1609-1745`) | **Broken offline & P2P:** Calls `POST /trips/$tripId/members/merge` directly; offline fallback mutates local cache **without** enqueueing any outbox mutation (`MutationType.mergeMembers` does not exist) and **hard-deletes** `sourceMemberId` instead of tombstoning. |
| **Remove Member** | `ManageMembersView` (`lib/presentation/views/trip/manage_members_view.dart:820`) | `TripDetailViewModel.removeMember` (`:692-695`) → `TripRepository.removeMember` (`:1487-1555`) | Blocks removal if `paidById`, `splits`, or `settlements` reference `memberId` (`:1524-1549`), **but** does not check `expense_partial_payments.paidByMemberId` or `payerAmounts`. |

---

## 2. Local SQLite & Domain Math (`LocalDatabaseService`, `TripRepository`, `MoneyEngine`, `SettlementEngine`)

1. **Hard-Deletion Breaks Tombstone Resolution (`TripRepository.mergeMembers`):**
   - Online path (`:1629-1682`) receives `updatedTrip` from server (with `mergedIntoMemberId` tombstone), whereas offline fallback (`:1733-1735`) **hard-deletes** `sourceMemberId` (`members.where((m) => m.id != sourceMemberId)`).
   - Without the tombstone record (`mergedIntoMemberId: canonicalMemberId`), any expense/split/settlement arriving later from another device that still references `sourceMemberId` cannot resolve to `canonicalMemberId` in `SettlementEngine.resolveCanonicalMemberId`.
2. **`expense_partial_payments` & `payerAmounts` Not Remapped on Merge:**
   - Both `TripRepository.mergeMembers` (`:1633-1657`, `:1691-1715`) and `LocalDatabaseService` (`lib/data/services/local_database_service.dart:977-1020`) remap `expJson['paidById']` and `expJson['splits']`, **but never remap**:
     - `expense_partial_payments.paid_by_member_id` (in SQLite table or `expJson['partialPayments']`).
     - `expJson['payerAmounts']` (`Map<String, int>` for multi-payer expenses).
     - `expJson['paidByMemberId']` / `expJson['paid_by_member_id']`.
3. **Unresolved `priorityMemberId` & Tombstone Keys in `SettlementEngine`:**
   - `SettlementEngine.computeTripNetBalances` (`lib/domain/engine/settlement_engine.dart:126-129`) initializes `paidMap[member.id] = 0` and `shareMap[member.id] = 0` even for `member.isMerged` tombstones.
   - Line `:184` passes raw `expense.paidById` as `priorityMemberId` to `MoneyEngine.prorateSplitsForPaidAmount` instead of resolving it via `resolveCanonicalMemberId`, skewing partial-payment split proration if the payer was a merged virtual ID.

---

## 3. Sync & Cloud Propagation (`SyncService`, `MutualQrReconciliationService`, `P2PSyncService`, `server/src/`)

1. **Missing `MutationType.mergeMembers` in Flutter Client:**
   - `enum MutationType` (`lib/data/services/sync_service.dart:27-45`) has `addMember`, `renameMember`, `removeMember`, and `joinTrip`, **but no `mergeMembers`**.
   - Paradoxically, the backend **`OperationSyncService`** (`server/src/services/operation_sync_service.js:249-259`) **already implements** `case 'mergeMembers'` / `'MEMBERS_MERGED'`, meaning the server receiver is ready while the client never sends it.
2. **Offline Merge Never Propagates Over Cloud Outbox, Mutual QR, Hotspot, or BLE:**
   - Because `TripRepository.mergeMembers` never enqueues into `mutation_outbox` and `SyncService.applyRemoteP2PMutation` (`lib/data/services/sync_service.dart:1501-1565`) has no `mergeMembers` handler, offline merges are **invisible** to `MutualQrReconciliationService`, `P2PSyncService` (`/kith-p2p/sync`), and background cloud flush.
3. **Backend `tripService.mergeMembers` Gaps (`server/src/services/trip_service.js:853-1001`):**
   - **Partial Payments Ignored:** Remaps `expenses` (`paidById`, `splits`) and `settlements` (`fromMemberId`, `toMemberId`), **but does not remap `expense_partial_payments.paidByMemberId` or `expense.payerAmounts`**.
   - **No `operationId` Idempotency Check:** `operationId` is only written to activity `metadata` (`:985`), never deduplicated—replaying a merge increments `revision` and duplicates activity logs.
   - **Stale `claimToken` on Merged Virtual Member:** Updates `status: 'merged'` and `mergedIntoMemberId` (`:965-968`), **but does not clear `claimToken` or `isVirtual`**, leaving a merged virtual member's `claimToken` potentially matchable.

---

## 4. Ranked Defect & Disconnected-Wire Table

| ID | Layer | File & Line | Root Cause | Exact Fix |
| :--- | :--- | :--- | :--- | :--- |
| **VMA-01** | Sync / Client | `lib/data/services/sync_service.dart:27-45, 1501-1565`; `lib/data/repositories/trip_repository.dart:1609-1745` | `MutationType.mergeMembers` does not exist; `TripRepository.mergeMembers` never enqueues an outbox mutation, so offline merges never sync to Cloud, Mutual QR, Hotspot, or BLE (even though `server/src/services/operation_sync_service.js:249` already handles `mergeMembers`). | Add `MutationType.mergeMembers`, enqueue it atomically in `TripRepository.mergeMembers` (with `sourceMemberId`, `canonicalMemberId`, `operationId`), handle `MutationType.mergeMembers` in `SyncService.flushQueue` & `applyRemoteP2PMutation`, and pass `operationId` to `POST /api/sync/operations`. |
| **VMA-02** | Repo / Offline | `lib/data/repositories/trip_repository.dart:1733-1735` | Offline fallback in `mergeMembers` hard-deletes `sourceMemberId` instead of marking a merged tombstone (`status: 'merged'`, `mergedIntoMemberId: canonicalMemberId`), breaking cross-device ID resolution for delayed expenses. | Tombstone `sourceMember` (`status: 'merged'`, `isVirtualMember: false`, `claimToken: null`, `mergedIntoMemberId: canonicalMemberId`) instead of deleting it from `trip.members`. |
| **VMA-03** | Repo / SQLite / Server | `lib/data/repositories/trip_repository.dart:1633-1657, 1691-1715`; `server/src/services/trip_service.js:895-937` | Neither client nor server remaps `expense_partial_payments.paidByMemberId`, `expense.payerAmounts` map keys, or `paidByMemberId` during `mergeMembers`; client also omits bumping `updatedAt` / `needsCloudUpload` on remapped expenses. | Remap `partialPayments[].paidByMemberId`, `expense_partial_payments` SQLite/DB rows, `payerAmounts` map keys, and `paidByMemberId` in both `TripRepository.mergeMembers` and `tripService.mergeMembers`. |
| **VMA-04** | Domain Math | `lib/domain/engine/settlement_engine.dart:126-129, 184` | `computeTripNetBalances` seeds `0`-balance entries for merged tombstones and passes raw `expense.paidById` (un-resolved) as `priorityMemberId` to `MoneyEngine.prorateSplitsForPaidAmount`. | Skip `member.isMerged` when seeding `paidMap`/`shareMap`, and pass `resolveCanonicalMemberId(members, idToCanonicalMemberMap, expense.paidById)` as `priorityMemberId`. |
| **VMA-05** | Repo / Join | `lib/data/repositories/trip_repository.dart:600-602` | `joinTrip` rethrows `NetworkException` before reaching `_processLocalJoin`, blocking offline `"Join as [Name]"` virtual member claiming even when the trip is already cached locally. | Catch `NetworkException` in `joinTrip` and fall back to `_processLocalJoin` + `MutationType.joinTrip` outbox enqueue whenever the trip exists in local cache. |
| **VMA-06** | Server / Merge | `server/src/services/trip_service.js:853-1001` | `tripService.mergeMembers` does not deduplicate on `operationId` and does not clear `claimToken` / `isVirtual` on the merged tombstone. | Check `processed_mutations` / existing `mergedIntoMemberId === canonicalMemberId` for idempotency, and clear `claimToken: null`, `isVirtual: false` on the merged `trip_members` row. |
| **VMA-07** | Repo / Remove | `lib/data/repositories/trip_repository.dart:1523-1549` | `removeMember` checks `paidById`, `splits`, and `settlements`, but skips `expense_partial_payments` and `payerAmounts`, allowing removal of a virtual member who paid an installment. | Include `partialPayments` (`paidByMemberId`) and `payerAmounts` key checks in `hasExpenseActivity` before permitting `removeMember`. |
