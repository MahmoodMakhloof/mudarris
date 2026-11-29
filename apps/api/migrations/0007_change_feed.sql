-- Per-tenant, gap-free, commit-ordered change log (compacted: one row per entity).
--
-- Why no gaps: every writer of a tenant increments tenant_sync_state.last_seq with
-- INSERT .. ON CONFLICT DO UPDATE, which row-locks the counter until COMMIT/ROLLBACK.
-- A second writer blocks until the first commits (then reads its incremented value)
-- or rolls back (then reuses the number). So a snapshot reading last_seq = N contains
-- every change with seq <= N and none above.

CREATE TABLE tenant_sync_state (
  tenant_id uuid PRIMARY KEY REFERENCES tenants(id),
  last_seq bigint NOT NULL DEFAULT 0
);
SELECT public.enable_tenant_rls('tenant_sync_state');

CREATE TABLE sync_changes (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  seq bigint NOT NULL,
  entity text NOT NULL,
  entity_id uuid NOT NULL,
  op text NOT NULL CHECK (op IN ('upsert', 'delete')),
  PRIMARY KEY (tenant_id, seq),
  UNIQUE (tenant_id, entity, entity_id)
);
SELECT public.enable_tenant_rls('sync_changes');

GRANT SELECT, INSERT, UPDATE ON tenant_sync_state, sync_changes TO mudarris_app;

-- AFTER INSERT OR UPDATE OR DELETE, FOR EACH ROW; TG_ARGV[0] = id column name.
-- Runs as the invoker (mudarris_app under app.tenant_id), so RLS applies to its writes.
CREATE FUNCTION public.record_sync_change() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_row jsonb;
  v_tenant uuid;
  v_seq bigint;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN RETURN NULL; END IF;
  IF TG_OP = 'DELETE' THEN v_row := to_jsonb(OLD); ELSE v_row := to_jsonb(NEW); END IF;
  v_tenant := (v_row->>'tenant_id')::uuid;
  INSERT INTO public.tenant_sync_state AS s (tenant_id, last_seq) VALUES (v_tenant, 1)
    ON CONFLICT (tenant_id) DO UPDATE SET last_seq = s.last_seq + 1
    RETURNING last_seq INTO v_seq;              -- row lock held until COMMIT/ROLLBACK
  INSERT INTO public.sync_changes AS c (tenant_id, seq, entity, entity_id, op)
    VALUES (v_tenant, v_seq, TG_TABLE_NAME, (v_row->>TG_ARGV[0])::uuid,
            CASE WHEN TG_OP = 'DELETE' THEN 'delete' ELSE 'upsert' END)
    ON CONFLICT (tenant_id, entity, entity_id) DO UPDATE SET seq = EXCLUDED.seq, op = EXCLUDED.op;
  RETURN NULL;
END;
$$;
-- Trigger functions cannot be called directly; EXECUTE is only checked at CREATE TRIGGER.
REVOKE ALL ON FUNCTION public.record_sync_change() FROM PUBLIC;

-- Installs the feed trigger (and server-time updated_at stamping when the table has
-- updated_at) on a synced tenant table. Owner-only, like enable_tenant_rls; call once per table.
CREATE FUNCTION public.enable_change_feed(p_table regclass, p_id_column text DEFAULT 'id') RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_attribute
                 WHERE attrelid = p_table AND attname = p_id_column AND NOT attisdropped AND attnum > 0) THEN
    RAISE EXCEPTION 'enable_change_feed: % has no column %', p_table, p_id_column;
  END IF;
  EXECUTE format(
    'CREATE TRIGGER sync_change_feed AFTER INSERT OR UPDATE OR DELETE ON %s
       FOR EACH ROW EXECUTE FUNCTION public.record_sync_change(%L)',
    p_table, p_id_column);
  IF EXISTS (SELECT 1 FROM pg_attribute
             WHERE attrelid = p_table AND attname = 'updated_at' AND NOT attisdropped AND attnum > 0) THEN
    EXECUTE format(
      'CREATE TRIGGER sync_touch_updated_at BEFORE UPDATE ON %s
         FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at()',
      p_table);
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.enable_change_feed(regclass, text) FROM PUBLIC;

ALTER TABLE students ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();
SELECT public.enable_change_feed('students');
