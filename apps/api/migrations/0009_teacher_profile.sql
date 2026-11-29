-- Teacher profile + billing rules (one row per tenant) and public links. Both synced.
CREATE TABLE teacher_profiles (
  tenant_id uuid PRIMARY KEY REFERENCES tenants(id),
  display_name text NOT NULL,
  honorific text NOT NULL DEFAULT 'ustaz' CHECK (honorific IN ('mister', 'ustaz', 'miss', 'ustaza')),
  gender text NOT NULL DEFAULT 'male' CHECK (gender IN ('male', 'female')),
  subjects text[] NOT NULL DEFAULT '{}',
  grades_taught text[] NOT NULL DEFAULT '{}' CHECK (grades_taught <@ ARRAY[
    '1st_primary','2nd_primary','3rd_primary','4th_primary','5th_primary','6th_primary',
    '1st_preparatory','2nd_preparatory','3rd_preparatory',
    '1st_secondary','2nd_secondary','3rd_secondary']::text[]),
  timezone text NOT NULL DEFAULT 'Africa/Cairo',
  currency text NOT NULL DEFAULT 'EGP' CHECK (currency = 'EGP'),
  contact_phone text,
  slogan text,
  bio text,
  registration_open boolean NOT NULL DEFAULT true,
  billing_mode text NOT NULL DEFAULT 'monthly' CHECK (billing_mode IN ('monthly', 'per_session')),
  bill_day smallint NOT NULL DEFAULT 25 CHECK (bill_day BETWEEN 1 AND 28),
  half_month_threshold smallint NOT NULL DEFAULT 15 CHECK (half_month_threshold BETWEEN 1 AND 28),
  grace_days smallint NOT NULL DEFAULT 5 CHECK (grace_days BETWEEN 0 AND 27),
  sibling_discount_percent numeric(5,2) NOT NULL DEFAULT 50 CHECK (sibling_discount_percent BETWEEN 0 AND 100),
  exemption_reasons jsonb NOT NULL DEFAULT '[{"key":"father_deceased","label":"الأب متوفى"}]'
    CHECK (jsonb_typeof(exemption_reasons) = 'array'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((honorific IN ('mister', 'ustaz')) = (gender = 'male'))
);
SELECT public.enable_tenant_rls('teacher_profiles');
SELECT public.enable_change_feed('teacher_profiles', 'tenant_id');
GRANT SELECT, INSERT, UPDATE ON teacher_profiles TO mudarris_app;

CREATE TABLE teacher_links (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  platform text NOT NULL CHECK (platform IN ('website', 'youtube', 'facebook', 'tiktok', 'instagram', 'telegram', 'x', 'whatsapp')),
  url text NOT NULL CHECK (url ~* '^https://'),
  sort_order int NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, platform)
);
SELECT public.enable_tenant_rls('teacher_links');
SELECT public.enable_change_feed('teacher_links');
GRANT SELECT, INSERT, UPDATE, DELETE ON teacher_links TO mudarris_app;

-- Backfill: one default profile per existing tenant, written under that tenant's RLS
-- context so the feed trigger gives each one a change-feed entry.
DO $$
DECLARE t record;
BEGIN
  FOR t IN SELECT id, display_name FROM tenants LOOP
    PERFORM set_config('app.tenant_id', t.id::text, true);
    INSERT INTO teacher_profiles (tenant_id, display_name) VALUES (t.id, t.display_name);
  END LOOP;
  PERFORM set_config('app.tenant_id', '', true);
END;
$$;
