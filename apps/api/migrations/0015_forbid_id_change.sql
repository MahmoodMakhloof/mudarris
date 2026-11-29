-- Synced rows never change identity: the change feed keys entries by (entity, id), so
-- an UPDATE that rewrites the id (or tenant_id) would orphan the device copy under the
-- old id. BEFORE UPDATE guard on every synced table; raises check_violation (23514),
-- which the command engine maps to validation_failed.

-- TG_ARGV[0] = the feed id column (same argument as record_sync_change).
CREATE FUNCTION public.forbid_id_change() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_old jsonb := to_jsonb(OLD);
  v_new jsonb := to_jsonb(NEW);
BEGIN
  IF (v_old->TG_ARGV[0]) IS DISTINCT FROM (v_new->TG_ARGV[0])
     OR (v_old->'tenant_id') IS DISTINCT FROM (v_new->'tenant_id') THEN
    RAISE EXCEPTION 'the id of a % row cannot change', TG_TABLE_NAME USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.forbid_id_change() FROM PUBLIC;

-- Future synced tables get the guard from enable_change_feed itself.
CREATE OR REPLACE FUNCTION public.enable_change_feed(p_table regclass, p_id_column text DEFAULT 'id') RETURNS void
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
  EXECUTE format(
    'CREATE TRIGGER sync_forbid_id_change BEFORE UPDATE ON %s
       FOR EACH ROW EXECUTE FUNCTION public.forbid_id_change(%L)',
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

-- Existing synced tables: same id column their feed trigger was installed with.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT t.tgrelid::regclass AS tbl,
           convert_from(substring(t.tgargs FROM 1 FOR position('\x00'::bytea IN t.tgargs) - 1), 'UTF8') AS col
    FROM pg_trigger t
    WHERE t.tgname = 'sync_change_feed' AND NOT t.tgisinternal
  LOOP
    EXECUTE format(
      'CREATE TRIGGER sync_forbid_id_change BEFORE UPDATE ON %s
         FOR EACH ROW EXECUTE FUNCTION public.forbid_id_change(%L)',
      r.tbl, r.col);
  END LOOP;
END;
$$;
