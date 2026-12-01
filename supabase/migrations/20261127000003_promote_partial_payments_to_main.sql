-- ==============================================================================
-- Kith Supabase Migration: 20261127000003_promote_partial_payments_to_main.sql
-- Promotes Partial & Advance Expense Payment System (`enablePartialPayments`)
-- to active (`true`) in Main / Production flavor while keeping offline writes
-- and BLE mesh sync disabled (`false`) for launch stability.
-- ==============================================================================

INSERT INTO app_feature_flags (flavor, flag_key, enabled, description, updated_at)
VALUES (
    'main',
    'enablePartialPayments',
    true,
    'Promoted to Main launch: enable Partial & Advance Expense Payment System while keeping offline writes and BLE sync disabled',
    NOW()
)
ON CONFLICT (flavor, flag_key) DO UPDATE SET
    enabled = EXCLUDED.enabled,
    description = EXCLUDED.description,
    updated_at = NOW();
