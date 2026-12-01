-- Migration 008: Zero-Duplication Processed Mutations & Client Mutation Idempotency
-- Stores canonical client_mutation_id hashes so retried cloud/P2P replays return 200 OK idempotently.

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

CREATE INDEX IF NOT EXISTS idx_processed_mutations_trip ON processed_mutations(trip_id);
CREATE INDEX IF NOT EXISTS idx_processed_mutations_entity ON processed_mutations(entity_id);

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
