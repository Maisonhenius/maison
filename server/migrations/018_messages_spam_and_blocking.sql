-- 018 — Messages: Inbox / Spam / Archived folders, blocked senders (owner request 2026-11-29).
--
-- Additive only. Run once in the Supabase SQL Editor (safe to run again).
-- RLS on, no policies: only the website server reads and writes these tables.

DO $$ BEGIN ALTER TABLE messages ADD COLUMN status text NOT NULL DEFAULT 'inbox';
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE messages ADD CONSTRAINT messages_status_check CHECK (status IN ('inbox', 'spam', 'archived'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE messages ADD COLUMN spam_reason text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE messages ADD COLUMN sender_ip text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
CREATE INDEX IF NOT EXISTS messages_status_created ON messages (status, created_at DESC);

-- Senders whose messages go straight to Spam: a full email address, or "@domain".
CREATE TABLE IF NOT EXISTS blocked_senders (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  value       text NOT NULL UNIQUE,                 -- "name@example.com" or "@example.com"
  kind        text NOT NULL CHECK (kind IN ('email', 'domain')),
  reason      text NOT NULL DEFAULT '',
  created_by  text NOT NULL DEFAULT '',
  created_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE blocked_senders ENABLE ROW LEVEL SECURITY;
