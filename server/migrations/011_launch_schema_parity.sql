-- ==============================================================================
-- Kith PostgreSQL Migration: 011_launch_schema_parity.sql
-- Ensures full column & constraint parity with server/src/db/database.js
-- across trips, trip_members (virtual/departed), expenses, and settlements.
-- Strictly idempotent (safe on repeated restarts / upgrades).
-- ==============================================================================

-- 1. Trips parity columns & lifecycle check
ALTER TABLE trips ADD COLUMN IF NOT EXISTS p2p_trip_secret VARCHAR(255);
ALTER TABLE trips ADD COLUMN IF NOT EXISTS trip_mode VARCHAR(32) NOT NULL DEFAULT 'split_only';
ALTER TABLE trips ADD COLUMN IF NOT EXISTS revision INT NOT NULL DEFAULT 1;
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completion_mode VARCHAR(32);
ALTER TABLE trips ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ;
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completed_by VARCHAR(64);
ALTER TABLE trips DROP CONSTRAINT IF EXISTS trips_lifecycle_state_check;
ALTER TABLE trips ADD CONSTRAINT trips_lifecycle_state_check
  CHECK (lifecycle_state IN ('active', 'completing', 'completed', 'settling', 'settled'));

-- 2. Trip Members parity for virtual & departed members (nullable/unconstrained user_id)
ALTER TABLE trip_members ADD COLUMN IF NOT EXISTS is_virtual BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE trip_members ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE trip_members DROP CONSTRAINT IF EXISTS trip_members_user_id_fkey;

-- 3. Expenses parity columns, JSONB splits, custody & split_type check
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS remaining_custodian_member_id VARCHAR(64);
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS splits JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS expense_composite_key VARCHAR(255);
ALTER TABLE expenses DROP CONSTRAINT IF EXISTS expenses_split_type_check;
ALTER TABLE expenses ADD CONSTRAINT expenses_split_type_check
  CHECK (split_type IN ('equal', 'exact', 'percent', 'shares', 'percentage', 'custom'));
ALTER TABLE expenses DROP CONSTRAINT IF EXISTS expenses_paid_by_id_fkey;

CREATE INDEX IF NOT EXISTS idx_expenses_composite_key ON expenses(expense_composite_key);
CREATE INDEX IF NOT EXISTS idx_expenses_custodian ON expenses(remaining_custodian_member_id);

-- 4. Settlements parity status column
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS status VARCHAR(32) NOT NULL DEFAULT 'marked_paid';
