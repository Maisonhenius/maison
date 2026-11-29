-- 019 — Discount codes (owner request 2026-11-29).
--
-- Additive only. Run once in the Supabase SQL Editor (safe to run again).
-- RLS on, no policies: only the website server reads and writes these tables.

CREATE TABLE IF NOT EXISTS discount_codes (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code               text NOT NULL UNIQUE,                  -- stored in capitals, e.g. MH-7KQ4-X9PD
  kind               text NOT NULL CHECK (kind IN ('percent', 'fixed')),
  value              numeric(10,2) NOT NULL CHECK (value > 0),
  applies_delivery   boolean NOT NULL DEFAULT false,        -- also take the discount off the delivery fee
  starts_at          timestamptz NOT NULL DEFAULT now(),
  ends_at            timestamptz,                           -- NULL = no end date
  max_uses           integer CHECK (max_uses IS NULL OR max_uses > 0),   -- NULL = unlimited
  once_per_customer  boolean NOT NULL DEFAULT true,
  customer_email     text NOT NULL DEFAULT '',              -- '' = anyone; otherwise only this account
  min_order          numeric(10,2) NOT NULL DEFAULT 0,
  product_ids        jsonb NOT NULL DEFAULT '[]'::jsonb,    -- [] = every product
  note               text NOT NULL DEFAULT '',
  batch              text NOT NULL DEFAULT '',
  active             boolean NOT NULL DEFAULT true,
  created_by         text NOT NULL DEFAULT '',
  created_at         timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE discount_codes ENABLE ROW LEVEL SECURITY;

-- One row per checkout that used a code: 'reserved' while the customer is paying,
-- 'used' once paid, 'released' if they left without paying.
CREATE TABLE IF NOT EXISTS discount_redemptions (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code_id            uuid NOT NULL REFERENCES discount_codes(id) ON DELETE CASCADE,
  code               text NOT NULL,
  status             text NOT NULL CHECK (status IN ('reserved', 'used', 'released')),
  user_id            text NOT NULL DEFAULT '',
  email              text NOT NULL DEFAULT '',
  stripe_session_id  text NOT NULL DEFAULT '',
  order_id           text NOT NULL DEFAULT '',
  discount_amount    numeric(10,2) NOT NULL DEFAULT 0,
  order_total        numeric(10,2) NOT NULL DEFAULT 0,
  reserved_until     timestamptz,
  used_at            timestamptz,
  created_at         timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE discount_redemptions ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS discount_redemptions_code ON discount_redemptions (code_id, status);
CREATE INDEX IF NOT EXISTS discount_redemptions_session ON discount_redemptions (stripe_session_id);

-- What each order was sold with (discount_amount already exists since update 016).
DO $$ BEGIN ALTER TABLE orders ADD COLUMN discount_code text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN discount_label text NOT NULL DEFAULT '';
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
DO $$ BEGIN ALTER TABLE orders ADD COLUMN discount_delivery numeric(10,2) NOT NULL DEFAULT 0;
EXCEPTION WHEN duplicate_column THEN NULL; END $$;
-- Each product line's share of the discount (for revenue per product).
DO $$ BEGIN ALTER TABLE order_items ADD COLUMN discount_amount numeric(10,2) NOT NULL DEFAULT 0;
EXCEPTION WHEN duplicate_column THEN NULL; END $$;

-- Hold a code for one checkout. Locks the code, so two people can never take the
-- last use at the same moment. Returns 'ok:<redemption id>', 'used_up' or 'already_used'.
CREATE OR REPLACE FUNCTION reserve_discount(p_code_id uuid, p_user text, p_email text,
                                            p_amount numeric, p_minutes integer)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE c discount_codes; n integer; rid uuid;
BEGIN
  SELECT * INTO c FROM discount_codes WHERE id = p_code_id FOR UPDATE;
  IF NOT FOUND OR NOT c.active THEN RETURN 'used_up'; END IF;
  -- this customer's own unfinished checkouts with this code are replaced by the new one
  UPDATE discount_redemptions SET status = 'released'
    WHERE code_id = p_code_id AND user_id = p_user AND status = 'reserved';
  IF c.once_per_customer AND EXISTS (SELECT 1 FROM discount_redemptions
       WHERE code_id = p_code_id AND user_id = p_user AND status = 'used') THEN
    RETURN 'already_used';
  END IF;
  SELECT count(*) INTO n FROM discount_redemptions WHERE code_id = p_code_id
    AND (status = 'used' OR (status = 'reserved' AND reserved_until > now()));
  IF c.max_uses IS NOT NULL AND n >= c.max_uses THEN RETURN 'used_up'; END IF;
  INSERT INTO discount_redemptions (code_id, code, status, user_id, email, discount_amount, reserved_until)
    VALUES (p_code_id, c.code, 'reserved', p_user, p_email, p_amount, now() + make_interval(mins => p_minutes))
    RETURNING id INTO rid;
  RETURN 'ok:' || rid::text;
END $$;
REVOKE ALL ON FUNCTION reserve_discount(uuid, text, text, numeric, integer) FROM public, anon, authenticated;
