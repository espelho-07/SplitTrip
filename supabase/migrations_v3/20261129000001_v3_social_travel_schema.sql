-- Kith v3 Social Travel + Private Diary + Destination Communities Schema
-- Strictly isolated in supabase/migrations_v3/ (does not alter v1/v2 production tables).

CREATE TABLE IF NOT EXISTS v3_communities (
  id TEXT PRIMARY KEY,
  slug TEXT UNIQUE NOT NULL,
  name TEXT NOT NULL,
  region TEXT NOT NULL,
  hero_tagline TEXT NOT NULL DEFAULT '',
  member_count INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_social_posts (
  id TEXT PRIMARY KEY,
  author_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  author_kith_id TEXT NOT NULL,
  community_id TEXT NOT NULL REFERENCES v3_communities(id) ON DELETE CASCADE,
  destination_tag TEXT NOT NULL,
  category_tag TEXT NOT NULL CHECK (category_tag IN ('packing', 'hidden_gem', 'stay', 'food', 'activity', 'story')),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  photo_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
  estimated_budget_paise INTEGER,
  upvotes INTEGER NOT NULL DEFAULT 1,
  downvotes INTEGER NOT NULL DEFAULT 0,
  hot_score DOUBLE PRECISION NOT NULL DEFAULT 0,
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_v3_posts_community_hot
  ON v3_social_posts (community_id, hot_score DESC, created_at DESC);

CREATE TABLE IF NOT EXISTS v3_post_votes (
  post_id TEXT NOT NULL REFERENCES v3_social_posts(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL,
  vote SMALLINT NOT NULL CHECK (vote IN (-1, 1)),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS v3_diary_entries (
  id TEXT PRIMARY KEY,
  trip_id TEXT NOT NULL,
  author_id TEXT NOT NULL,
  day_number INTEGER NOT NULL CHECK (day_number >= 1),
  title TEXT NOT NULL,
  notes TEXT NOT NULL DEFAULT '',
  location_pin TEXT,
  photo_paths JSONB NOT NULL DEFAULT '[]'::jsonb,
  privacy TEXT NOT NULL CHECK (privacy IN ('private_only', 'trip_members', 'public_community')),
  linked_post_id TEXT REFERENCES v3_social_posts(id) ON DELETE SET NULL,
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_friendships (
  user_id TEXT NOT NULL,
  friend_user_id TEXT NOT NULL,
  friend_kith_id TEXT NOT NULL,
  display_name TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('following', 'friend', 'pending')),
  shared_trips_count INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, friend_user_id)
);

CREATE INDEX IF NOT EXISTS idx_v3_diary_trip_day
  ON v3_diary_entries (trip_id, day_number ASC, created_at ASC);

CREATE TABLE IF NOT EXISTS v3_user_follows (
  follower_id TEXT NOT NULL,
  following_id TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (follower_id, following_id)
);

CREATE TABLE IF NOT EXISTS v3_trips (
  id TEXT PRIMARY KEY,
  invite_code TEXT UNIQUE NOT NULL,
  name TEXT NOT NULL,
  destination_slug TEXT NOT NULL DEFAULT 'goa',
  trip_json JSONB NOT NULL,
  client_mutation_id TEXT UNIQUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_trip_stays (
  id TEXT PRIMARY KEY,
  trip_id TEXT NOT NULL REFERENCES v3_trips(id) ON DELETE CASCADE,
  stay_name TEXT NOT NULL,
  area TEXT NOT NULL,
  check_in_label TEXT NOT NULL,
  check_out_label TEXT NOT NULL,
  booking_note TEXT NOT NULL DEFAULT '',
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_trip_places (
  id TEXT PRIMARY KEY,
  trip_id TEXT NOT NULL REFERENCES v3_trips(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  short_tip TEXT NOT NULL DEFAULT '',
  is_visited BOOLEAN NOT NULL DEFAULT FALSE,
  source_community_slug TEXT,
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_trip_expenses (
  id TEXT PRIMARY KEY,
  trip_id TEXT NOT NULL REFERENCES v3_trips(id) ON DELETE CASCADE,
  expense_json JSONB NOT NULL,
  client_mutation_id TEXT UNIQUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_trip_settlements (
  id TEXT PRIMARY KEY,
  trip_id TEXT NOT NULL REFERENCES v3_trips(id) ON DELETE CASCADE,
  settlement_json JSONB NOT NULL,
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_trip_moments (
  id TEXT PRIMARY KEY,
  author_id TEXT NOT NULL,
  author_name TEXT NOT NULL,
  trip_id TEXT REFERENCES v3_trips(id) ON DELETE SET NULL,
  destination_slug TEXT NOT NULL,
  location_spot TEXT NOT NULL,
  caption TEXT NOT NULL DEFAULT '',
  photo_path TEXT NOT NULL,
  visibility TEXT NOT NULL CHECK (visibility IN ('trip_only', 'public_community')),
  client_mutation_id TEXT UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS v3_idempotent_mutations (
  client_mutation_id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  processed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Supabase Storage bucket for Kith v3 media (`kith-v3-media`)
INSERT INTO storage.buckets (id, name, public)
VALUES ('kith-v3-media', 'kith-v3-media', true)
ON CONFLICT (id) DO NOTHING;
