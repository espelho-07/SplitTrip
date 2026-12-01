-- ==============================================================================
-- Kith Supabase Migration: 20261130000001_schema_parity_and_composite_key.sql
-- Reconciles column parity across SQLite, Node.js Backend, and Supabase PG,
-- and adds trip-scoped expense_composite_key deduplication index.
-- ==============================================================================

-- 1. Trips parity columns
ALTER TABLE trips ADD COLUMN IF NOT EXISTS p2p_trip_secret VARCHAR(128);
ALTER TABLE trips ADD COLUMN IF NOT EXISTS trip_mode VARCHAR(32) NOT NULL DEFAULT 'split_only';
ALTER TABLE trips ADD COLUMN IF NOT EXISTS revision INT NOT NULL DEFAULT 1;
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completion_mode VARCHAR(32);
ALTER TABLE trips ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completed_by VARCHAR(64);
ALTER TABLE trips ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

-- 2. Expenses composite deduplication key
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS expense_composite_key VARCHAR(255);
CREATE UNIQUE INDEX IF NOT EXISTS idx_expenses_trip_composite_key
    ON expenses(trip_id, expense_composite_key)
    WHERE expense_composite_key IS NOT NULL;

-- 3. Settlements parity columns
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS payment_reference VARCHAR(128);
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS note TEXT;
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS is_settled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS recorded_by_id VARCHAR(64);
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS settled_at TIMESTAMPTZ;
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS proof_url TEXT;
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

-- 4. Personal Expenses parity columns
ALTER TABLE personal_expenses ADD COLUMN IF NOT EXISTS date TIMESTAMPTZ;
ALTER TABLE personal_expenses ADD COLUMN IF NOT EXISTS voice_transcript TEXT;
ALTER TABLE personal_expenses ADD COLUMN IF NOT EXISTS receipt_url TEXT;
ALTER TABLE personal_expenses ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

-- 5. Personal Debts parity columns
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS debt_type VARCHAR(32);
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS initial_amount_in_paise BIGINT DEFAULT 0;
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS remaining_amount_in_paise BIGINT DEFAULT 0;
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS borrower_name VARCHAR(255);
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS lender_name VARCHAR(255);
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS status VARCHAR(32) DEFAULT 'active';
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS description TEXT;
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS date TIMESTAMPTZ;
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS is_settled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE personal_debts ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

-- 6. Notifications parity columns
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS recipient_user_id VARCHAR(64);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS actor_user_id VARCHAR(64);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS actor_name VARCHAR(255);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS trip_id VARCHAR(64);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS trip_name VARCHAR(255);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS expense_id VARCHAR(64);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS settlement_id VARCHAR(64);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS body TEXT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS route VARCHAR(255);
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS amount_in_paise BIGINT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS status VARCHAR(32) DEFAULT 'UNREAD';
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS data JSONB;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS deleted BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
