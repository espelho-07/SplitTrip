-- 012_scale_indexes_and_ttl.sql
-- High-scale B-tree indexes, defensive legacy column guards, and kith_id backfill.
-- Strictly idempotent and safe inside MigrationRunner transaction blocks.

-- 1. Defensive pre-column guards for legacy production tables
ALTER TABLE users
    ADD COLUMN IF NOT EXISTS kith_id VARCHAR(32);

ALTER TABLE trips
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE trips
    ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;

ALTER TABLE trips
    ADD COLUMN IF NOT EXISTS is_deleted_by_creator BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE trip_members
    ADD COLUMN IF NOT EXISTS is_virtual BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE expenses
    ADD COLUMN IF NOT EXISTS remaining_custodian_member_id VARCHAR(64);

ALTER TABLE expenses
    ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);

ALTER TABLE settlements
    ADD COLUMN IF NOT EXISTS status VARCHAR(32) NOT NULL DEFAULT 'confirmed';

ALTER TABLE settlements
    ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);

ALTER TABLE notifications
    ADD COLUMN IF NOT EXISTS recipient_user_id VARCHAR(64);

ALTER TABLE notifications
    ADD COLUMN IF NOT EXISTS trip_id VARCHAR(64);

ALTER TABLE notifications
    ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE processed_mutations
    ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE sessions
    ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;

-- 2. Backfill any legacy users missing kith_id with unique collision-safe KITH-XXXX-XXXX identifiers
-- Uses pure built-in md5() (no pgcrypto extension dependency)
UPDATE users
SET kith_id = 'KITH-'
    || UPPER(SUBSTRING(md5(id::text || '-' || ctid::text || '-a') FROM 1 FOR 4))
    || '-'
    || UPPER(SUBSTRING(md5(id::text || '-' || ctid::text || '-b') FROM 1 FOR 4))
WHERE kith_id IS NULL OR BTRIM(kith_id) = '';

-- 3. Hot lookup indexes (guaranteed columns exist above)
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_kith_id
    ON users(kith_id);

CREATE INDEX IF NOT EXISTS idx_trip_members_trip_user
    ON trip_members(trip_id, user_id);

CREATE INDEX IF NOT EXISTS idx_trip_members_user_id
    ON trip_members(user_id);

CREATE INDEX IF NOT EXISTS idx_expenses_trip_created_desc
    ON expenses(trip_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_settlements_trip_status
    ON settlements(trip_id, status);

CREATE INDEX IF NOT EXISTS idx_settlements_to_member_status
    ON settlements(to_member_id, status);

CREATE INDEX IF NOT EXISTS idx_notifications_recipient_created_desc
    ON notifications(recipient_user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notifications_trip_id
    ON notifications(trip_id);

-- 4. TTL cleanup indexes
CREATE INDEX IF NOT EXISTS idx_processed_mutations_created_at
    ON processed_mutations(created_at);

CREATE INDEX IF NOT EXISTS idx_sessions_expires_at
    ON sessions(expires_at);

CREATE INDEX IF NOT EXISTS idx_trips_deleted_at
    ON trips(deleted_at)
    WHERE deleted_at IS NOT NULL;
