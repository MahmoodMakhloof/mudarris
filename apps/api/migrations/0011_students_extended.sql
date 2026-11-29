-- Full student record (synced table; change feed + RLS already attached in 0007).
ALTER TABLE students
  ADD COLUMN phone text CHECK (phone ~ '^01[0125][0-9]{8}$'),
  ADD COLUMN parent_name text,
  ADD COLUMN parent_phone text CHECK (parent_phone ~ '^01[0125][0-9]{8}$'),
  ADD COLUMN group_id uuid,
  ADD COLUMN discount_type text NOT NULL DEFAULT 'none' CHECK (discount_type IN ('none', 'sibling', 'free', 'custom')),
  ADD COLUMN discount_value numeric(12,2) NOT NULL DEFAULT 0 CHECK (discount_value >= 0),
  ADD COLUMN discount_is_percent boolean NOT NULL DEFAULT true,
  ADD COLUMN exemption_reason text,
  ADD COLUMN family_id uuid,
  ADD COLUMN is_private boolean NOT NULL DEFAULT false,
  ADD COLUMN custom_monthly_fee numeric(12,2) CHECK (custom_monthly_fee >= 0),
  ADD COLUMN private_schedule jsonb,
  ADD COLUMN status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive', 'suspended')),
  ADD COLUMN notes text,
  ADD COLUMN join_date date,
  ADD COLUMN deleted_at timestamptz,
  ADD CONSTRAINT students_discount_percent_max CHECK (NOT discount_is_percent OR discount_value <= 100),
  ADD CONSTRAINT students_group_fk FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id);
CREATE INDEX students_group_idx ON students (tenant_id, group_id);
CREATE INDEX students_family_idx ON students (tenant_id, family_id);
CREATE INDEX students_parent_phone_idx ON students (tenant_id, parent_phone);
