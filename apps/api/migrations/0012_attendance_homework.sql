-- Attendance and homework marks, one row per (student, group, date). The id is a deterministic
-- uuid v5 of that natural key so every device derives the same id offline. Both are synced.
CREATE TABLE attendance (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  group_id uuid NOT NULL,
  date date NOT NULL,
  status text NOT NULL CHECK (status IN ('present', 'absent', 'late')),
  marked_by uuid NOT NULL REFERENCES staff_users(id),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, student_id, group_id, date),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id)
);
CREATE INDEX attendance_group_date_idx ON attendance (tenant_id, group_id, date);
SELECT public.enable_tenant_rls('attendance');
SELECT public.enable_change_feed('attendance');
GRANT SELECT, INSERT, UPDATE, DELETE ON attendance TO mudarris_app;

CREATE TABLE homework (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  group_id uuid NOT NULL,
  date date NOT NULL,
  status text NOT NULL CHECK (status IN ('not_submitted', 'done', 'not_done', 'late')),
  marked_by uuid NOT NULL REFERENCES staff_users(id),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, student_id, group_id, date),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id)
);
CREATE INDEX homework_group_date_idx ON homework (tenant_id, group_id, date);
SELECT public.enable_tenant_rls('homework');
SELECT public.enable_change_feed('homework');
GRANT SELECT, INSERT, UPDATE, DELETE ON homework TO mudarris_app;
