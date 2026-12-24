-- What a teacher spends on his work: rent, assistants, printing. Nobody's bill and not the platform's money: it is here so the month's
-- net is known beside what was collected. The id is made on the device. Synced.
CREATE TABLE expenses (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  date date NOT NULL,
  category text NOT NULL CHECK (category IN ('rent', 'staff', 'printing', 'transport', 'other')),
  amount numeric(12,2) NOT NULL CHECK (amount > 0),
  note text CHECK (note <> '' AND char_length(note) <= 200),
  created_by uuid NOT NULL REFERENCES staff_users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id)
);
CREATE INDEX expenses_date_idx ON expenses (tenant_id, date);
SELECT public.enable_tenant_rls('expenses');
SELECT public.enable_change_feed('expenses');
GRANT SELECT, INSERT, UPDATE, DELETE ON expenses TO mudarris_app;
