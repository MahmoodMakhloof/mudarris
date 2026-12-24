-- One class of a group on one day, beyond who came: what was taught, the homework in words, and a change of plan. Keyed like the marks
-- (the id is a uuid v5 of the group and the day), so every device names the same row offline. Synced; the families of the group read it.
CREATE TABLE class_days (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  group_id uuid NOT NULL,
  date date NOT NULL,
  topic text CHECK (topic <> '' AND char_length(topic) <= 200),
  homework text CHECK (homework <> '' AND char_length(homework) <= 1000),
  -- Null: held as the timetable says. cancelled: off. moved: held on new_date at new_time instead. extra: a class the timetable does not
  -- have, on this day at new_time.
  plan text CHECK (plan IN ('cancelled', 'moved', 'extra')),
  new_date date,
  new_time text CHECK (new_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  duration_minutes int CHECK (duration_minutes BETWEEN 15 AND 480),
  -- Told to the families with the change.
  plan_note text CHECK (plan_note <> '' AND char_length(plan_note) <= 300),
  updated_by uuid NOT NULL REFERENCES staff_users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, group_id, date),
  FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id),
  CHECK ((coalesce(plan, '') = 'moved') = (new_date IS NOT NULL)),
  CHECK ((coalesce(plan, '') IN ('moved', 'extra')) = (new_time IS NOT NULL)),
  CHECK (plan IS NOT NULL OR (duration_minutes IS NULL AND plan_note IS NULL)),
  -- A row with nothing to say is not kept.
  CHECK (topic IS NOT NULL OR homework IS NOT NULL OR plan IS NOT NULL)
);
-- A class that was moved to a day is looked for by that day too.
CREATE INDEX class_days_new_date_idx ON class_days (tenant_id, group_id, new_date) WHERE new_date IS NOT NULL;
SELECT public.enable_tenant_rls('class_days');
SELECT public.enable_change_feed('class_days');
GRANT SELECT, INSERT, UPDATE, DELETE ON class_days TO mudarris_app;
