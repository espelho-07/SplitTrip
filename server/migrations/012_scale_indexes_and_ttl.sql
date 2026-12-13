-- 012_scale_indexes_and_ttl.sql
-- High-scale B-tree indexes and TTL maintenance columns for 100k+ users.
-- Strictly idempotent and safe inside MigrationRunner transaction blocks.

ALTER TABLE trips
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE settlements
    ADD COLUMN IF NOT EXISTS status VARCHAR(32) NOT NULL DEFAULT 'confirmed';

-- Hot lookup indexes
CREATE INDEX IF NOT EXISTS idx_users_kith_id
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

-- TTL cleanup indexes
CREATE INDEX IF NOT EXISTS idx_processed_mutations_created_at
    ON processed_mutations(created_at);

CREATE INDEX IF NOT EXISTS idx_sessions_expires_at
    ON sessions(expires_at);

CREATE INDEX IF NOT EXISTS idx_trips_deleted_at
    ON trips(deleted_at)
    WHERE deleted_at IS NOT NULL;
