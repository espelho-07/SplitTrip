-- Persist trip completion timestamp for 7-day notification retention hygiene
ALTER TABLE trips ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;
