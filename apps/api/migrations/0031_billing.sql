-- Phase 6 (growth): billing, referral, lifecycle.
--
-- Billing tables are tenant-scoped (tenant_id) but are written by server paths that run outside any one
-- tenant: the Paymob webhook, the dunning/renewal jobs and admin. mudarris_app has no BYPASSRLS, so those
-- paths run under withPlatform() (src/tenancy/with-platform.ts), which sets the
-- transaction-local app.platform = 'on'. The policy is therefore
--   tenant_id = app.tenant_id  OR  app.platform = 'on'
-- (enable_tenant_rls cannot express the OR, so the policy is written out here; migrate.e2e-spec.ts still
-- finds app.tenant_id in it). app.platform must only ever be set by server code, never from request input.
--
-- Plan numbers (EGP, annual = 10 x monthly) are pinned in three places that must change together:
-- this seed, src/billing/plans.ts, and plans.spec.ts / test/billing/migration-0031.e2e-spec.ts.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0031 must be run by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

-- Platform table: no tenant_id, read-only for the app.
CREATE TABLE plans (
  code text PRIMARY KEY CHECK (code IN ('basic','pro','center')),
  name_ar text NOT NULL,
  price_month_egp numeric(10,2) NOT NULL CHECK (price_month_egp >= 0),
  price_year_egp numeric(10,2) NOT NULL CHECK (price_year_egp >= 0),
  max_students int CHECK (max_students IS NULL OR max_students > 0),   -- NULL = unlimited
  max_assistants int NOT NULL CHECK (max_assistants >= 0),
  features jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(features) = 'object'),
  is_active boolean NOT NULL DEFAULT true,
  sort int NOT NULL DEFAULT 0
);
INSERT INTO plans (code, name_ar, price_month_egp, price_year_egp, max_students, max_assistants, sort) VALUES
  ('basic',  'أساسي',  199.00, 1990.00, 120,  1,  1),
  ('pro',    'محترف',  399.00, 3990.00, 400,  5,  2),
  ('center', 'سنتر',   699.00, 6990.00, NULL, 15, 3);
GRANT SELECT ON plans TO mudarris_app;

-- tenants: lifecycle status gains 'cancelled'; referral attribution.
ALTER TABLE tenants DROP CONSTRAINT tenants_status_check;
ALTER TABLE tenants ADD CONSTRAINT tenants_status_check
  CHECK (status IN ('trial','active','past_due','suspended','cancelled'));
ALTER TABLE tenants
  ADD COLUMN referral_code text UNIQUE,
  ADD COLUMN referred_by_tenant_id uuid REFERENCES tenants(id),
  ADD COLUMN referral_source text CHECK (referral_source IN ('teacher','family','page')),
  ADD COLUMN signup_ref text;

ALTER TABLE students ADD COLUMN over_limit_at timestamptz;

CREATE TABLE subscriptions (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  plan_code text NOT NULL REFERENCES plans(code),
  interval text NOT NULL CHECK (interval IN ('month','year')),
  price_egp numeric(10,2) NOT NULL CHECK (price_egp >= 0),            -- snapshot at subscribe time
  status text NOT NULL CHECK (status IN ('trial','active','past_due','suspended','cancelled')),
  trial_ends_at timestamptz,
  current_period_start timestamptz,
  current_period_end timestamptz,
  payment_method text CHECK (payment_method IN ('card','wallet','instapay')),
  auto_renew boolean NOT NULL DEFAULT false,
  cancel_at_period_end boolean NOT NULL DEFAULT false,
  cancelled_at timestamptz,
  past_due_since timestamptz,
  credit_months int NOT NULL DEFAULT 0 CHECK (credit_months >= 0),   -- pending referral credit
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id)
);
-- One current (non-cancelled) subscription per tenant.
CREATE UNIQUE INDEX subscriptions_one_current_idx ON subscriptions (tenant_id) WHERE status <> 'cancelled';
CREATE TRIGGER subscriptions_touch_updated_at BEFORE UPDATE ON subscriptions
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE INDEX subscriptions_status_idx ON subscriptions (status, current_period_end);

CREATE TABLE billing_cards (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  subscription_id uuid NOT NULL,
  provider_token text NOT NULL,                  -- AES-256-GCM ciphertext; never returned by any endpoint, never logged
  last4 text NOT NULL CHECK (last4 ~ '^[0-9]{4}$'),
  brand text,
  fingerprint_hash text,                         -- self-referral guard
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, subscription_id) REFERENCES subscriptions (tenant_id, id)
);
CREATE INDEX billing_cards_fingerprint_idx ON billing_cards (fingerprint_hash) WHERE fingerprint_hash IS NOT NULL;

CREATE TABLE billing_payments (
  id uuid PRIMARY KEY,                           -- = merchant_order_id
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  subscription_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('initial','renewal','upgrade')),
  plan_code text NOT NULL REFERENCES plans(code),
  interval text NOT NULL CHECK (interval IN ('month','year')),
  amount_egp numeric(10,2) NOT NULL CHECK (amount_egp >= 0),
  currency text NOT NULL DEFAULT 'EGP',
  method text CHECK (method IN ('card','wallet','instapay')),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','success','failed','refunded')),
  provider_order_id text,
  provider_txn_id text UNIQUE,                   -- idempotency key
  error text,
  raw jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  paid_at timestamptz,
  FOREIGN KEY (tenant_id, subscription_id) REFERENCES subscriptions (tenant_id, id)
);
CREATE INDEX billing_payments_tenant_idx ON billing_payments (tenant_id, created_at DESC);
CREATE INDEX billing_payments_pending_idx ON billing_payments (created_at) WHERE status = 'pending';
CREATE INDEX billing_payments_order_idx ON billing_payments (provider_order_id) WHERE provider_order_id IS NOT NULL;

-- Append-only log of state transitions and webhook receipts. tenant_id is NULL for a webhook that names no known order.
CREATE TABLE billing_events (
  id uuid PRIMARY KEY,
  tenant_id uuid REFERENCES tenants(id),
  type text NOT NULL,
  provider_event_id text,
  payload jsonb NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX billing_events_provider_event_idx ON billing_events (provider_event_id) WHERE provider_event_id IS NOT NULL;
CREATE INDEX billing_events_tenant_idx ON billing_events (tenant_id, created_at DESC);

-- No tenant_id column (two tenants per row); same platform-or-owner policy is written below.
CREATE TABLE referral_rewards (
  id uuid PRIMARY KEY,
  referrer_tenant_id uuid NOT NULL REFERENCES tenants(id),
  referred_tenant_id uuid NOT NULL UNIQUE REFERENCES tenants(id),    -- one reward per referred teacher
  source text NOT NULL CHECK (source IN ('teacher','family','page')),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','granted','held_fraud','capped')),
  months int NOT NULL DEFAULT 1 CHECK (months >= 0),
  trigger_payment_id uuid REFERENCES billing_payments(id),
  granted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX referral_rewards_referrer_idx ON referral_rewards (referrer_tenant_id, granted_at);

CREATE TABLE family_invite_links (
  tenant_id uuid PRIMARY KEY REFERENCES tenants(id),
  code text NOT NULL UNIQUE,                     -- 'fam_' + 6 chars; public, non-secret
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE onboarding_milestones (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  key text NOT NULL,
  reached_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, key)
);

CREATE TABLE lifecycle_events (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  kind text NOT NULL,
  period_key text NOT NULL,
  sent_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, kind, period_key)
);

-- Read-only mirror of plan + usage for the teacher app (synced to staff devices).
CREATE TABLE tenant_billing_summary (
  tenant_id uuid PRIMARY KEY REFERENCES tenants(id),
  plan_code text REFERENCES plans(code),
  status text NOT NULL DEFAULT 'trial' CHECK (status IN ('trial','active','past_due','suspended','cancelled')),
  trial_ends_at timestamptz,
  current_period_end timestamptz,
  active_students int NOT NULL DEFAULT 0 CHECK (active_students >= 0),
  active_assistants int NOT NULL DEFAULT 0 CHECK (active_assistants >= 0),
  max_students int,
  max_assistants int,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- RLS: tenant or platform.
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['subscriptions','billing_cards','billing_payments','billing_events',
                           'family_invite_links','onboarding_milestones','lifecycle_events','tenant_billing_summary'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      $p$CREATE POLICY tenant_or_platform ON public.%I
         USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid
                OR current_setting('app.platform', true) = 'on')
         WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid
                OR current_setting('app.platform', true) = 'on')$p$, t);
  END LOOP;
END
$$;
ALTER TABLE referral_rewards ENABLE ROW LEVEL SECURITY;
ALTER TABLE referral_rewards FORCE ROW LEVEL SECURITY;
-- A referrer may read its own rewards; everything else is platform-only.
CREATE POLICY referrer_or_platform ON referral_rewards
  USING (referrer_tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid
         OR current_setting('app.platform', true) = 'on')
  WITH CHECK (current_setting('app.platform', true) = 'on');

-- Only the summary reaches devices (it is the one table without a payload of secrets or money detail).
SELECT public.enable_change_feed('tenant_billing_summary', 'tenant_id');

GRANT SELECT, INSERT, UPDATE ON subscriptions, billing_cards, billing_payments, referral_rewards,
  family_invite_links, tenant_billing_summary TO mudarris_app;
-- Append-only.
GRANT SELECT, INSERT ON billing_events, onboarding_milestones, lifecycle_events TO mudarris_app;

-- Backfill every existing tenant: a trial subscription (30 days from today, Pro), referral code,
-- family invite link and summary. Runs per tenant under that tenant's context so the summary's change-feed
-- trigger can write tenant_sync_state / sync_changes under FORCE RLS.
CREATE FUNCTION pg_temp.crockford(n int) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(substr('0123456789ABCDEFGHJKMNPQRSTVWXYZ', 1 + floor(random() * 32)::int, 1), '')
  FROM generate_series(1, n)
$$;
DO $$
DECLARE
  r record;
  v_code text;
  v_fam text;
  v_sub uuid;
  v_status text;
  v_trial_end timestamptz;
BEGIN
  FOR r IN SELECT id, created_at, status FROM tenants ORDER BY created_at LOOP
    PERFORM set_config('app.tenant_id', r.id::text, true);
    LOOP
      v_code := 'T-' || pg_temp.crockford(4);
      EXIT WHEN NOT EXISTS (SELECT 1 FROM tenants WHERE referral_code = v_code);
    END LOOP;
    UPDATE tenants SET referral_code = v_code WHERE id = r.id;
    LOOP
      v_fam := 'fam_' || pg_temp.crockford(6);
      EXIT WHEN NOT EXISTS (SELECT 1 FROM family_invite_links WHERE code = v_fam);
    END LOOP;
    INSERT INTO family_invite_links (tenant_id, code) VALUES (r.id, v_fam);
    v_sub := gen_random_uuid();
    -- Legacy tenants get a fresh 30-day trial from today (never a window that already ended).
    -- A suspended or cancelled tenant keeps that state; tenants.status itself is left unchanged.
    v_status := CASE WHEN r.status IN ('suspended','cancelled') THEN r.status ELSE 'trial' END;
    v_trial_end := greatest(r.created_at, now()) + interval '30 days';
    INSERT INTO subscriptions (id, tenant_id, plan_code, interval, price_egp, status, trial_ends_at)
      VALUES (v_sub, r.id, 'pro', 'month', 0.00, v_status, v_trial_end);
    INSERT INTO tenant_billing_summary (tenant_id, plan_code, status, trial_ends_at, max_students, max_assistants)
      SELECT r.id, 'pro', v_status, v_trial_end, p.max_students, p.max_assistants
      FROM plans p WHERE p.code = 'pro';
  END LOOP;
  PERFORM set_config('app.tenant_id', '', true);
END
$$;
