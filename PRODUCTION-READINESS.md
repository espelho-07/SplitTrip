# Production Readiness Audit — SplitTrip (Kith)

**Audit Type:** Read-Only Production Readiness Assessment  
**Overall Verdict:** **NO-GO for Production Release** until `CRITICAL` Security, Database Integrity, and Observability blockers are resolved.  

---

## 1. Release Gate Summary

| Gate Area | Status | Primary Blocker(s) |
| :--- | :---: | :--- |
| **Authentication & API Security** | **FAIL** | Unauthenticated account takeover on `/api/auth/nirniq` & `/api/auth/google`; hardcoded client reviewer backdoor; hardcoded App Lock recovery fallback |
| **Backend Database & Concurrency** | **FAIL** | Fire-and-forget async PostgreSQL mirroring (`db.runInTransaction` does not wrap PG); synchronous full-table `fs.writeFileSync` |
| **Client SQLite & Offline Sync** | **FAIL** | `INSERT OR REPLACE` cascade deletion hazard on `trips` -> `trip_members`; outbox rewrite race condition; 429 misclassified as auth pause |
| **Observability & Crash Reporting** | **FAIL** | Zero client crash reporting (`Crashlytics`/`Sentry`), zero `FlutterError.onError`/`PlatformDispatcher.instance.onError`, backend `uncaughtException` does not exit |
| **Android Build & Store Compliance** | **WARN** | `sqlite3_flutter_libs: ^0.6.0+eol`, `checkReleaseBuilds = false`, missing `READ_CONTACTS` manifest entry, missing ML Kit Face Detection ProGuard keep rule |
| **Test Suite Health** | **FAIL** | 3 widget test suites fail to compile; 20+ legacy UI-copy failures; 320dp `AddExpenseView` overflow |

---

## 2. Detailed Production Readiness Findings

### 2.1 [CRITICAL] [Confirmed] Zero Client Crash Reporting & Unhandled Error Capture
- **Locations:** `pubspec.yaml:30-72` (no `firebase_crashlytics` or `sentry_flutter`), `lib/main.dart:1-6`, `lib/main_prod.dart:1-8`, `lib/app_bootstrap.dart:68-301`, `lib/core/logging/diagnostic_logger.dart:50-225`
- **Why Problematic:** Neither `FlutterError.onError`, `PlatformDispatcher.instance.onError`, nor `runZonedGuarded` is wired anywhere in `lib/`. `DiagnosticLogger` stores only 500 entries in memory and only prints when `kDebugMode` is true (`diagnostic_logger.dart:222`). Production crashes, isolate errors, and sync failures are completely invisible.
- **Professional Fix:** Integrate `firebase_crashlytics` (or `sentry_flutter`), wire `FlutterError.onError` and `PlatformDispatcher.instance.onError` in `lib/app_bootstrap.dart`, and forward sanitized `DiagnosticLogger` error events as non-fatal breadcrumbs.

### 2.2 [HIGH] [Confirmed] Backend `uncaughtException` Handler Swallows Fatal Errors Without Exiting
- **Location:** `server/src/server.js:44-50`
- **Why Problematic:** `process.on('uncaughtException', ...)` logs the error and continues running. In Node.js, continuing after an uncaught exception leaves memory, locks, and sockets in an undefined state.
- **Professional Fix:** Log the error, attempt a bounded close, and exit (`process.exit(1)`) so the process supervisor restarts a clean instance.

### 2.3 [HIGH] [Confirmed] End-of-Life (`+eol`) SQLite Native Dependency
- **Locations:** `pubspec.yaml:59` (`sqlite3_flutter_libs: ^0.6.0+eol`), `pubspec.lock` (`sqlite3_flutter_libs: 0.6.0+eol`)
- **Why Problematic:** `sqlite3_flutter_libs` `0.6.0+eol` is end-of-life and lacks ongoing security patches and Google Play 16KB page-size alignment guarantees for Android 15+.
- **Professional Fix:** Migrate to `sqlcipher_flutter_libs` (which also addresses unencrypted local SQLite) or `sqlite3` 3.x native build hooks and verify 16KB ELF alignment.

### 2.4 [HIGH] [Confirmed] Missing `READ_CONTACTS` Manifest Declaration & Missing ML Kit Face Detection ProGuard Rule
- **Locations:**
  - `lib/core/services/kith_contacts_service.dart:37`, `lib/core/services/permission_service.dart:27, 40` vs `android/app/src/main/AndroidManifest.xml:1-26` (no `READ_CONTACTS`)
  - `pubspec.yaml:71` (`google_mlkit_face_detection: ^1.0.3`), `lib/v3_social/engine/on_device_face_clusterer.dart:5` vs `android/app/proguard-rules.pro:31-38` (keeps `barcode`, `text`, `common`, omits `com.google.mlkit.vision.face.**`), `android/app/build.gradle.kts:110-111` (`isMinifyEnabled = true`)
- **Why Problematic:** Android immediately denies `Permission.contacts` if undeclared in `AndroidManifest.xml`. R8 minification in release builds can strip `com.google.mlkit.vision.face.**` classes/callbacks.
- **Professional Fix:** Add `<uses-permission android:name="android.permission.READ_CONTACTS"/>` (or remove unused contacts permission requests) and add `-keep class com.google.mlkit.vision.face.** { *; }` to `proguard-rules.pro`.

### 2.5 [MEDIUM] [Confirmed] Android Release Lint Suppressed & Backup Attribute Conflict
- **Locations:** `android/app/build.gradle.kts:140-144` (`checkReleaseBuilds = false`, `abortOnError = false`, `disable += listOf("InvalidPackage", "FullBackupContent")`), `android/app/src/main/AndroidManifest.xml:33-35` (`android:allowBackup="false"` alongside `fullBackupContent` and `dataExtractionRules`)
- **Why Problematic:** Suppressing release lint hides manifest/API errors before Play Store upload; `allowBackup="false"` contradicts the XML backup rule files.
- **Professional Fix:** Re-enable `checkReleaseBuilds = true` and `abortOnError = true`, fix surfaced lint issues, and remove conflicting backup XML attributes if `allowBackup="false"` is intended.

### 2.6 [MEDIUM] [Confirmed] Incomplete Graceful Shutdown & Deployment Config Hardening
- **Locations:** `server/src/server.js:53-69` (`SIGTERM`/`SIGINT` do not close `dbManager` PG pool or set a force-exit timeout), `docker-compose.yml:20-21` (hardcoded `kith_secure_password_change_me`, `CORS_ORIGIN=*` with `NODE_ENV=production`, missing `healthcheck` on `kith-backend`), `render.yaml:10, 14` (`plan: free`, `NODE_ENV=staging`)
- **Why Problematic:** Unclosed PG pools delay rolling deploys; hardcoded credentials and `CORS_ORIGIN=*` weaken container deployments.
- **Professional Fix:** Close `dbManager` in `SIGTERM`/`SIGINT` with a 10s force-exit timer, parameterize `docker-compose.yml` via env vars, add a `healthcheck` block, and use `NODE_ENV=production` + paid/non-sleeping Render tier for production.

### 2.7 [LOW] [Confirmed] Broad Android Permissions & Locale Filter Mismatch
- **Locations:** `android/app/src/main/AndroidManifest.xml:3-8` (`READ_MEDIA_VIDEO`, `RECORD_AUDIO`, `ACCESS_FINE_LOCATION`), `lib/v3_social/engine/smart_gallery_scanner.dart:110` (`RequestType.common`), `android/app/build.gradle.kts:52` (`localeFilters += listOf("en", "hi")` despite 13 translation files in `lib/core/localization/translations/`)
- **Why Problematic:** `READ_MEDIA_VIDEO` and `RECORD_AUDIO` (while Voice AI shows `"COMING SOON"`) risk Google Play policy scrutiny; `localeFilters` strips 11 supported app locales from Android builds.
- **Professional Fix:** Remove `READ_MEDIA_VIDEO` / `RECORD_AUDIO` until shipped (switch `RequestType.common` to `RequestType.image`), and update `localeFilters` to match supported app locales.

### 2.8 [INFORMATIONAL] Verified Production Positives
- `server/src/app.js:26-89, 106-146` exposes `/health`, `/healthz`, `/api/health`, `/ready` (with 3s PG `SELECT 1` check) and structured JSON stdout request logs.
- `android/app/src/main/res/xml/network_security_config.xml:4` enforces `cleartextTrafficPermitted="false"`.
- `android/app/build.gradle.kts:65-91` requires release signing configuration (`key.properties` or env vars) and fails `*Release` Gradle tasks if missing.
