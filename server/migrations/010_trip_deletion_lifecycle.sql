-- Support creator-deleted auto-completion archive and per-user hidden completed trips
ALTER TABLE trips ADD COLUMN IF NOT EXISTS is_deleted_by_creator BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE trips ADD COLUMN IF NOT EXISTS hidden_for_user_ids JSONB NOT NULL DEFAULT '[]'::jsonb;
