-- The group a visitor asks for on the registration form (null: any of them). The teacher still decides.
ALTER TABLE pending_registrations
  ADD COLUMN group_id uuid,
  ADD CONSTRAINT pending_registrations_group_fk FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id);

-- A group's limit is now used: the page says which groups are full. Until here every group had 30, asked for or not, and
-- nothing read it, so a stored 30 says nothing about the group: it goes, and null means no limit.
ALTER TABLE groups ALTER COLUMN max_students DROP NOT NULL, ALTER COLUMN max_students DROP DEFAULT;
DO $$
DECLARE t record;
BEGIN
  FOR t IN SELECT id FROM tenants LOOP
    PERFORM set_config('app.tenant_id', t.id::text, true);
    UPDATE groups SET max_students = NULL WHERE tenant_id = t.id AND max_students = 30;
  END LOOP;
  PERFORM set_config('app.tenant_id', '', true);
END $$;
