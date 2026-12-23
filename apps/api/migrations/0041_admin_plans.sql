-- Plans, the free trial and whether the website shows prices move from code to the admin panel (/admin/plans).
--
-- `plans` was a fixed three-row table that src/billing/plans.ts repeated in code. It is now the only catalogue: the API
-- reads every price and limit from it, and the platform admin changes it. A plan is hidden (is_active = false), never
-- deleted: subscriptions, payments and summaries point at it, and a hidden plan keeps renewing for whoever is on it.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0041 must be run by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

-- Codes are ids the API makes up for a new plan (src/billing/plans.ts), no longer a fixed list.
ALTER TABLE plans DROP CONSTRAINT plans_code_check;
ALTER TABLE plans ADD CONSTRAINT plans_code_check CHECK (code ~ '^[a-z][a-z0-9_]{1,31}$');
ALTER TABLE plans
  ADD COLUMN tagline text NOT NULL DEFAULT '',                -- one line on who the plan is for (pricing page)
  ADD COLUMN is_recommended boolean NOT NULL DEFAULT false;   -- the plan the pricing page points most teachers at
CREATE UNIQUE INDEX plans_one_recommended_idx ON plans (is_recommended) WHERE is_recommended;
-- Teachers never choose between two plans with one name. A hidden plan may share the name of the one that replaced it.
CREATE UNIQUE INDEX plans_visible_name_idx ON plans (name_ar) WHERE is_active;

UPDATE plans SET tagline = 'للمدرس اللي لسه بيبدأ أو مجموعاته قليلة.' WHERE code = 'basic';
UPDATE plans SET tagline = 'لأغلب المدرسين: مجموعات كتير وفريق مساعدين.', is_recommended = true WHERE code = 'pro';
-- Mudarris is one teacher's account; «سنتر» promised a centre of several teachers. The code stays, it is only an id.
UPDATE plans SET name_ar = 'خبير', tagline = 'للمدرس اللي طلابه كتير ومعاه فريق كامل.' WHERE code = 'center';

-- One row: what a new teacher's trial is, and whether the website shows prices (off until the owner says so).
CREATE TABLE billing_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  trial_days int NOT NULL DEFAULT 30 CHECK (trial_days BETWEEN 7 AND 90),
  trial_plan_code text NOT NULL REFERENCES plans(code),
  prices_public boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO billing_settings (trial_plan_code) VALUES ('pro');

-- Everyone reads the catalogue; only server code in the platform context (withPlatform: a signed-in admin) writes it.
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['plans','billing_settings'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY catalogue_read ON public.%I FOR SELECT USING (true)', t);
    EXECUTE format(
      $p$CREATE POLICY catalogue_platform_insert ON public.%I FOR INSERT
         WITH CHECK (current_setting('app.platform', true) = 'on')$p$, t);
    EXECUTE format(
      $p$CREATE POLICY catalogue_platform_update ON public.%I FOR UPDATE
         USING (current_setting('app.platform', true) = 'on')
         WITH CHECK (current_setting('app.platform', true) = 'on')$p$, t);
  END LOOP;
END
$$;
GRANT INSERT, UPDATE ON plans TO mudarris_app;
GRANT SELECT, UPDATE ON billing_settings TO mudarris_app;

-- The plans page shows who changed what. Those audit rows name no tenant, and tenant-less rows were readable by the
-- owner role only (0001); this opens just these two kinds, and only in the platform context.
CREATE POLICY audit_platform_catalogue ON audit_log FOR SELECT
  USING (tenant_id IS NULL AND entity IN ('plan','billing_settings') AND current_setting('app.platform', true) = 'on');

-- Teachers' devices show the plan's name, which can now change: the synced summary carries it.
ALTER TABLE tenant_billing_summary ADD COLUMN plan_name text;
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT id FROM tenants LOOP
    PERFORM set_config('app.tenant_id', r.id::text, true);
    UPDATE tenant_billing_summary s SET plan_name = p.name_ar FROM plans p WHERE p.code = s.plan_code AND s.tenant_id = r.id;
  END LOOP;
  PERFORM set_config('app.tenant_id', '', true);
END
$$;

-- After a plan's name or limits change: rewrites the summary (what devices show) of every teacher on it, inside the
-- caller's transaction, and returns how many changed. Not SECURITY DEFINER: the caller must already be in the platform
-- context. Like every writer of a synced table it takes each tenant's seq lock before the row (sync-writer.ts).
CREATE FUNCTION refresh_plan_summaries(p_code text)
RETURNS int
LANGUAGE plpgsql
VOLATILE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_before text := current_setting('app.tenant_id', true);
  v_tenant uuid;
  v_rows int;
  v_total int := 0;
BEGIN
  FOR v_tenant IN SELECT s.tenant_id FROM public.tenant_billing_summary s WHERE s.plan_code = p_code ORDER BY s.tenant_id LOOP
    PERFORM set_config('app.tenant_id', v_tenant::text, true);
    INSERT INTO public.tenant_sync_state AS t (tenant_id, last_seq) VALUES (v_tenant, 0)
      ON CONFLICT (tenant_id) DO UPDATE SET last_seq = t.last_seq;
    UPDATE public.tenant_billing_summary s
      SET plan_name = p.name_ar, max_students = p.max_students, max_assistants = p.max_assistants, updated_at = now()
      FROM public.plans p
      WHERE p.code = p_code AND s.tenant_id = v_tenant AND s.plan_code = p_code
        AND (s.plan_name, s.max_students, s.max_assistants) IS DISTINCT FROM (p.name_ar, p.max_students, p.max_assistants);
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    v_total := v_total + v_rows;
  END LOOP;
  PERFORM set_config('app.tenant_id', coalesce(v_before, ''), true);
  RETURN v_total;
END;
$$;
REVOKE ALL ON FUNCTION refresh_plan_summaries(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refresh_plan_summaries(text) TO mudarris_app;
