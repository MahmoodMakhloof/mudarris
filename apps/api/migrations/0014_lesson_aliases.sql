-- Client ids that lesson.create deduplicated onto an existing lesson (ruling R15).
-- Offline clients never edit sent payloads, so a later lesson.patch / entity.delete may
-- still name the client's id; the server resolves it here to the canonical lesson.
-- Not synced: clients learn the canonical id from the create result (data.canonicalId).
CREATE TABLE lesson_aliases (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  alias_id uuid NOT NULL,
  lesson_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, alias_id),
  FOREIGN KEY (tenant_id, lesson_id) REFERENCES lessons(tenant_id, id) ON DELETE CASCADE
);
CREATE INDEX lesson_aliases_lesson ON lesson_aliases (tenant_id, lesson_id);
SELECT public.enable_tenant_rls('lesson_aliases');
GRANT SELECT, INSERT, DELETE ON lesson_aliases TO mudarris_app;
