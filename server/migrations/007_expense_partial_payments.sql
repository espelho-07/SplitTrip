-- Migration 007: Partial & Advance Expense Payment Ledger
-- Integer smallest-currency units (BIGINT paise) only.

ALTER TABLE expenses ADD COLUMN IF NOT EXISTS is_partial_payment_enabled BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS paid_amount_in_paise BIGINT;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS remaining_amount_in_paise BIGINT NOT NULL DEFAULT 0;
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS payment_status VARCHAR(24) NOT NULL DEFAULT 'paid_full';

UPDATE expenses
SET
    paid_amount_in_paise = amount_in_paise,
    remaining_amount_in_paise = 0,
    payment_status = 'paid_full'
WHERE paid_amount_in_paise IS NULL;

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

CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_expense_id ON expense_partial_payments(expense_id);
CREATE INDEX IF NOT EXISTS idx_expense_partial_payments_trip_id ON expense_partial_payments(trip_id);
