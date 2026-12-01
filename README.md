<div align="center">

  <img src="assets/images/app_logo.png" alt="Kith Logo" width="112" height="112" style="border-radius: 26px;" />

  # Kith (SplitTrip)

  ### Offline-First Group Travel & Expense Splitting Engine

  [![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
  [![Dart](https://img.shields.io/badge/Dart-3.x-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
  [![Node.js](https://img.shields.io/badge/Node.js-20_LTS-339933?style=for-the-badge&logo=nodedotjs&logoColor=white)](https://nodejs.org)
  [![Supabase](https://img.shields.io/badge/PostgreSQL-Supabase-3ECF8E?style=for-the-badge&logo=supabase&logoColor=white)](https://supabase.com)
  [![Offline P2P](https://img.shields.io/badge/Sync-4--Layer_P2P_%2B_QR-0D9488?style=for-the-badge)](ARCHITECTURE.md)
  [![Integer Math](https://img.shields.io/badge/Math-100%25_Integer_Paise-16A34A?style=for-the-badge)](lib/domain/engine/money_engine.dart)

  <p align="center">
    <b>4-Layer Cascade Offline Sync</b> &bull;
    <b>Zero-Drift Integer Paise Math</b> &bull;
    <b>HMAC-SHA256 Mutual QR Convergence</b> &bull;
    <b>Multi-Flavor Prod &amp; Beta Builds</b>
  </p>

</div>

---

## Overview

**Kith (SplitTrip)** is an offline-first group expense & travel ledger engineered for real-world trips where cellular data drops out—mountain treks, remote beaches, flights, and international road trips. Friends can add expenses, record partial/advance payments, and reconcile identical ledgers (`A = B`) completely offline, then seamlessly flush to PostgreSQL/Supabase when connectivity returns.

---

## Core Capabilities

### 4-Layer Automatic-to-Manual Cascade Offline Sync
1. **BLE GATT Discovery (`BleGattSyncLayer`)** — Privacy-preserving salted-hash beacons detect nearby trip mates automatically.
2. **Auto LAN / Nearby (`NearbyLanAutoLayer`)** — Embedded `HttpServer` on deterministic port `42731` runs direct hotspot gateway probes + bounded `/24` parallel subnet sweeps + mDNS fallback.
3. **Guided Mobile Hotspot (`Scan Hotspot & Sync Now`)** — One phone enables Mobile Hotspot (no mobile data required), peers connect, and a single round-trip `POST /kith-p2p/sync` converges both ledgers.
4. **2-Way Mutual QR Reconciliation (`MutualQrReconciliationService`)** — GZIP-compressed `KITHQR1:` payloads signed with canonical trip-scoped HMAC-SHA256 and verified via deterministic `LEDGER-XXXXXX` fingerprints (`A = B`).

### Cryptographic Security & Session Continuity
- **Canonical Trip-Scoped HMAC-SHA256 (`TripSyncSecurityGuard`)**: Deterministic key derivation from canonical `tripId` and ordered payload serialization across independent devices.
- **Silent Kith ID Session Recovery (`AuthService`)**: Persists `kithId`, `userId`, and recovery credentials in `FlutterSecureStorage`, silently re-authenticating before outbox flush so backend restarts never trigger false expiry banners.

### Exact Integer Paise Math & Partial Payments
- **`MoneyEngine` & `SettlementEngine`**: Strictly `int amountInPaise` (`₹1.00 = 100 paise`) with deterministic remainder distribution and greedy debt minimization.
- **Partial / Advance Payments**: Track installment/advance repayments per expense (`expense_partial_payments`) with full SQLite & PostgreSQL parity.
- **On-Device OCR & Voice Input**: Google ML Kit 2D spatial receipt parser + natural-language voice expense extraction.

### 60/120fps Motion & Adaptive Responsive UI
- Clean Kith palette (`#F8FAFC` Pearl Canvas, `#FFFFFF` Crisp Cards, `#0F172A` Slate Ink, `#0D9488` Ocean Teal, `#16A34A` Emerald).
- Hardware-accelerated spring physics (`lib/core/design_system/kith_motion.dart`) and responsive breakpoints (`320dp` compact phones to `600dp+` tablets/foldables in `lib/core/design_system/kith_responsive.dart`).

### Multi-Flavor Releases (`main_prod` vs `main_beta`)
- `lib/main_prod.dart` — Production flavor (`KITH_FLAVOR=prod`).
- `lib/main_beta.dart` — Beta flavor (`KITH_FLAVOR=beta`) with feature-flagged early previews.

---

## Folder Structure

```text
SplitTrip/
├── lib/
│   ├── main_prod.dart                 # Production entrypoint
│   ├── main_beta.dart                 # Beta flavor entrypoint
│   ├── app_bootstrap.dart             # App initialization & silent auth gate
│   ├── core/                          # Motion kit, responsive layout, network, security, widgets
│   ├── domain/                        # Pure Dart models, MoneyEngine, SettlementEngine, Reconciler
│   ├── data/
│   │   ├── repositories/              # Trip, Expense, User repositories
│   │   ├── services/                  # SyncService, P2PSyncService, AuthService, SQLite
│   │   └── sync/                      # 4-Layer Cascade, Hotspot, BLE, Mutual QR, Security Guard
│   └── presentation/                  # Views, ViewModels, adaptive sheets & cards
├── server/                            # Node.js REST + WebSocket API & migrations
├── supabase/migrations/               # PostgreSQL / Supabase schema & RLS migrations
├── android/                           # Native Kotlin BLE manager & flavor config
├── test/                              # Unit, widget, P2P loopback & reconciliation tests
├── ARCHITECTURE.md                    # Detailed architecture & sync protocol docs
└── .env.example                       # Client environment variable template
```

---

## Quick Start

### Prerequisites
- Flutter SDK `3.24+` & Dart `3.5+`
- JDK `17` & Android SDK `34/35`
- Node.js `20 LTS`

### Setup & Run
```bash
# 1. Clone & install dependencies
git clone https://github.com/espelho-07/SplitTrip.git
cd SplitTrip
flutter pub get
npm install --prefix server

# 2. Configure environment templates
cp .env.example .env
cp server/.env.example server/.env

# 3. Start backend & run Kith (Production or Beta flavor)
npm start --prefix server
flutter run -t lib/main_prod.dart
# Or beta flavor:
flutter run -t lib/main_beta.dart
```

---

## Environment Variables

| Variable | Scope | Description |
| :--- | :--- | :--- |
| `KITH_API_BASE_URL` | Client (`.env`) | Backend REST & WebSocket base URL |
| `SUPABASE_URL` | Client (`.env`) | Supabase project URL |
| `SUPABASE_ANON_KEY` | Client (`.env`) | Supabase public anonymous key |
| `GOOGLE_WEB_CLIENT_ID` | Client (`.env`) | Google Sign-In OAuth client ID |
| `KITH_FLAVOR` | Client (`.env`) | Release flavor (`prod` or `beta`) |
| `PORT` / `NODE_ENV` | Server (`server/.env`) | Backend HTTP port & environment |
| `FIREBASE_PROJECT_ID` | Server (`server/.env`) | Firebase project ID for FCM push |
| `FIREBASE_CLIENT_EMAIL` | Server (`server/.env`) | Firebase Admin service account email |
| `FIREBASE_PRIVATE_KEY` | Server (`server/.env`) | Firebase Admin RSA private key |

---

## Verification & Testing

```bash
# Static analysis (must report 0 issues)
flutter analyze lib/core lib/domain lib/data lib/presentation lib/main_prod.dart lib/main_beta.dart

# Run offline cascade, hotspot loopback & QR reconciliation tests
flutter test test/cascade_offline_sync_test.dart test/deterministic_ledger_reconciliation_test.dart

# Run full Flutter & server test suites
flutter test
npm test --prefix server
```

---

## Architecture & Security

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full 4-layer sync cascade diagram, hotspot HTTP protocol (`/kith-p2p/handshake`, `/kith-p2p/sync`), and HMAC-SHA256 verification model.
