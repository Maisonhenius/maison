-- Migration 020: email subscribers, newsletter sends, social posting (2026-11-30).
-- Run once in Supabase (SQL Editor, role "postgres") or via the Supabase connector. Safe to re-run.
-- Plain statements only: the SQL Editor's parser rejects DROP TRIGGER and ADD COLUMN IF NOT EXISTS.

-- People who asked to receive stories and news. Email ownership is proven by the
-- confirmation link (status pending -> subscribed). Never deleted on unsubscribe: the
-- row keeps the proof of consent and of the withdrawal.
CREATE TABLE IF NOT EXISTS subscribers (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email            text NOT NULL UNIQUE,                       -- always lowercase
  name             text NOT NULL DEFAULT '',
  status           text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'subscribed', 'unsubscribed')),
  source           text NOT NULL DEFAULT '',                   -- journal | signup | checkout | admin
  consent_text     text NOT NULL DEFAULT '',                   -- the exact words the person agreed to
  consent_ip       text NOT NULL DEFAULT '',
  confirm_sent_at  timestamptz,
  confirmed_at     timestamptz,
  unsubscribed_at  timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS subscribers_status_idx ON subscribers (status, created_at DESC);
ALTER TABLE subscribers ENABLE ROW LEVEL SECURITY;

-- Each "Send to subscribers" (and each test send) of a Journal story.
CREATE TABLE IF NOT EXISTS newsletter_sends (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id      uuid REFERENCES blog_posts(id) ON DELETE SET NULL,
  kind         text NOT NULL DEFAULT 'all' CHECK (kind IN ('all', 'test')),
  subject      text NOT NULL DEFAULT '',
  recipients   integer NOT NULL DEFAULT 0,
  sent         integer NOT NULL DEFAULT 0,
  failed       integer NOT NULL DEFAULT 0,
  status       text NOT NULL DEFAULT 'sending' CHECK (status IN ('sending', 'sent', 'failed')),
  error        text NOT NULL DEFAULT '',
  sent_by      text NOT NULL DEFAULT '',
  created_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz
);
CREATE INDEX IF NOT EXISTS newsletter_sends_post_idx ON newsletter_sends (post_id, created_at DESC);
-- At most one real ("all") send per story, even if the button is pressed twice.
CREATE UNIQUE INDEX IF NOT EXISTS newsletter_sends_one_per_post ON newsletter_sends (post_id) WHERE kind = 'all';
ALTER TABLE newsletter_sends ENABLE ROW LEVEL SECURITY;

-- The connected Facebook Page + Instagram account (one row). The Page token never
-- leaves the server: RLS on with no policies, so only the service role can read it.
CREATE TABLE IF NOT EXISTS social_accounts (
  id            integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  page_id       text NOT NULL DEFAULT '',
  page_name     text NOT NULL DEFAULT '',
  ig_user_id    text NOT NULL DEFAULT '',
  ig_username   text NOT NULL DEFAULT '',
  page_token    text NOT NULL DEFAULT '',
  connected_by  text NOT NULL DEFAULT '',
  connected_at  timestamptz,
  updated_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE social_accounts ENABLE ROW LEVEL SECURITY;

-- Every post published to Instagram / Facebook from the admin (and every failure).
CREATE TABLE IF NOT EXISTS social_posts (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id      uuid REFERENCES blog_posts(id) ON DELETE SET NULL,
  platform     text NOT NULL CHECK (platform IN ('instagram', 'facebook')),
  status       text NOT NULL CHECK (status IN ('posted', 'failed')),
  external_id  text NOT NULL DEFAULT '',
  permalink    text NOT NULL DEFAULT '',
  image_url    text NOT NULL DEFAULT '',
  caption      text NOT NULL DEFAULT '',
  error        text NOT NULL DEFAULT '',
  posted_by    text NOT NULL DEFAULT '',
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS social_posts_post_idx ON social_posts (post_id, created_at DESC);
ALTER TABLE social_posts ENABLE ROW LEVEL SECURITY;

-- Per-platform captions saved with each Journal story (JSON object as text).
DO $$
BEGIN
  ALTER TABLE blog_posts ADD COLUMN social_captions text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL;
END $$;
