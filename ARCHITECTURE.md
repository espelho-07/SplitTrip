# Kith (SplitTrip) — System Architecture

Kith is an **offline-first, cryptographically verifiable group travel & expense ledger** built for unreliable or zero-connectivity environments.

---

## 1. High-Level Topology

```
┌────────────────────────────────────────────────────────────────────────────┐
│                           Flutter Client (Kith)                            │
│                                                                            │
│  Presentation (60/120fps Motion + Responsive Adaptive Shell)               │
│   ├── lib/main_prod.dart (Kith Production)                                 │
│   └── lib/main_beta.dart (Kith Beta — Feature-Flagged Preview)             │
│                                                                            │
│  Domain (Pure Dart — Zero Platform Dependencies)                           │
│   ├── MoneyEngine (Integer Paise Math, Deterministic Remainder Split)      │
│   ├── SettlementEngine (Greedy Debt Graph Minimization)                    │
│   └── DeterministicLedgerReconciler (A = B Canonical Fingerprint)          │
│                                                                            │
│  Data & Sync Cascade                                                       │
│   ├── LocalDatabaseService (SQLite / Drift) + mutation_outbox              │
│   ├── SyncService (Cloud REST + WebSocket + Silent Kith ID Recovery)       │
│   └── CascadeOfflineSyncOrchestrator                                       │
│        ├── Layer 1: BleGattSyncLayer (BLE Proximity + GATT Transfer)       │
│        ├── Layer 2: NearbyLanAutoLayer (Hotspot Gateway + /24 Sweep + mDNS)│
│        ├── Layer 3: Guided Hotspot (`Scan Hotspot & Sync Now`)             │
│        └── Layer 4: MutualQrReconciliationService (GZIP + HMAC-SHA256)     │
└────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      ▼
┌────────────────────────────────────────────────────────────────────────────┐
│                     Node.js API + Supabase PostgreSQL                      │
│   ├── Idempotent Mutation Ingestion (`processed_mutations` deduplication)  │
│   ├── Partial & Advance Expense Payments (`expense_partial_payments`)      │
│   ├── Canonical Kith IDs (`KTH-XXXX`) & Cryptographic Recovery Auth        │
│   └── FCM Push Notifications & Real-Time WebSocket Broadcast               │
└────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. 4-Layer Cascade Offline Sync

When devices have no internet connection, `CascadeOfflineSyncOrchestrator` automatically progresses from zero-tap discovery to deterministic manual QR convergence:

1. **Layer 1 — BLE GATT (`BleGattSyncLayer`)**: Privacy-preserving 18-byte service beacons (`tripTokenHash`, `deviceIdHash`, `userIdHash`) detect nearby trip mates and exchange compact delta envelopes.
2. **Layer 2 — Auto LAN / Nearby (`NearbyLanAutoLayer`)**: Embedded `HttpServer` bound to deterministic port `42731` (ephemeral fallback `0`) runs 3 parallel discovery mechanisms:
   - Direct Hotspot Gateway probe (`192.168.43.1`, `192.168.137.1`, `192.168.49.1`, `192.168.1.1`, and detected `<prefix>.1` gateways).
   - Fast bounded `/24` subnet sweep in batches of 32 concurrent probes (`GET /kith-p2p/handshake?tripId=...`).
   - mDNS / UDP discovery fallback.
   Verified peers converge in a single round-trip via `POST /kith-p2p/sync`.
3. **Layer 3 — Guided Mobile Hotspot**: Users without internet turn on Mobile Hotspot on Phone A and connect Phone B, then tap **"Scan Hotspot & Sync Now"** in `InlineNearbySyncCard`.
4. **Layer 4 — Mutual Offline QR Reconciliation (`MutualQrReconciliationService`)**: GZIP-compressed, Base64-encoded `KITHQR1:` packets signed with deterministic trip-scoped HMAC-SHA256 (`SHA-256("KITH_TRIP_SYNC_V1:" + canonicalTripId)`). Both devices verify `LEDGER-XXXXXX` convergence (`A = B`).

---

## 3. Trip-Scoped Security & Zero-Duplication Guarantees

- **Canonical Deterministic Secret (`TripSyncSecurityGuard`)**: Derived purely from immutable `tripId` so devices that joined offline or cached different casing derive identical HMAC keys.
- **Canonical Signature String**: `$version|$tripId|$senderId|${sortedMutationIds.join(',')}|$canonicalPayloadBase64` prevents JSON key-ordering mismatches across phones.
- **Composite SQLite Deduplication**: Both `clientMutationId` and `(tripId, title, amountInPaise, paidById, createdAt)` composite keys prevent duplicate expenses across QR, Hotspot, and Cloud syncs.

---

## 4. Exact Integer Paise Math (`MoneyEngine`)

- All amounts are stored and calculated as `int amountInPaise` (`₹1.00 = 100 paise`).
- Remainder paise from uneven splits are distributed deterministically by sorted `memberId`, ensuring `sum(splits) == amountInPaise` on every device.
- Partial/advance payments (`expense_partial_payments`) and greedy debt simplification (`SettlementEngine`) operate strictly on integer paise.
