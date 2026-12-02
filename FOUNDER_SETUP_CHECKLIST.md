# Kith v3 — Founder Setup & Deployment Checklist

> **Living Document:** This checklist tracks every manual action required outside the codebase (Supabase, Storage, Render, Android release builds, and live multi-device QA). Whenever a new feature introduces a manual setup step, it is appended here with `[ ]` checkboxes.

---

## 1. Supabase Database Migration (Kith v3 Tables & RLS)

Run the isolated Kith v3 PostgreSQL schema so trips, expenses, diary entries, live postcards, communities, votes, and idempotent outbox mutations persist across devices.

- [ ] **1.1 Open Supabase Dashboard**
  1. Go to [https://supabase.com/dashboard](https://supabase.com/dashboard) and sign in.
  2. Click on your **Kith** project.
- [ ] **1.2 Open SQL Editor**
  1. In the left sidebar, click **SQL Editor** (`</>` icon).
  2. Click **+ New Query**.
- [ ] **1.3 Run the Kith v3 Migration Script**
  1. Open [`supabase/migrations_v3/20261129000001_v3_social_travel_schema.sql`](supabase/migrations_v3/20261129000001_v3_social_travel_schema.sql) in your editor.
  2. Select **all** contents (`Ctrl+A` / `Cmd+A`) and copy (`Ctrl+C`).
  3. Paste into the Supabase SQL Editor and click **Run** (`Ctrl+Enter`).
  4. **Expected output:** `Success. No rows returned` (or `Query executed successfully`).
- [ ] **1.4 Verify All 13 Kith v3 Tables in Table Editor**
  1. In the left sidebar, click **Table Editor**.
  2. Confirm all 13 tables exist:
     - `v3_communities`
     - `v3_social_posts`
     - `v3_post_votes`
     - `v3_diary_entries`
     - `v3_friendships`
     - `v3_user_follows`
     - `v3_trips`
     - `v3_trip_stays`
     - `v3_trip_places`
     - `v3_trip_expenses`
     - `v3_trip_settlements`
     - `v3_trip_moments`
     - `v3_idempotent_mutations`

### Troubleshooting (SQL Migration)
- **`relation already exists`**: Safe to ignore if re-running (`CREATE TABLE IF NOT EXISTS` is used throughout).
- **`permission denied` or `must be owner`**: Ensure you are logged into the Supabase Dashboard as the project Owner/Admin and running in the `postgres` role (default in SQL Editor).

---

## 2. Supabase Storage Bucket Setup (`kith-v3-media`)

Compressed trip photos, Live Postcards, diary photos, and expense receipts are uploaded to this bucket.

- [ ] **2.1 Create the `kith-v3-media` Bucket**
  1. In **Supabase Dashboard**, click **Storage** in the left sidebar.
  2. Click **New bucket**.
  3. Set **Name of bucket** to exact string: `kith-v3-media`
  4. Toggle **Public bucket** **ON** (so `getPublicUrl` / `/storage/v1/object/public/kith-v3-media/...` renders photos across devices without expiring signed URLs).
  5. Optional: Set **File size limit** to `5 MB` and **Allowed MIME types** to `image/jpeg, image/png, image/webp`.
  6. Click **Save**.
- [ ] **2.2 Configure Storage RLS Policies (Prevent `403 Unauthorized`)**
  1. In **Storage** $\rightarrow$ **Policies**, find `kith-v3-media` (under `storage.objects`) and click **New Policy** (or run the SQL below in **SQL Editor**):
  ```sql
  -- Public read for kith-v3-media
  CREATE POLICY "Public Read kith-v3-media"
  ON storage.objects FOR SELECT
  USING (bucket_id = 'kith-v3-media');

  -- Allow uploads (authenticated + anon client uploads for guest-first v3)
  CREATE POLICY "Allow Uploads kith-v3-media"
  ON storage.objects FOR INSERT
  WITH CHECK (bucket_id = 'kith-v3-media');

  -- Allow deleting own/bucket objects during cleanup
  CREATE POLICY "Allow Delete kith-v3-media"
  ON storage.objects FOR DELETE
  USING (bucket_id = 'kith-v3-media');
  ```
  2. **Expected output:** `Success. No rows returned` and 3 active policies shown under `kith-v3-media`.

### Troubleshooting (Storage)
- **`403 Unauthorized` or `new row violates row-level security policy` on upload:** Check that the bucket name is spelled *exactly* `kith-v3-media` and the `INSERT` policy on `storage.objects` is enabled.

---

## 3. Render Backend Deployment & Mandatory `DATABASE_URL` Binding

Without `DATABASE_URL`, the Node.js backend falls back to ephemeral local JSON files that wipe on every Render restart/deploy.

- [ ] **3.1 Copy PostgreSQL Connection String from Supabase**
  1. In **Supabase Dashboard**, go to **Project Settings** (gear icon) $\rightarrow$ **Database**.
  2. Under **Connection string** $\rightarrow$ select **URI** (recommended: **Transaction pooler** on port `6543` or **Session pooler** on port `5432` for IPv4 compatibility on Render).
  3. Copy the URI, e.g.:
     `postgresql://postgres.<project-ref>:<YOUR_DB_PASSWORD>@aws-0-<region>.pooler.supabase.com:6543/postgres`
  4. Replace `<YOUR_DB_PASSWORD>` with your actual database password.
     - *Important:* If your password contains special characters (`@`, `#`, `$`, `%`, `/`, `:`), URL-encode them first (e.g., `@` $\rightarrow$ `%40`, `#` $\rightarrow$ `%23`).
- [ ] **3.2 Configure Render Environment Variables**
  1. Open [https://dashboard.render.com](https://dashboard.render.com) and select your **Kith** Web Service (e.g. `splittrip-4es6`).
  2. In the left menu, click **Environment**.
  3. Add or verify these exact keys:
     - `DATABASE_URL` = `<your Supabase PostgreSQL URI from step 3.1>`
     - `SUPABASE_URL` = `https://<project-ref>.supabase.co` (from **Supabase Settings $\rightarrow$ API**)
     - `SUPABASE_SERVICE_ROLE_KEY` = `<service_role secret>` (from **Supabase Settings $\rightarrow$ API** — *never* put this key in Flutter!)
     - `NODE_ENV` = `production`
  4. Click **Save Changes**.
- [ ] **3.3 Deploy Latest Commit & Verify Persistence**
  1. Click **Manual Deploy** $\rightarrow$ **Deploy latest commit** (if saving env vars did not auto-redeploy).
  2. Wait for the build & live logs to show `PostgreSQL` connected cleanly (no ephemeral JSON fallback warnings).
  3. Open `https://splittrip-4es6.onrender.com/health` in your browser.
  4. **Expected output:** HTTP `200` JSON:
     ```json
     {
       "status": "healthy",
       "ok": true,
       "service": "kith-backend",
       "environment": "production",
       "version": "1.0.0"
     }
     ```
  5. Open `https://splittrip-4es6.onrender.com/ready` and confirm HTTP `200` ready status.

---

## 4. Flutter App Environment Wiring & 2-Device Live Sync Verification

By default, `AppConfig.baseUrl` points to `https://splittrip-4es6.onrender.com/api`. Pass your Supabase URL & Anon Key via `--dart-define` when running or building `lib/main_v3.dart`.

- [ ] **4.1 Build the Release APK for Kith v3**
  Run from the repository root (`e:\PROJECTS\SplitTrip`):
  ```powershell
  C:\flutter\bin\flutter.bat build apk --release --flavor prod -t lib/main_v3.dart `
    --dart-define=APP_ENV=production `
    --dart-define=API_URL=https://splittrip-4es6.onrender.com/api `
    --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
    --dart-define=SUPABASE_ANON_KEY=<your-supabase-anon-key>
  ```
  - **Expected output:** `✓ Built build\app\outputs\flutter-apk\app-prod-release.apk`.
- [ ] **4.2 Run the 5-Minute 2-Device Live Sync & Offline Test**
  Install the APK on **Device A** and **Device B**:
  1. **Create Trip (Device A):** Open **Trips** $\rightarrow$ **+ New Trip** $\rightarrow$ create `"Goa Weekend"` $\rightarrow$ copy the 6-character **Invite Code** (e.g. `GOA412`).
  2. **Join Trip (Device B):** Open **Trips** $\rightarrow$ **Join with Code** $\rightarrow$ enter `GOA412` $\rightarrow$ verify `"Goa Weekend"` opens with the same members, stays, places, expenses, and balances.
  3. **Offline Mutation Test (Device A):** Turn **Airplane Mode ON** $\rightarrow$ add a custom expense (`₹1,200 Dinner`) and a Diary Entry with a photo $\rightarrow$ verify both appear immediately in the UI and outbox badge increments.
  4. **Reconnect & Zero-Duplicate Sync:** Turn **Airplane Mode OFF** $\rightarrow$ wait a few seconds (or pull-to-sync) $\rightarrow$ verify the outbox drains to `0`, the compressed photo URL loads from `kith-v3-media`, and **Device B** receives the expense + diary entry with **zero duplicate rows**.

---

## 5. Change Log / Future Founder Tasks

> Whenever a new feature requires manual setup outside the repository, append a new dated section below with `[ ]` checkboxes.

- **2026-11-29:** Initial Kith v3 checklist created (Supabase v3 schema migration, `kith-v3-media` Storage bucket + RLS, Render `DATABASE_URL` binding, and 2-device APK sync verification).
- [ ] *(Upcoming)* **Android Release Signing Keystore:** Configure `android/key.properties` and upload keystore before Play Store `.aab` release.
- [ ] *(Upcoming)* **Custom Domain & Deep-Link AssetLinks:** Host `.well-known/assetlinks.json` for verified `https://` trip invite links.
- [ ] *(Upcoming)* **UPI Deep-Link Live Verification:** Test real `upi://pay` handoff on a physical Indian banking device (GPay / PhonePe / Paytm).

---

## 6. Android In-Place Update & Release Signing Workflow (Original Kith App)

To guarantee **100% seamless in-place Android updates** (zero uninstall prompts, zero SQLite/Kith ID data loss):

1. **Immutable Application IDs (`android/app/build.gradle.kts`):**
   - `prod`: `com.nirniq.kith`
   - `beta`: `com.nirniq.kith.beta`
   Never change these IDs once distributed.
2. **Consistent Release Keystore (`android/key.properties`):**
   - Release builds require `android/key.properties` + your `.jks` keystore (or `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD` env vars). `buildTypes.release` fails fast if missing so a release build can never be signed with an ephemeral debug key.
3. **Increment `version` in `pubspec.yaml`:**
   - Bump `version: X.Y.Z+BUILD_NUMBER` (currently `2.0.26+4029`) so `versionCode` is strictly greater than previously installed builds.
4. **Build & Install Update:**
   ```powershell
   # Direct APK update (sideload / ADB)
   C:\flutter\bin\flutter.bat build apk --release --flavor prod -t lib/main_prod.dart
   adb install -r build\app\outputs\flutter-apk\app-prod-release.apk

   # Play Store App Bundle (.aab)
   C:\flutter\bin\flutter.bat build appbundle --release --flavor prod -t lib/main_prod.dart
   ```
