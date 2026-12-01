# Kith (SplitTrip) — Architecture & Technical Onboarding Handoff

> **Document Version:** 2.0.0  
> **Target Release:** v2.0.25+2025  
> **Status:** Production-Grade Release Candidate  
> **Target Audience:** Incoming Technical Partners, Core Engineers, and AI Agents  
> **Last Updated:** November 2026  

---

## Table of Contents
1. [Project Overview & Core Value Proposition](#1-project-overview--core-value-proposition)
2. [Tech Stack & Dependencies](#2-tech-stack--dependencies)
3. [Directory & File Structure](#3-directory--file-structure)
4. [Data Models & Database Schema](#4-data-models--database-schema)
5. [Core Features & User Flows (Implemented vs. In-Progress)](#5-core-features--user-flows-implemented-vs-in-progress)
6. [API Endpoints, Server Actions & Realtime RPCs](#6-api-endpoints-server-actions--realtime-rpcs)
7. [Authentication, State Management & Routing](#7-authentication-state-management--routing)
8. [Known Bugs, Technical Debt & Environment Setup](#8-known-bugs-technical-debt--environment-setup)

---

## 1. Project Overview & Core Value Proposition

### 1.1 What is Kith?
**Kith (SplitTrip)** is an offline-first, high-performance mobile application engineered specifically for group travel, bill splitting, and debt reconciliation. Unlike traditional expense management tools (e.g., Splitwise, Tricount) that require continuous cellular connectivity, Kith operates under the fundamental premise that **groups travel to places where the internet is weak, intermittent, or completely absent** (remote hiking trails, national parks, cross-border road trips, flights, and international destinations).

Kith allows groups of travelers to record expenses, perform complex splits with mathematical certainty, discover nearby peers over Bluetooth Low Energy (BLE), and exchange transactions directly device-to-device over local Wi-Fi/Hotspot meshes without a central server. When an internet connection becomes available, Kith reconciles all local transactions with its cloud backend using an outbox queue with field-level three-way merging.

### 1.2 Target Audience & Core Problem Solved
* **Target Audience:** Group travelers, road-trippers, backpackers, roommates, and families who share collective expenses and need transparent, dispute-free accounting.
* **Primary Problems Solved:**
  1. **Connectivity Blackouts:** Traditional apps fail when taking orders or making cash payments in remote areas. Kith writes directly to an ACID-compliant local SQLite database and replicates peer-to-peer over BLE and local Wi-Fi.
  2. **Penny Leaks & Rounding Drift:** Standard float math introduces discrepancies when splitting bills (e.g., ₹100 split three ways). Kith executes **100% integer paise arithmetic** (`₹1.00 = 100 paise`) with deterministic remainder distribution.
  3. **Onboarding Friction:** Users can join trips instantly as **Guest/Virtual participants** without forcing account creation or SMS verification. Accounts can later be claimed or linked to Google identities seamlessly.
  4. **Multi-Payer & Debt Complexity:** Kith features a graph-based debt minimization engine that condenses a tangled web of cross-member IOUs into the minimum possible number of direct settlements, integrated with Indian UPI payment rails.

### 1.3 Current Development Stage
* **Stage:** **Production-Grade Release Candidate (v2.0.25+2025)**.
* **Maturity Metrics:**
  * **Client Test Suite:** 120+ hermetic unit, integration, and regression test suites in Flutter (`test/`).
  * **Backend Test Suite:** 40+ automated integration, security, and concurrency suites in Node.js (`server/test/`).
  * **Platform Support:** Android API Level 24 (Android 7.0) through API Level 35 (Android 15) with edge-to-edge support and native Kotlin MethodChannels.
  * **Deployment:** Hosted live backend on Render (`splittrip-4es6.onrender.com`) and hardened PostgreSQL with Row Level Security (RLS) on Supabase.

---

## 2. Tech Stack & Dependencies

### 2.1 Frontend Architecture (Client)
* **Framework:** Flutter SDK `^3.24.0`
* **Language:** Dart SDK `^3.13.0` (Dart 3 with strict null safety, pattern matching, and sealed classes)
* **Design System & UI:**
  * Custom **Liquid Glass Design System** (`lib/core/design_system/`): Proprietary Flutter custom painter engine rendering dynamic blur backdrops, glass highlights, border refraction, and physics-based spring motions.
  * **Airbnb-Grade Aesthetic:** Semantic palettes, typography scale (`GoogleFonts.outfit`), dark/light adaptive theming, tactile haptic feedback (`HapticFeedback`), and 60 FPS micro-animations (`flutter_animate`).
  * *Note:* Tailwind and NativeWind are not used; UI is built with native Flutter widgets and custom render layers.
* **State Management:** `provider: ^6.1.5+1` combined with ChangeNotifier ViewModels, scoped injection, and a decoupled reactive `AppEventBus` for cross-ViewModel event propagation.
* **Navigation & Routing:** `go_router: ^17.5.0` handling declarative routing, nested subroutes, modal pages, and deep links (`kith://` and `https://kith.app/`).
* **Local Persistence:**
  * Relational: `sqlite3: ^3.8.0` with `drift: ^2.35.3` running in Write-Ahead Logging (`PRAGMA journal_mode = WAL;`) and immediate transaction locks.
  * Key-Value & Security Vault: `shared_preferences: ^2.5.5` and `flutter_secure_storage: ^9.2.4` for secure storage of salted guest recovery keys.
* **Hardware & Native Integrations:**
  * BLE Mesh: Custom native Kotlin manager (`KithBleManager.kt`) communicating via MethodChannel `com.nirniq.kith/ble_discovery`.
  * Background Sync: `workmanager: ^0.10.10` executing 15-minute periodic background synchronization tasks on Android.
  * Camera & Scanning: `mobile_scanner: ^7.4.0` and `qr_flutter: ^4.1.0`.
  * Machine Learning: `google_mlkit_text_recognition: ^1.0.3` for 2D spatial bill and receipt parsing.
  * Speech Recognition: `speech_to_text: ^7.4.0` for natural language voice expense entry.
  * Biometrics: `local_auth: ^3.0.2` for app security lock.
  * Updates: `in_app_update: ^5.0.0` for Google Play In-App Updates.

### 2.2 Backend & Database Architecture
* **Server Runtime:** Node.js 20 LTS
* **HTTP Framework:** Express `^4.21.2` with modular route separation, tiered rate limiting, and standard error handling middleware.
* **Realtime Multiplayer Engine:** `ws: ^8.18.0` WebSocket server supporting per-trip and per-user rooms, sliding window message buffers (100 recent events), and 30s heartbeat keepalive.
* **Database & BaaS:**
  * **PostgreSQL:** Managed database via Supabase / Render (`pg: ^8.23.0`).
  * **Supabase Client (`supabase_flutter: ^2.9.0`):** Direct PostgREST delta replication, PostgreSQL functions, and storage.
  * **In-Memory / File Fallback Engine:** A zero-dependency transactional storage engine (`server/src/db/database.js`) maintaining secondary indexes in memory and syncing to JSON files for offline testing and developer agility.
* **Security & Auth Services:**
  * Anonymous guest session hashing (`session_token_hash` using SHA-256).
  * Server-side salted HMAC validation for account recovery keys.
  * Google OAuth ID token verification via Supabase GoTrue.

### 2.3 Key Packages & Versions

#### Client (`pubspec.yaml`)
| Package | Version | Purpose |
| :--- | :--- | :--- |
| `flutter` | `sdk: flutter` | Core mobile UI toolkit |
| `go_router` | `^17.5.0` | Declarative routing & deep linking |
| `provider` | `^6.1.5+1` | Reactive state management |
| `sqlite3` | `^3.8.0` | Low-level C SQLite bindings for WAL mode |
| `drift` | `^2.35.3` | Reactive persistence engine |
| `supabase_flutter` | `^2.9.0` | Supabase Cloud Sync client & PostgREST |
| `firebase_core` | `^3.13.1` | Firebase initialization |
| `firebase_messaging` | `^15.2.6` | Remote push notifications (FCM) |
| `google_mlkit_text_recognition` | `^1.0.3` | On-device receipt OCR |
| `speech_to_text` | `^7.4.0` | Voice expense input |
| `workmanager` | `^0.10.10` | Android background sync worker |
| `mobile_scanner` | `^7.4.0` | Camera QR scanning for invites & UPI |
| `in_app_update` | `^5.0.0` | Google Play Store in-app update prompts |

#### Backend (`server/package.json`)
| Package | Version | Purpose |
| :--- | :--- | :--- |
| `express` | `^4.21.2` | REST API web server |
| `ws` | `^8.18.0` | High-throughput WebSocket server |
| `pg` | `^8.23.0` | PostgreSQL client pool |
| `firebase-admin` | `^13.4.0` | Server-side FCM dispatch |
| `cors` | `^2.8.5` | Cross-origin resource sharing |
| `uuid` | `^11.1.0` | RFC-4122 UUID generation |

---

## 3. Directory & File Structure

```
SplitTrip/
├── android/                         # Native Android Gradle project & Kotlin plugins
│   └── app/src/main/kotlin/com/nirniq/kith/
│       ├── MainActivity.kt          # MethodChannel dispatcher, deep link interceptor
│       ├── KithBleManager.kt        # Native BLE Advertiser & Scanner (18-byte beacons)
│       ├── KithNotificationHelper.kt# Android notification channel definitions
│       └── *WidgetProvider.kt       # Android App Widgets (QuickAdd, Debts, Trips)
├── assets/                          # Application assets (images, icons, sound effects)
├── docs/                            # Comprehensive engineering and architecture documentation
│   ├── architecture/                # BLE mesh, sync engine, and database diagrams
│   ├── audits/                      # Bug registers, security audits, performance reviews
│   └── development/                 # Coding guidelines, testing strategy, git workflow
├── lib/                             # Core Flutter application source code
│   ├── core/                        # Cross-cutting foundational modules
│   │   ├── config/                  # AppConfig, SupabaseConfig, environment definitions
│   │   ├── design_system/           # Liquid Glass engine, canvas painters, motion tokens
│   │   ├── errors/                  # Custom exceptions and user-facing error formatters
│   │   ├── events/                  # AppEventBus decoupled event publisher
│   │   ├── localization/            # Multilingual translations (en, hi, es, fr, etc.)
│   │   ├── network/                 # ApiClient, RealtimeClient, interceptors
│   │   ├── payment/                 # PaymentService, UPI intent generators
│   │   ├── services/                # FcmService, AppVersionService, BackgroundSyncWorker
│   │   ├── theme/                   # AppTheme, semantic color palettes
│   │   ├── utils/                   # CurrencyFormatter, HapticHelper, DateUtils
│   │   └── widgets/                 # Reusable atomic UI components (cards, pills, sheets)
│   ├── data/                        # Repositories & persistence implementations
│   │   ├── repositories/            # TripRepository, ExpenseRepository, UserRepository
│   │   └── services/                # LocalDatabaseService (SQLite), SyncService (Outbox),
│   │                                # P2PSyncService (Mesh), BleDiscoveryService, AuthService
│   ├── domain/                      # Pure Dart business domain (no Flutter dependencies)
│   │   ├── engine/                  # MoneyEngine (exact paise), SettlementEngine (graph debt),
│   │   │                            # ExpenseMerge (3-way merge), ReceiptParser, VoiceParser
│   │   ├── enums/                   # SplitType, TripLifecycle, KithAppMode
│   │   └── models/                  # Trip, Expense, TripMember, SettlementTransaction
│   └── presentation/                # UI Presentation Layer
│       ├── router/                  # AppRouter (GoRouter setup, route guards, deep links)
│       ├── viewmodels/              # HomeViewModel, TripDetailViewModel, AddExpenseViewModel
│       └── views/                   # Trip views, settle-up sheets, member radar, scanner
├── server/                          # Realtime Node.js backend
│   ├── src/
│   │   ├── app.js                   # Express application setup, middlewares, routes
│   │   ├── server.js                # HTTP & WebSocket server entrypoint
│   │   ├── config/                  # Server environment variables & rate limit settings
│   │   ├── db/                      # DatabaseManager, PostgresAdapter, MigrationRunner
│   │   ├── middleware/              # AuthMiddleware, RateLimiter, ErrorHandler
│   │   ├── realtime/                # WebSocketHub, room management, event broadcaster
│   │   ├── routes/                  # auth, trip, expense, personal, ipo, version routes
│   │   └── services/                # TripService, ExpenseService, PushNotificationService
│   └── test/                        # 40+ Node.js automated test suites
├── supabase/                        # Supabase SQL configuration & Edge functions
│   ├── functions/                   # Deno Edge functions (ipo-data ingestion)
│   └── migrations/                  # Versioned idempotent PostgreSQL SQL migrations & RLS
└── test/                            # 120+ client-side Flutter test suites
```

---

## 4. Data Models & Database Schema

### 4.1 Relational Database Schema (PostgreSQL & SQLite)

```mermaid
erDiagram
    USERS ||--o{ TRIP_MEMBERS : "participates_in"
    USERS ||--o{ SESSIONS : "owns"
    USERS ||--o{ USER_FCM_TOKENS : "registers"
    TRIPS ||--|{ TRIP_MEMBERS : "contains"
    TRIPS ||--o{ EXPENSES : "tracks"
    TRIPS ||--o{ SETTLEMENTS : "records"
    EXPENSES ||--|{ EXPENSE_SPLITS : "divides_into"
    TRIPS ||--o{ TRIP_COMPLETION_REQUESTS : "lifecycle"
    TRIPS ||--o{ TRIP_JOURNEY_MOMENTS : "memories"

    USERS {
        varchar id PK
        varchar display_name
        varchar email
        varchar recovery_key_hash
        boolean is_guest
        varchar upi_id
        timestamptz created_at
    }

    TRIPS {
        varchar id PK
        varchar name
        varchar description
        varchar emoji
        varchar currency_code
        varchar creator_id FK
        varchar invite_code UK
        varchar lifecycle_state
        timestamptz created_at
    }

    TRIP_MEMBERS {
        varchar id PK
        varchar trip_id FK
        varchar user_id FK
        varchar name
        varchar role
        boolean is_virtual
        boolean is_claimed
        varchar claim_token
        varchar status
        timestamptz last_seen_at
    }

    EXPENSES {
        varchar id PK
        varchar trip_id FK
        varchar paid_by_member_id FK
        bigint amount_in_paise
        varchar title
        varchar category
        varchar split_type
        jsonb splits
        boolean is_deleted
        timestamptz created_at
    }

    EXPENSE_SPLITS {
        varchar id PK
        varchar expense_id FK
        varchar member_id FK
        bigint amount_in_paise
        numeric percentage
        int shares
    }

    SETTLEMENTS {
        varchar id PK
        varchar trip_id FK
        varchar from_member_id FK
        varchar to_member_id FK
        bigint amount_in_paise
        varchar status
        varchar payment_method
        varchar proof_url
        timestamptz updated_at
    }
```

### 4.2 Detailed Entity Definitions

#### 1. `users` & `guest_sessions`
* **`id`** (`VARCHAR(64)` PRIMARY KEY): Canonical UUID v4.
* **`display_name`** (`VARCHAR(255)` NOT NULL): User's profile name.
* **`avatar_url`** (`TEXT`): Public avatar image or DiceBear generation URL.
* **`recovery_key_hash`** (`VARCHAR(64)`): SHA-256 hash of the client-generated 256-bit recovery key. Plaintext keys are never stored.
* **`session_token_hash`** (`VARCHAR(64)`): Active session identifier for cryptographic RLS verification.
* **`is_guest`** (`BOOLEAN`): `true` for anonymous offline guests; `false` once linked to Google.
* **`upi_id`** (`VARCHAR(128)`): Indian UPI VPA (e.g., `user@okaxis`) for direct in-app settlements.
* **`created_at`, `last_active_at`** (`TIMESTAMPTZ`): Timestamps updated via wall-clock triggers.

#### 2. `trips`
* **`id`** (`VARCHAR(64)` PRIMARY KEY): Trip UUID.
* **`name`** (`VARCHAR(255)` NOT NULL): Name of the trip (e.g., "Manali Road Trip").
* **`description`** (`TEXT`): Optional description or notes.
* **`emoji`** (`VARCHAR(32)` DEFAULT `'✈️'`): Cover emoji.
* **`cover_gradient_index`** (`INT` DEFAULT `0`): UI gradient index (0 to 5).
* **`currency_code`** (`VARCHAR(3)` DEFAULT `'INR'`): ISO 4217 currency code.
* **`creator_id`** (`VARCHAR(64)` NOT NULL): References `users(id)`.
* **`invite_code`** (`VARCHAR(12)` UNIQUE): 6-character alphanumeric code for joining trips.
* **`lifecycle_state`** (`VARCHAR(32)` DEFAULT `'active'`): `active`, `completion_pending`, `completed`, `archived`.
* **`completion_mode`** (`VARCHAR(64)`): `normal`, `admin_forced`, `timeout_consensus`.

#### 3. `trip_members`
* **`id`** (`VARCHAR(64)` PRIMARY KEY): Member UUID.
* **`trip_id`** (`VARCHAR(64)` NOT NULL REFERENCES `trips(id)` ON DELETE CASCADE).
* **`user_id`** (`VARCHAR(64)` REFERENCES `users(id)` ON DELETE SET NULL): Linked user account. `NULL` for virtual placeholders.
* **`name`** (`VARCHAR(255)` NOT NULL): Member display name inside this trip.
* **`role`** (`VARCHAR(32)` DEFAULT `'member'`): `admin`, `member`, `viewer`.
* **`is_virtual`** (`BOOLEAN` DEFAULT `FALSE`): `true` when created by another member before the person installs the app.
* **`is_claimed`** (`BOOLEAN` DEFAULT `TRUE`): `false` for unclaimed virtual spots.
* **`claim_token`** (`VARCHAR(255)`): Secret single-use token provided via claim links.
* **`merged_into_member_id`** (`VARCHAR(64)`): Pointer used when merging virtual members into real users.

#### 4. `expenses` & `expense_splits`
* **`id`** (`VARCHAR(64)` PRIMARY KEY): Expense UUID.
* **`trip_id`** (`VARCHAR(64)` NOT NULL REFERENCES `trips(id)` ON DELETE CASCADE).
* **`paid_by_member_id`** (`VARCHAR(64)` NOT NULL REFERENCES `trip_members(id)`).
* **`amount_in_paise`** (`BIGINT` NOT NULL): Total cost in paise (`₹1 = 100 paise`). **No floating-point values.**
* **`title`** (`VARCHAR(255)` NOT NULL): Expense description (e.g., "Dinner at Cafe").
* **`category`** (`VARCHAR(64)`): `food`, `transport`, `accommodation`, `entertainment`, `shopping`, `other`.
* **`split_type`** (`VARCHAR(32)` DEFAULT `'equal'`): `equal`, `percentage`, `shares`, `exact`, `adjustment`.
* **`splits`** (`JSONB`): Denormalized array of participant allocations for fast query caching.
* **`is_deleted`** (`BOOLEAN` DEFAULT `FALSE`): Soft deletion tombstone.

#### 5. `settlements`
* **`id`** (`VARCHAR(64)` PRIMARY KEY): Settlement UUID.
* **`trip_id`** (`VARCHAR(64)` NOT NULL REFERENCES `trips(id)`).
* **`from_member_id`, `to_member_id`** (`VARCHAR(64)` NOT NULL REFERENCES `trip_members(id)`).
* **`amount_in_paise`** (`BIGINT` NOT NULL): Transferred amount.
* **`status`** (`VARCHAR(32)` DEFAULT `'pending'`): `pending`, `confirmed`, `disputed`.
* **`payment_method`** (`VARCHAR(32)`): `upi`, `cash`, `bank_transfer`.
* **`proof_url`** (`TEXT`): Uploaded screenshot / transaction receipt URL.

#### 6. Lifecycle & Collaborative Requests
* **`trip_completion_requests`**: Stores 24-hour voting and consent tickets when a trip organizer initiates trip closure.
* **`trip_reopening_requests`**: Manages member petitions to reopen closed trips due to missing expenses or disputes.
* **`trip_lifecycle_history`**: Audit trail recording all state transitions, reasons, and responsible user IDs.

### 4.3 Row Level Security (RLS) & Tenant Isolation
1. **Cryptographic Identity Verification:** PostgREST requests pass the guest session token via `x-kith-session-token`. PostgreSQL resolves user identity using `kith_current_user_id()`, which hashes the header with SHA-256 and matches against `guest_sessions.session_token_hash`. Plain headers like `x-kith-account-id` are never trusted.
2. **Trip Access Policy:** A user can only `SELECT`, `INSERT`, `UPDATE`, or `DELETE` trip entities (expenses, members, settlements) if an active record exists in `trip_members` matching `trip_members.user_id = kith_current_user_id()`.
3. **Personal Finance Isolation:** Tables `personal_expenses`, `personal_debts`, and `personal_budgets` enforce strict account isolation: `user_id = kith_current_user_id()`.
4. **Tombstone Safe Deletions:** Deletes utilize soft flags (`is_deleted = true`) and recorded `clock_timestamp()` to prevent delayed-commit out-of-order resurrection.

---

## 5. Core Features & User Flows (Implemented vs. In-Progress)

```mermaid
flowchart TD
    subgraph Offline First Loop
        A[User Adds Expense] --> B[Exact Integer Paise Math]
        B --> C[(Local SQLite WAL DB)]
        C --> D[Render Fluid UI 60fps]
        C --> E[Queue into mutation_outbox]
    end

    subgraph Peer-to-Peer Mesh
        E --> F{Nearby Peers Found?}
        F -- Yes --> G[18-byte BLE Beacon Match]
        G --> H[Wi-Fi Hotspot HTTP Exchange]
        H --> I[Field-Level 3-Way Merge]
    end

    subgraph Cloud Reconciliation
        E --> J{Internet Available?}
        J -- Yes --> K[SyncService Flush Queue]
        K --> L[Render REST / Supabase RLS]
        L --> M[Realtime WebSocket Broadcast]
    end
```

### 5.1 Fully Implemented Features (Working End-to-End)

#### 1. Zero-Connectivity BLE & Wi-Fi Mesh Sync
* **How It Works:** When traveling in remote areas, devices broadcast an 18-byte privacy-preserving BLE advertisement (`[protocolVersion(1B)][tripTokenHash(4B)][deviceIdHash(8B)][userIdHash(4B)]`). Personal identities are not broadcast.
* **Data Flow:**
  1. `KithBleManager.kt` detects a peer with a matching `tripTokenHash`.
  2. Flutter's `P2PSyncService` negotiates a direct HTTP handshake over local Wi-Fi or mobile hotspot.
  3. Clients exchange outbox mutation vectors and execute `ExpenseMerge.mergeExpenses()` using field-level three-way resolution.

#### 2. Exact Integer Paise Financial Precision
* **How It Works:** Standard IEEE-754 floating-point math is banned. All calculations use `int amountInPaise`.
* **Fair Penny Remainder Distribution:** When ₹100.00 (10,000 paise) is divided among 3 members, standard math yields 3,333.33... paise. `MoneyEngine` gives 3,334 paise to the first sorted member (or priority payer) and 3,333 paise to the other two, ensuring the split sums to exactly 10,000 paise with zero penny leakage.
* **Optimal Debt Simplification:** `SettlementEngine` executes a flow graph minimization algorithm that cancels circular debts (A owes B ₹50, B owes C ₹50 $\rightarrow$ A pays C ₹50).

#### 3. On-Device AI Receipt Scanner
* **How It Works:** The camera captures a paper bill or receipt; `google_mlkit_text_recognition` extracts text blocks.
* **Spatial 2D Reconstruction:** `ReceiptParserEngine` clusters line blocks horizontally and vertically to handle multi-column restaurant bills, automatically isolating subtotal, CGST, SGST, service charges, discounts, and total amount.

#### 4. Voice Expense Input (Natural Language Parser)
* **How It Works:** `speech_to_text` records voice dictation (e.g., *"Dinner at cafe yesterday 1500 rupees paid by Rahul split equally"*).
* **Intelligence:** `AdvancedVoiceExpenseParser` extracts title, integer amount, payer, relative date, and split strategy in real-time.

#### 5. Virtual Members & Seamless Claim Token Onboarding
* **How It Works:** Trip creators can add friends who haven't installed Kith as "Virtual Members".
* **Claim Workflow:** When the friend installs the app via a claim deep link (`kith.app/join?code=XYZ&memberId=123&token=SECRET`), the system transfers all virtual expense splits and historical balances to their newly created user account without corrupting past ledgers.

#### 6. Smart Trip Completion & Consent Protocol
* **How It Works:** To prevent accidental or malicious trip locking, the creator issues a completion request. Non-creator members receive a 24-hour voting notification. If no disputes are raised within 24 hours, the trip automatically locks into a read-only state. A dispute reopening workflow allows members to request changes if an expense was missed.

#### 7. UPI Payments & Settlement Verification
* **How It Works:** Tapping "Pay via UPI" in `SettleUpView` generates a deep link intent (`upi://pay?pa=...&am=...&cu=INR`).
* **Verification Loop:** The payer uploads an optional payment screenshot. The recipient receives a real-time push notification and must click "Confirm Received" before the debt is formally cleared from the ledger.

#### 8. Native Android App Widgets
* Five native Android home screen widgets built in Kotlin:
  * `QuickAddWidgetProvider`: One-tap expense entry directly from the home screen.
  * `TripWidgetProvider`: Active trip summary, current balance, and latest activity.
  * `DebtsWidgetProvider` & `BudgetWidgetProvider`: Personal debt and budget tracking.
  * `KithSnapshotWidgetProvider`: Consolidated overview.

### 5.2 Partial / In-Progress Features
* **IPO & Portfolio Intelligence Mode:**
  * *Status:* Backend ingestion pipeline, provider integrations (IPO Guru & FinAPI), and PostgreSQL database migrations are implemented.
  * *Current State:* The client UI is currently locked to **Trip Mode** (`KithAppMode.trip`), while the financial mode toggle is partially exposed in settings under `AppExperienceMode`. Full UI exposure is slated for a future milestone.
* **Nirniq Universal Identity:**
  * *Status:* Scaffolded in `lib/core/nirniq/` and `AppConfig.enableNirniqIdentity = false`. Gate reviews 1, 2, and 3 are pending before production rollout.
* **Pure PostgreSQL Service Cutover (Backend):**
  * *Status:* `PostgresAdapter` and `MigrationRunner` are implemented. When `DATABASE_URL` is set, migrations run and queries mirror to PostgreSQL; however, backend service classes (`trip_service.js`, `expense_service.js`) still maintain in-memory Map fallbacks.

### 5.3 Planned / Missing Features
* **Realtime Live Currency FX Conversion:** Multi-currency structures exist in `CurrencyConfig`, but real-time foreign exchange rate pulling from OpenExchangeRates/ECB is currently stubbed (defaults to fixed INR rates).
* **iOS Native BLE Mesh Parity:** The iOS project compiles and runs, but the native BLE mesh discovery layer is written in Kotlin (`KithBleManager.kt`). iOS CoreBluetooth parity (`KithBleManager.swift`) is planned for the next release.
* **Web Client Polish:** While Flutter Web compiles, responsive desktop/web layouts need dedicated optimization.

---

## 6. API Endpoints, Server Actions & Realtime RPCs

All REST routes are prefixed with `/api` and feature tiered rate limiters (`authLimiter`, `mutationLimiter`, `readLimiter`).

### 6.1 Authentication Routes (`/api/auth`)
| Method | Path | Auth Required | Input Payload | Output / Response | Description |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `POST` | `/guest` | No | `{ displayName, deviceId }` | `{ user, sessionToken, recoveryKey }` | Creates anonymous guest account and salted recovery vault key. |
| `POST` | `/recover` | No | `{ recoveryKey }` | `{ user, sessionToken }` | Recovers account via salted HMAC comparison. |
| `POST` | `/sync-guest` | No | `{ accountId, sessionTokenHash, deviceId }` | `{ success: true }` | Synchronizes guest session token with cloud backend. |
| `POST` | `/google` | No | `{ idToken, deviceId }` | `{ user, sessionToken }` | Links or signs in via Google OAuth ID token. |
| `POST` | `/logout` | Yes | `{}` | `{ success: true }` | Terminates active session token. |
| `DELETE`| `/account` | Yes | `{}` | `{ success: true }` | Authoritatively purges user profile, tokens, and associations. |
| `GET` | `/me` | Yes | Headers: `Authorization: Bearer <token>` | `{ user }` | Fetches active authenticated user profile. |
| `POST` | `/payment` | Yes | `{ upiId, upiQr }` | `{ user }` | Updates user's receiving UPI VPA and QR code string. |
| `POST` | `/fcm-token` | No | `{ userId, token, deviceId, platform }` | `{ success: true }` | Registers device token for push notifications. |

### 6.2 Trip Management Routes (`/api/trips`)
| Method | Path | Auth Required | Input Payload | Output / Response | Description |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `GET` | `/` | Yes | — | `{ trips: [...] }` | Lists all trips where the user is an active member. |
| `POST` | `/` | Yes | `{ name, description, emoji, currencyCode }` | `{ trip }` | Creates a new trip and assigns creator as admin. |
| `GET` | `/preview?code=XYZ` | No | Query: `code` | `{ tripPreview }` | Returns public trip summary (name, member count) before joining. |
| `POST` | `/join` | Yes | `{ inviteCode, claimMemberId, claimToken }` | `{ trip, member }` | Joins trip; optionally claims virtual member placeholder. |
| `GET` | `/:id` | Yes | — | `{ trip, members, expenses, settlements }` | Returns comprehensive trip snapshot. |
| `PATCH`| `/:id/lifecycle` | Yes | `{ lifecycleState, reason }` | `{ trip }` | Updates trip state (`active`, `completed`, `archived`). |
| `POST` | `/:id/members` | Yes | `{ name, role, isVirtual, upiId }` | `{ member }` | Adds a new direct or virtual member to the trip. |
| `POST` | `/:id/members/merge`| Yes | `{ sourceMemberId, targetMemberId }` | `{ success: true }` | Merges virtual member transactions into a registered user. |
| `POST` | `/:id/heartbeat` | Yes | `{ memberId }` | `{ success: true }` | Updates member presence heartbeat for consent workflows. |
| `POST` | `/:id/completion-requests` | Yes | `{ memberId, note }` | `{ request }` | Issues a 24-hour trip completion voting ticket. |
| `POST` | `/:id/completion-requests/:reqId/respond` | Yes | `{ response: "YES"\|"NO", note }` | `{ request }` | Responds to trip closure request. |

### 6.3 Expense Routes (`/api/trips/:tripId/expenses`)
| Method | Path | Auth Required | Input Payload | Output / Response | Description |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `GET` | `/` | Yes | — | `{ expenses: [...] }` | Lists all active expenses for the trip. |
| `POST` | `/` | Yes | `{ title, amountInPaise, paidByMemberId, category, splitType, splits }` | `{ expense }` | Creates an expense and dispatches realtime updates. |
| `PUT` | `/:expenseId` | Yes | Partial expense payload | `{ expense }` | Updates existing expense using field-level resolution. |
| `DELETE`| `/:expenseId` | Yes | — | `{ success: true, tombstone }` | Soft-deletes an expense with an audit tombstone. |
| `GET` | `/balance/summary` | Yes | — | `{ balances, totalExpensesPaise, memberSummaries }` | Computes net balances and debt simplification graph. |
| `POST` | `/settle` | Yes | `{ fromMemberId, toMemberId, amountInPaise, method }` | `{ settlement }` | Records a debt settlement between two members. |

### 6.4 Realtime WebSocket RPCs (`ws://.../ws`)
Clients connect via `ws://.../ws?token=<sessionToken>`.

* **Client $\rightarrow$ Server Actions:**
  * `{"action": "subscribe_trip", "tripId": "..."}`: Subscribes socket to real-time events for a specific trip.
  * `{"action": "unsubscribe_trip", "tripId": "..."}`: Unsubscribes socket from trip events.
  * `{"action": "ping"}`: Client heartbeat ping; server replies with `{"type": "pong"}`.
* **Server $\rightarrow$ Client Dispatched Events:**
  * `{"type": "expense_created", "tripId": "...", "data": {...}}`
  * `{"type": "expense_updated", "tripId": "...", "data": {...}}`
  * `{"type": "expense_deleted", "tripId": "...", "data": {...}}`
  * `{"type": "member_joined", "tripId": "...", "data": {...}}`
  * `{"type": "settlement_recorded", "tripId": "...", "data": {...}}`
  * `{"type": "settlement_confirmed", "tripId": "...", "data": {...}}`

---

## 7. Authentication, State Management & Routing

### 7.1 Authentication Lifecycle
```mermaid
sequenceDiagram
    autonumber
    actor User
    participant App as Kith Client
    participant Vault as FlutterSecureStorage
    participant Server as Kith Backend / Supabase
    
    User->>App: Launch App (First Time)
    App->>App: Generate 256-bit Recovery Key (entropy)
    App->>App: Compute SHA-256(Recovery Key) -> Hash
    App->>Vault: Persist Salted Recovery Key
    App->>Server: POST /api/auth/guest { sessionTokenHash, deviceId }
    Server-->>App: 201 Created { user, sessionToken }
    App->>App: Enter Guest Mode (Full Feature Access)
    
    opt Link Google Identity Later
        User->>App: Tap "Link Google Account"
        App->>Server: POST /api/auth/google { idToken }
        Server->>Server: Validate Google Token
        Server->>Server: Merge Guest Profile & Keep Ledger Intact
        Server-->>App: 200 OK { user, isGuest: false }
    end
```

1. **Zero-Friction Guest Onboarding:** Users are never blocked by login walls. On cold start, Kith generates a high-entropy 256-bit recovery key, persists it in encrypted storage, and registers an anonymous guest session.
2. **Cryptographic Account Recovery:** If a user switches phones, they paste their recovery key. The server computes a salted HMAC and verifies it against `recovery_key_hash` in constant time, recovering all trips without requiring passwords or emails.
3. **Session Token Hardening:** PostgREST requests pass the session token in `x-kith-session-token`. Database triggers verify ownership via SHA-256 hash match against `guest_sessions.session_token_hash`.

### 7.2 Global State Management
* **Architectural Flow:**
  $$\text{View (UI)} \longleftrightarrow \text{ViewModel (ChangeNotifier)} \longleftrightarrow \text{Repository} \longleftrightarrow \text{SyncService / LocalDatabaseService}$$
* **Core ViewModels:**
  * `AuthViewModel`: Manages active user profile, guest vs. linked state, and recovery credentials.
  * `HomeViewModel`: Manages dashboard aggregations, cached trip lists, and active sync status.
  * `TripDetailViewModel`: Manages trip-specific ledgers, expense lists, member rosters, and balance calculations.
  * `AddExpenseViewModel`: Handles expense drafting, participant selection, split calculations (`MoneyEngine`), OCR receipt ingestion, and voice dictation.
* **`AppEventBus`:** Decoupled in-memory event stream allowing cross-ViewModel updates (e.g., notifying `HomeViewModel` to refresh balances when an expense is added inside `TripDetailViewModel`).

### 7.3 Navigation & Routing (`AppRouter`)
* **Framework:** `go_router: ^17.5.0`
* **Root Route Guard:** Directs users from `/splash` to `/onboarding` (if first run) or `/home`.
* **Deep Link Redaction:** To protect user privacy in logs, `AppRouter.redactDeepLink()` sanitizes sensitive query parameters (`token`, `claimToken`, `secret`, `key`) before printing to logcat or sending to analytics:
  ```dart
  // Example:
  // Input:  kith.app/join?code=MANALI&token=SECRET_123
  // Output: kith.app/join?code=MANALI&token=[REDACTED]
  ```
* **Primary Route Registry:**
  * `/splash` $\rightarrow$ Startup verification, migrations, and redirect.
  * `/home` $\rightarrow$ Three-tab container (`DashboardTab`, `TripsHomeTab`, `ProfileHomeTab`).
  * `/trip/:tripId` $\rightarrow$ Main trip dashboard with tabbed ledger, balances, and radar sheet.
  * `/trip/:tripId/add-expense` $\rightarrow$ Multi-tab expense creator (Manual, Receipt OCR, Voice).
  * `/trip/:tripId/members` $\rightarrow$ Member management, virtual participant addition, and claim link generation.
  * `/join-trip` $\rightarrow$ Universal join handler for QR scans, 6-character codes, and claim links.
  * `/settings` $\rightarrow$ Master settings, theme toggles, currency selection, and cloud options.

---

## 8. Known Bugs, Technical Debt & Environment Setup

### 8.1 Bug & Remediation Status (from `docs/audits/bug-and-risk-register.md`)
| Bug ID | Severity | Description | Status | Verification Reference |
| :---: | :---: | :--- | :---: | :--- |
| **BUG-01** | **P0** | **Blind Table Wipes on Sync**: Pre-sync `DELETE FROM expenses` erased local offline expenses waiting in the outbox. | **FIXED** | `test/data_integrity_and_granular_storage_test.dart` |
| **BUG-02** | **P0** | **Cross-Account Cache Leakage**: Deleting an account did not purge in-memory caches, exposing trips to new accounts. | **FIXED** | `test/architectural_audit_remediation_test.dart` |
| **BUG-03** | **P0** | **Plaintext Token Leak in Recovery Vault**: Raw bearer tokens were previously serialized into unencrypted SharedPreferences XML. | **FIXED** | Verified encrypted with `FlutterSecureStorage`. |
| **BUG-04** | **P1** | **Dropped `paidByMap` in ViewModel**: `AddExpenseViewModel` dropped multi-payer split maps on save. | **FIXED** | `test/multi_payer_expense_split_test.dart` |
| **BUG-05** | **P1** | **Member ID Key Mismatch**: `paidByMap` serialized DB auto-increment IDs instead of canonical UUIDs. | **FIXED** | Verified standard UUID v4 serialization. |
| **BUG-06** | **P1** | **Stale Tombstone Deletion Gap**: `expense_tombstones` populated without removing active row from SQLite `expenses`. | **FIXED** | Atomic SQLite deletion transaction implemented. |
| **BUG-10** | **P2** | **Node.js Test Runner Hanging**: Background WebSocket intervals prevented Node test runners from exiting cleanly. | **FIXED** | Added `.unref()` to all interval timers; tests exit cleanly in <800ms. |
| **BUG-11** | **P3** | **Responsive Layout Overflow in Landscape**: Fixed bottom padding in `SettleUpView` caused 42px RenderFlex overflow. | **FIXED** | Wrapped in adaptive `SingleChildScrollView` with safe areas. |

### 8.2 Technical Debt & Areas Needing Attention
1. **Dual-Write Client Storage Layer (P2):** Currently, `LocalStorageService` performs dual writes to both SQLite (`LocalDatabaseService`) and legacy SharedPreferences tables for backwards compatibility. A clean deprecation path should retire the SharedPreferences mirror in favor of pure SQLite WAL operations.
2. **Domain Separation for IPO System (P2):** Extraneous stock market and IPO allotment code (`server/src/routes/ipo_routes.js`, `supabase/migrations/20261031000002_ipo_management_system.sql`) currently resides within the repository. This should be decoupled into a standalone microservice or package.
3. **Stateless Cloud Backend Hosting Risk (P1):** When running on Render free tier without an attached PostgreSQL instance (`DATABASE_URL`), container sleep/restart cycles reset `server/data_storage/*.json`. Production deployments must always supply a persistent `DATABASE_URL`.

### 8.3 Environment Variables & Configuration

#### Client Compile-Time Variables (`--dart-define`)
```bash
# Backend REST and WebSocket URLs (defaults to production Render backend if omitted)
--dart-define=API_URL=https://splittrip-4es6.onrender.com/api
--dart-define=WS_URL=wss://splittrip-4es6.onrender.com/ws
--dart-define=APP_ENV=production

# Supabase Cloud Configuration (Fails closed in dev if missing)
--dart-define=SUPABASE_URL=https://your-project.supabase.co
--dart-define=SUPABASE_ANON_KEY=your-supabase-anon-key
```

#### Backend Environment Variables (`server/.env`)
```ini
# Server Port & Environment
PORT=3000
NODE_ENV=production

# Authoritative PostgreSQL Database URL
DATABASE_URL=postgresql://postgres:[PASSWORD]@[HOST]:5432/postgres?sslmode=require

# External IPO Data Providers (Optional / Server-Side Only)
IPO_GURU_API_KEY=your_ipo_guru_api_key_here
FINAPI_API_KEY=your_finapi_api_key_here

# Firebase Cloud Messaging Service Account (for push notifications)
FIREBASE_PROJECT_ID=your-project-id
FIREBASE_CLIENT_EMAIL=firebase-adminsdk-xxx@your-project-id.iam.gserviceaccount.com
FIREBASE_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n"
```

### 8.4 How to Run and Verify Locally

#### 1. Setup Backend
```bash
# Navigate to server directory and install dependencies
cd server
npm install

# Run the complete test suite (40+ test files, executes in ~1s)
npm test

# Start the development server
npm start
# Health endpoint available at: http://localhost:3000/health
# WebSocket server active at:   ws://localhost:3000/ws
```

#### 2. Setup Client (Flutter)
```bash
# Return to workspace root and install packages
cd ..
flutter pub get

# Run static analysis to verify code quality
flutter analyze

# Run Flutter unit and integration tests
flutter test

# Run on a connected Android device or emulator
flutter run
```

#### 3. Build Production Standalone APK
```bash
flutter build apk --release --dart-define=APP_ENV=production
# Output generated at: build/app/outputs/flutter-apk/app-release.apk
```

---

## 9. Next Steps for Incoming Engineers

1. **Review Architecture Decision Records:** Read `docs/architecture/architecture-decision-records.md` and `docs/architecture/sync-architecture.md` to understand why vector clocks, integer paise, and BLE beacons were selected.
2. **Execute Local Test Suites:** Run `npm test --prefix server` and `flutter test test/offline_first_sync_engine_test.dart` to observe how offline queueing and 3-way merges work in practice.
3. **Inspect the Outbox State Machine:** Examine `lib/data/services/sync_service.dart` and `server/src/services/operation_sync_service.js`—this is the core engine that powers all collaborative offline magic in Kith.
