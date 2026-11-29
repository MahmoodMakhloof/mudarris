-- Helpers for every tenant-owned table added from Phase 2a on.

-- Enables + forces RLS and installs the standard tenant_isolation policy.
CREATE FUNCTION public.enable_tenant_rls(p_table regclass) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', p_table);
  EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', p_table);
  EXECUTE format(
    $p$CREATE POLICY tenant_isolation ON %s
       USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)
       WITH CHECK (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)$p$,
    p_table);
END;
$$;
REVOKE ALL ON FUNCTION public.enable_tenant_rls(regclass) FROM PUBLIC;

-- BEFORE UPDATE trigger: server-time updated_at, bumped only when the row really changed.
CREATE FUNCTION public.touch_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW IS DISTINCT FROM OLD THEN
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END;
$$;
