-- ==============================================================================
-- Kith Supabase Migration: 20261128000001_processed_mutations_and_offline_flags.sql
-- 1. Creates transactional `processed_mutations` table keyed by client_mutation_id
--    for strict zero-duplication replay across Cloud Sync & Nearby P2P Mesh.
-- 2. Adds nullable unique `client_mutation_id` columns on transactional ledgers.
-- 3. Enables offline-first writes (`enableOfflineMutations`) & BLE P2P Mesh
--    (`enableBleMeshSync`) in Main flavor alongside `enablePartialPayments`.
-- ==============================================================================

-- ─── 1. Transactional Processed Mutations Ledger ─────────────────────────────
CREATE TABLE IF NOT EXISTS processed_mutations (
    client_mutation_id VARCHAR(128) PRIMARY KEY,
    trip_id VARCHAR(64) REFERENCES trips(id) ON DELETE CASCADE,
    entity_id VARCHAR(64),
    entity_type VARCHAR(64) NOT NULL DEFAULT 'mutation',
    operation_type VARCHAR(64) NOT NULL DEFAULT 'unknown',
    actor_user_id VARCHAR(64) REFERENCES users(id) ON DELETE SET NULL,
    payload_checksum VARCHAR(128),
    result_json JSONB,
    processed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS idx_processed_mutations_trip
    ON processed_mutations(trip_id);
CREATE INDEX IF NOT EXISTS idx_processed_mutations_entity
    ON processed_mutations(entity_id);

ALTER TABLE expenses ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);
ALTER TABLE expense_partial_payments ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);
ALTER TABLE trip_members ADD COLUMN IF NOT EXISTS client_mutation_id VARCHAR(128);

CREATE UNIQUE INDEX IF NOT EXISTS idx_expenses_client_mutation_id
    ON expenses(client_mutation_id) WHERE client_mutation_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_epp_client_mutation_id
    ON expense_partial_payments(client_mutation_id) WHERE client_mutation_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_settlements_client_mutation_id
    ON settlements(client_mutation_id) WHERE client_mutation_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_trip_members_client_mutation_id
    ON trip_members(client_mutation_id) WHERE client_mutation_id IS NOT NULL;

-- ─── 2. Row-Level Security on processed_mutations ────────────────────────────
ALTER TABLE processed_mutations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "processed_mutations_select_member" ON processed_mutations;
CREATE POLICY "processed_mutations_select_member" ON processed_mutations FOR SELECT
    TO anon, authenticated
    USING (
        trip_id IS NULL
        OR kith_is_trip_member(trip_id, kith_current_user_id())
        OR actor_user_id = kith_current_user_id()
    );

DROP POLICY IF EXISTS "processed_mutations_insert_member" ON processed_mutations;
CREATE POLICY "processed_mutations_insert_member" ON processed_mutations FOR INSERT
    TO anon, authenticated
    WITH CHECK (
        trip_id IS NULL
        OR kith_is_trip_member(trip_id, kith_current_user_id())
        OR actor_user_id = kith_current_user_id()
    );

-- ─── 3. Promote Offline-First Sync & BLE Mesh Flags in Main Flavor ───────────
INSERT INTO app_feature_flags (flavor, flag_key, enabled, description, updated_at)
VALUES
    (
        'main',
        'enableOfflineMutations',
        true,
        'Offline-first architecture: allow local SQLite mutations offline with autonomous cloud/P2P zero-duplication sync',
        NOW()
    ),
    (
        'main',
        'enableBleMeshSync',
        true,
        'Seamless Nearby P2P Mesh Sync: automatic BLE trip beacon discovery & offline LAN transfer',
        NOW()
    ),
    (
        'main',
        'enablePartialPayments',
        true,
        'Promoted to Main launch: enable Partial & Advance Expense Payment System',
        NOW()
    )
ON CONFLICT (flavor, flag_key) DO UPDATE SET
    enabled = EXCLUDED.enabled,
    description = EXCLUDED.description,
    updated_at = NOW();
