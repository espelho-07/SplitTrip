-- ==============================================================================
-- Kith Supabase Migration: 20261127000002_expense_partial_payments.sql
-- Adds integer-paise partial & advance expense tracking to `expenses`
-- and creates an auditable `expense_partial_payments` installment ledger with RLS.
-- ==============================================================================

-- ─── 1. Extend expenses with partial & advance payment state ──────────────────
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS is_partial_payment_enabled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS paid_amount_in_paise BIGINT;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS remaining_amount_in_paise BIGINT NOT NULL DEFAULT 0;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS payment_status VARCHAR(24) NOT NULL DEFAULT 'paid_full';

-- Backfill standard full expenses cleanly
UPDATE expenses
SET
    paid_amount_in_paise = amount_in_paise,
    remaining_amount_in_paise = 0,
    payment_status = 'paid_full'
WHERE paid_amount_in_paise IS NULL;

ALTER TABLE expenses ALTER COLUMN paid_amount_in_paise SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_expenses_partial_paid_bounds') THEN
        ALTER TABLE expenses
            ADD CONSTRAINT chk_expenses_partial_paid_bounds
            CHECK (paid_amount_in_paise >= 0 AND paid_amount_in_paise <= amount_in_paise);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_expenses_partial_remaining_bounds') THEN
        ALTER TABLE expenses
            ADD CONSTRAINT chk_expenses_partial_remaining_bounds
            CHECK (remaining_amount_in_paise >= 0 AND remaining_amount_in_paise = amount_in_paise - paid_amount_in_paise);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_expenses_payment_status') THEN
        ALTER TABLE expenses
            ADD CONSTRAINT chk_expenses_payment_status
            CHECK (payment_status IN ('paid_full', 'partially_paid', 'unpaid'));
    END IF;
END $$;

-- ─── 2. Auditable Partial Payment Installment Ledger ──────────────────────────
CREATE TABLE IF NOT EXISTS expense_partial_payments (
    id VARCHAR(64) PRIMARY KEY,
    expense_id VARCHAR(64) NOT NULL REFERENCES expenses(id) ON DELETE CASCADE,
    trip_id VARCHAR(64) NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
    paid_by_member_id VARCHAR(64) NOT NULL REFERENCES trip_members(id) ON DELETE CASCADE,
    amount_in_paise BIGINT NOT NULL CHECK (amount_in_paise > 0),
    note TEXT,
    payment_method VARCHAR(32) NOT NULL DEFAULT 'direct',
    paid_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_expense_id
    ON expense_partial_payments(expense_id);
CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_trip_id
    ON expense_partial_payments(trip_id);
CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_payer
    ON expense_partial_payments(paid_by_member_id);

-- ─── 3. Row-Level Security Isolation ──────────────────────────────────────────
ALTER TABLE expense_partial_payments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "expense_partial_payments_select_member" ON expense_partial_payments;
CREATE POLICY "expense_partial_payments_select_member" ON expense_partial_payments FOR SELECT
    TO anon, authenticated
    USING (kith_is_trip_member(trip_id, kith_current_user_id()));

DROP POLICY IF EXISTS "expense_partial_payments_insert_member" ON expense_partial_payments;
CREATE POLICY "expense_partial_payments_insert_member" ON expense_partial_payments FOR INSERT
    TO anon, authenticated
    WITH CHECK (kith_is_trip_member(trip_id, kith_current_user_id()));

DROP POLICY IF EXISTS "expense_partial_payments_update_member" ON expense_partial_payments;
CREATE POLICY "expense_partial_payments_update_member" ON expense_partial_payments FOR UPDATE
    TO anon, authenticated
    USING (kith_is_trip_member(trip_id, kith_current_user_id()))
    WITH CHECK (kith_is_trip_member(trip_id, kith_current_user_id()));

DROP POLICY IF EXISTS "expense_partial_payments_delete_member" ON expense_partial_payments;
CREATE POLICY "expense_partial_payments_delete_member" ON expense_partial_payments FOR DELETE
    TO anon, authenticated
    USING (kith_is_trip_member(trip_id, kith_current_user_id()));
