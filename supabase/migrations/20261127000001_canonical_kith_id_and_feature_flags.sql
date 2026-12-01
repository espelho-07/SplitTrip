-- ==============================================================================
-- Kith Supabase Migration: 20261127000001_canonical_kith_id_and_feature_flags.sql
-- 1. Enforces canonical, immutable, unique kith_id (`KITH-XXXX-XXXX`) across users and guest_sessions
-- 2. Updates secure RPCs (`kith_register_guest_session` & `kith_recover_guest_account`)
-- 3. Adds `app_feature_flags` table with RLS read access for remote flag overrides
-- ==============================================================================

-- ─── 1. Canonical Kith ID Generator & Normalization Helpers ───────────────────
CREATE OR REPLACE FUNCTION kith_generate_canonical_kith_id()
RETURNS VARCHAR(16)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    alphabet CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    raw_bytes BYTEA;
    p1 TEXT := '';
    p2 TEXT := '';
    i INT;
    candidate VARCHAR(16);
    exists_in_users BOOLEAN;
    exists_in_guests BOOLEAN;
BEGIN
    LOOP
        raw_bytes := extensions.gen_random_bytes(8);
        p1 := '';
        p2 := '';
        FOR i IN 0..3 LOOP
            p1 := p1 || substr(alphabet, (get_byte(raw_bytes, i) % 32) + 1, 1);
            p2 := p2 || substr(alphabet, (get_byte(raw_bytes, i + 4) % 32) + 1, 1);
        END LOOP;
        candidate := 'KITH-' || p1 || '-' || p2;

        SELECT EXISTS(SELECT 1 FROM users WHERE kith_id = candidate) INTO exists_in_users;
        SELECT EXISTS(SELECT 1 FROM guest_sessions WHERE kith_id = candidate) INTO exists_in_guests;
        IF NOT exists_in_users AND NOT exists_in_guests THEN
            RETURN candidate;
        END IF;
    END LOOP;
END;
$$;

-- ─── 2. Add & Backfill Canonical kith_id Columns ──────────────────────────────
ALTER TABLE users ADD COLUMN IF NOT EXISTS kith_id VARCHAR(16);
ALTER TABLE guest_sessions ADD COLUMN IF NOT EXISTS kith_id VARCHAR(16);

-- First synchronize matching account IDs between users & guest_sessions if one already has a kith_id
UPDATE users u
SET kith_id = gs.kith_id
FROM guest_sessions gs
WHERE u.id = gs.id
  AND u.kith_id IS NULL
  AND gs.kith_id ~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$';

UPDATE guest_sessions gs
SET kith_id = u.kith_id
FROM users u
WHERE gs.id = u.id
  AND gs.kith_id IS NULL
  AND u.kith_id ~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$';

-- Deterministically backfill all remaining guest_sessions rows
UPDATE guest_sessions
SET kith_id = kith_generate_canonical_kith_id()
WHERE kith_id IS NULL OR kith_id !~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$';

-- Copy backfilled guest_sessions kith_id into matching users rows, then fill any remaining users rows
UPDATE users u
SET kith_id = gs.kith_id
FROM guest_sessions gs
WHERE u.id = gs.id
  AND (u.kith_id IS NULL OR u.kith_id !~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$');

UPDATE users
SET kith_id = kith_generate_canonical_kith_id()
WHERE kith_id IS NULL OR kith_id !~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$';

-- Enforce NOT NULL, CHECK format, and UNIQUE indexes
ALTER TABLE users ALTER COLUMN kith_id SET NOT NULL;
ALTER TABLE guest_sessions ALTER COLUMN kith_id SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_users_kith_id_format') THEN
        ALTER TABLE users ADD CONSTRAINT chk_users_kith_id_format CHECK (kith_id ~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_guest_sessions_kith_id_format') THEN
        ALTER TABLE guest_sessions ADD CONSTRAINT chk_guest_sessions_kith_id_format CHECK (kith_id ~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_users_kith_id') THEN
        ALTER TABLE users ADD CONSTRAINT uq_users_kith_id UNIQUE (kith_id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_guest_sessions_kith_id') THEN
        ALTER TABLE guest_sessions ADD CONSTRAINT uq_guest_sessions_kith_id UNIQUE (kith_id);
    END IF;
END;
$$;

CREATE UNIQUE INDEX IF NOT EXISTS idx_users_kith_id ON users(kith_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_guest_sessions_kith_id ON guest_sessions(kith_id);

-- ─── 3. Enforce Database-Level Immutability Trigger ───────────────────────────
CREATE OR REPLACE FUNCTION kith_enforce_immutable_kith_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.kith_id IS NULL OR NEW.kith_id !~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
            NEW.kith_id := kith_generate_canonical_kith_id();
        ELSE
            NEW.kith_id := upper(trim(NEW.kith_id));
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        IF OLD.kith_id IS NOT NULL AND NEW.kith_id IS DISTINCT FROM OLD.kith_id THEN
            RAISE EXCEPTION 'kith_id is immutable and cannot be changed once assigned';
        END IF;
        RETURN NEW;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_users_immutable_kith_id ON users;
CREATE TRIGGER trg_users_immutable_kith_id
    BEFORE INSERT OR UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION kith_enforce_immutable_kith_id();

DROP TRIGGER IF EXISTS trg_guest_sessions_immutable_kith_id ON guest_sessions;
CREATE TRIGGER trg_guest_sessions_immutable_kith_id
    BEFORE INSERT OR UPDATE ON guest_sessions
    FOR EACH ROW EXECUTE FUNCTION kith_enforce_immutable_kith_id();

-- ─── 4. Hardened RLS Policies for `users` (Protecting kith_id) ────────────────
ALTER TABLE users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_owner_select" ON users;
CREATE POLICY "users_owner_select" ON users
    FOR SELECT TO anon, authenticated
    USING (id = kith_current_user_id());

DROP POLICY IF EXISTS "users_owner_insert" ON users;
CREATE POLICY "users_owner_insert" ON users
    FOR INSERT TO anon, authenticated
    WITH CHECK (id = kith_current_user_id());

DROP POLICY IF EXISTS "users_owner_update" ON users;
CREATE POLICY "users_owner_update" ON users
    FOR UPDATE TO anon, authenticated
    USING (id = kith_current_user_id())
    WITH CHECK (id = kith_current_user_id());

-- ─── 5. Update Guest Registration & Recovery RPCs for kith_id ─────────────────
CREATE OR REPLACE FUNCTION kith_register_guest_session(
    p_account_id TEXT,
    p_recovery_key_hash TEXT,
    p_salt TEXT,
    p_session_token_hash TEXT,
    p_display_name TEXT,
    p_device_id TEXT,
    p_kith_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    existing_id TEXT;
    existing_kith_id VARCHAR(16);
    assigned_kith_id VARCHAR(16);
    caller_id TEXT;
BEGIN
    IF p_account_id IS NULL OR length(p_account_id) < 5 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid account ID');
    END IF;

    IF p_session_token_hash IS NULL OR length(p_session_token_hash) <> 64 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid session token hash');
    END IF;

    SELECT id, kith_id INTO existing_id, existing_kith_id
    FROM guest_sessions
    WHERE id = p_account_id;

    IF existing_id IS NOT NULL THEN
        caller_id := kith_current_user_id();
        IF caller_id IS NULL OR caller_id <> p_account_id THEN
            RETURN jsonb_build_object('success', false, 'error', 'Account exists and caller is unauthorized');
        END IF;

        assigned_kith_id := COALESCE(existing_kith_id, kith_generate_canonical_kith_id());

        UPDATE guest_sessions
        SET session_token_hash = p_session_token_hash,
            display_name = COALESCE(NULLIF(p_display_name, ''), display_name),
            device_id = COALESCE(p_device_id, device_id),
            last_seen_at = NOW()
        WHERE id = p_account_id;
    ELSE
        IF p_kith_id IS NOT NULL AND upper(trim(p_kith_id)) ~ '^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
            IF NOT EXISTS (SELECT 1 FROM guest_sessions WHERE kith_id = upper(trim(p_kith_id))) THEN
                assigned_kith_id := upper(trim(p_kith_id));
            ELSE
                assigned_kith_id := kith_generate_canonical_kith_id();
            END IF;
        ELSE
            assigned_kith_id := kith_generate_canonical_kith_id();
        END IF;

        INSERT INTO guest_sessions (
            id,
            kith_id,
            recovery_key,
            anonymous_token,
            session_token_hash,
            display_name,
            device_id,
            created_at,
            last_seen_at
        ) VALUES (
            p_account_id,
            assigned_kith_id,
            p_recovery_key_hash,
            p_salt,
            p_session_token_hash,
            COALESCE(NULLIF(p_display_name, ''), 'Traveler'),
            p_device_id,
            NOW(),
            NOW()
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'accountId', p_account_id,
        'kithId', assigned_kith_id,
        'kith_id', assigned_kith_id
    );
END;
$$;

CREATE OR REPLACE FUNCTION kith_recover_guest_account(
    p_recovery_key TEXT,
    p_new_session_token_hash TEXT,
    p_device_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    r RECORD;
    normalized_key TEXT;
    computed_hash TEXT;
    matched_id TEXT := NULL;
    matched_kith_id VARCHAR(16) := NULL;
    matched_display_name TEXT := NULL;
    matched_created_at TIMESTAMPTZ := NULL;
    found_match BOOLEAN := FALSE;
BEGIN
    IF p_recovery_key IS NULL OR length(p_recovery_key) < 8 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid recovery key format');
    END IF;

    IF p_new_session_token_hash IS NULL OR length(p_new_session_token_hash) <> 64 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid session token hash');
    END IF;

    normalized_key := upper(regexp_replace(p_recovery_key, '[\s\-_:\r\n]', '', 'g'));
    IF normalized_key LIKE 'KITH%' THEN
        normalized_key := substring(normalized_key from 5);
    END IF;

    IF length(normalized_key) = 16 THEN
        normalized_key := 'KITH-' || substring(normalized_key from 1 for 4) || '-' ||
                          substring(normalized_key from 5 for 4) || '-' ||
                          substring(normalized_key from 9 for 4) || '-' ||
                          substring(normalized_key from 13 for 4);
    ELSIF length(normalized_key) = 12 THEN
        normalized_key := 'KITH-' || substring(normalized_key from 1 for 4) || '-' ||
                          substring(normalized_key from 5 for 4) || '-' ||
                          substring(normalized_key from 9 for 4);
    ELSIF length(normalized_key) = 8 THEN
        normalized_key := 'KITH-' || substring(normalized_key from 1 for 4) || '-' ||
                          substring(normalized_key from 5 for 4);
    ELSE
        normalized_key := 'KITH-' || normalized_key;
    END IF;

    FOR r IN SELECT id, kith_id, recovery_key, anonymous_token, display_name, created_at
             FROM guest_sessions
             WHERE recovery_key IS NOT NULL AND anonymous_token IS NOT NULL LOOP
        computed_hash := encode(extensions.hmac(normalized_key::bytea, r.anonymous_token::bytea, 'sha256'), 'hex');
        IF computed_hash = r.recovery_key THEN
            matched_id := r.id;
            matched_kith_id := r.kith_id;
            matched_display_name := r.display_name;
            matched_created_at := r.created_at;
            found_match := TRUE;
            EXIT;
        END IF;
    END LOOP;

    IF NOT found_match THEN
        RETURN jsonb_build_object('success', false, 'error', 'No matching account found for provided recovery key');
    END IF;

    UPDATE guest_sessions
    SET session_token_hash = p_new_session_token_hash,
        device_id = p_device_id,
        last_seen_at = NOW()
    WHERE id = matched_id;

    RETURN jsonb_build_object(
        'success', true,
        'id', matched_id,
        'accountId', matched_id,
        'kithId', matched_kith_id,
        'kith_id', matched_kith_id,
        'displayName', matched_display_name,
        'createdAt', matched_created_at
    );
END;
$$;

-- ─── 6. Remote Feature Flags Table (`app_feature_flags`) ──────────────────────
CREATE TABLE IF NOT EXISTS app_feature_flags (
    id BIGSERIAL PRIMARY KEY,
    flavor VARCHAR(16) NOT NULL CHECK (flavor IN ('main', 'beta', 'all')),
    flag_key VARCHAR(64) NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT FALSE,
    description TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_app_feature_flag UNIQUE (flavor, flag_key)
);

ALTER TABLE app_feature_flags ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "app_feature_flags_public_read" ON app_feature_flags;
CREATE POLICY "app_feature_flags_public_read" ON app_feature_flags
    FOR SELECT TO anon, authenticated
    USING (true);

INSERT INTO app_feature_flags (flavor, flag_key, enabled, description)
VALUES
    ('main', 'enableOfflineMutations', false, 'Main launch default: block offline writes to guarantee consistency'),
    ('main', 'enableBleMeshSync', false, 'Main launch default: disable experimental BLE/P2P mesh sync'),
    ('main', 'enablePartialPayments', false, 'Main launch default: disable experimental partial settlements'),
    ('beta', 'enableOfflineMutations', true, 'Beta track: enable offline SQLite outbox mutations'),
    ('beta', 'enableBleMeshSync', true, 'Beta track: enable BLE mesh & P2P nearby sync'),
    ('beta', 'enablePartialPayments', true, 'Beta track: enable partial payment experiments')
ON CONFLICT (flavor, flag_key) DO NOTHING;
