-- Roles. The migrating role (DATABASE_OWNER_URL) owns every table; there is no
-- separate mudarris_owner role. The app role is created without a password;
-- migrate.ts sets it from MUDARRIS_APP_PASSWORD when provided.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mudarris_app') THEN
    CREATE ROLE mudarris_app LOGIN NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE;
  END IF;
EXCEPTION WHEN duplicate_object THEN
  NULL; -- concurrent creation by another test database
END
$$;

CREATE EXTENSION IF NOT EXISTS citext;

CREATE TABLE tenants (
  id uuid PRIMARY KEY,
  slug citext UNIQUE,
  display_name text NOT NULL,
  status text NOT NULL DEFAULT 'trial' CHECK (status IN ('trial','active','past_due','suspended')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE staff_users (
  id uuid PRIMARY KEY,
  email citext NOT NULL UNIQUE,
  password_hash text NOT NULL,
  display_name text NOT NULL,
  must_change_password boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE memberships (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  user_id uuid NOT NULL REFERENCES staff_users(id),
  role text NOT NULL CHECK (role IN ('owner','supervisor','cashier','assistant')),
  permissions text[] NOT NULL DEFAULT '{}',
  status text NOT NULL DEFAULT 'active',
  UNIQUE (tenant_id, user_id)
);

CREATE TABLE refresh_tokens (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES staff_users(id),
  family_id uuid NOT NULL,
  token_hash bytea NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  rotated_at timestamptz,
  revoked_at timestamptz,
  device_name text
);
CREATE INDEX refresh_tokens_family_idx ON refresh_tokens (family_id);

CREATE TABLE students (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  name text NOT NULL,
  card_code text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, card_code)
);

CREATE TABLE access_codes (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL REFERENCES students(id),
  scope text NOT NULL CHECK (scope IN ('parent','student')),
  code_hmac bytea NOT NULL UNIQUE,
  code_enc bytea NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  rotated_at timestamptz
);
CREATE UNIQUE INDEX access_codes_one_active_idx ON access_codes (student_id, scope) WHERE active;

CREATE TABLE family_devices (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  access_code_id uuid NOT NULL REFERENCES access_codes(id),
  token_hash bytea NOT NULL UNIQUE,
  device_name text,
  last_seen_at timestamptz,
  revoked_at timestamptz
);

CREATE TABLE audit_log (
  id uuid PRIMARY KEY,
  tenant_id uuid,
  actor_type text NOT NULL,
  actor_id uuid,
  action text NOT NULL,
  entity text NOT NULL,
  entity_id uuid,
  data jsonb,
  at timestamptz NOT NULL DEFAULT now()
);

-- Row level security: tenant-scoped tables, forced so even the table owner is subject to it.
ALTER TABLE memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE memberships FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON memberships
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

ALTER TABLE students ENABLE ROW LEVEL SECURITY;
ALTER TABLE students FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON students
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

ALTER TABLE access_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE access_codes FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON access_codes
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

ALTER TABLE family_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE family_devices FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON family_devices
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
  WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

-- audit_log: tenant-less rows (e.g. failed logins) may be written but are readable only by the owner role.
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log FORCE ROW LEVEL SECURITY;
CREATE POLICY audit_insert ON audit_log FOR INSERT
  WITH CHECK (tenant_id IS NULL OR tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);
CREATE POLICY audit_select ON audit_log FOR SELECT
  USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);

-- Least-privilege grants for the app role.
GRANT USAGE ON SCHEMA public TO mudarris_app;
GRANT SELECT, INSERT, UPDATE ON tenants, staff_users TO mudarris_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON memberships, refresh_tokens, students, access_codes, family_devices TO mudarris_app;
GRANT SELECT, INSERT ON audit_log TO mudarris_app;
