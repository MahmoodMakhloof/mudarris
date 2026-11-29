-- Groups (a teacher's classes) and lessons (curriculum topics for exams). Both synced.
CREATE TABLE groups (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  name text NOT NULL,
  subject text NOT NULL,
  stage text NOT NULL CHECK (stage IN ('primary', 'preparatory', 'secondary')),
  grade_year text NOT NULL CHECK (grade_year IN ('1st_primary','2nd_primary','3rd_primary','4th_primary','5th_primary','6th_primary','1st_preparatory','2nd_preparatory','3rd_preparatory','1st_secondary','2nd_secondary','3rd_secondary') AND grade_year LIKE '%\_' || stage),
  schedule jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(schedule) = 'array'),
  max_students int NOT NULL DEFAULT 30 CHECK (max_students > 0),
  billing_mode text NOT NULL DEFAULT 'monthly' CHECK (billing_mode IN ('monthly', 'per_session')),
  price_per_month numeric(12,2) NOT NULL DEFAULT 0 CHECK (price_per_month >= 0),
  price_per_session numeric(12,2) NOT NULL DEFAULT 0 CHECK (price_per_session >= 0),
  is_online boolean NOT NULL DEFAULT false,
  color text CHECK (color ~ '^#[0-9A-F]{6}$'),
  sort_order int NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'archived', 'deleted')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id)
);
SELECT public.enable_tenant_rls('groups');
SELECT public.enable_change_feed('groups');
GRANT SELECT, INSERT, UPDATE ON groups TO mudarris_app;

CREATE TABLE lessons (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  subject text NOT NULL,
  stage text NOT NULL CHECK (stage IN ('primary', 'preparatory', 'secondary')),
  grade_year text CHECK (grade_year IN ('1st_primary','2nd_primary','3rd_primary','4th_primary','5th_primary','6th_primary','1st_preparatory','2nd_preparatory','3rd_preparatory','1st_secondary','2nd_secondary','3rd_secondary') AND grade_year LIKE '%\_' || stage),
  term text CHECK (term IN ('term1', 'term2')),
  name text NOT NULL,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id)
);
CREATE UNIQUE INDEX lessons_natural_key ON lessons
  (tenant_id, lower(subject), stage, coalesce(grade_year, ''), coalesce(term, ''), lower(name));
SELECT public.enable_tenant_rls('lessons');
SELECT public.enable_change_feed('lessons');
GRANT SELECT, INSERT, UPDATE, DELETE ON lessons TO mudarris_app;
