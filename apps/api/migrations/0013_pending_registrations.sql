-- Public registration requests waiting for the teacher to convert or dismiss. Synced.
CREATE TABLE pending_registrations (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  name text NOT NULL CHECK (char_length(name) BETWEEN 5 AND 80),
  name_norm text NOT NULL,
  grade_year text NOT NULL CHECK (grade_year IN ('1st_primary','2nd_primary','3rd_primary','4th_primary','5th_primary','6th_primary','1st_preparatory','2nd_preparatory','3rd_preparatory','1st_secondary','2nd_secondary','3rd_secondary')),
  phone text CHECK (phone ~ '^01[0125][0-9]{8}$'),
  parent_phone text NOT NULL CHECK (parent_phone ~ '^01[0125][0-9]{8}$'),
  area_name text NOT NULL CHECK (char_length(area_name) BETWEEN 2 AND 60),
  exemption_reason text,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, parent_phone, name_norm)
);
SELECT public.enable_tenant_rls('pending_registrations');
SELECT public.enable_change_feed('pending_registrations');
GRANT SELECT, INSERT, UPDATE, DELETE ON pending_registrations TO mudarris_app;
