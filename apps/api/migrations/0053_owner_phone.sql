-- A teacher's own WhatsApp number, given at sign-up if he wants. It is between him and the platform: who runs it writes to him when he
-- stops halfway, and knows him by it when he forgets his password. Never on his page (that is teacher_profiles.contact_phone).
ALTER TABLE staff_users ADD COLUMN phone text CHECK (phone ~ '^01[0125][0-9]{8}$');

-- When the admin last wrote to a teacher: one line of the log for each message, few and far between.
CREATE INDEX audit_log_contacted_idx ON audit_log (tenant_id, at DESC) WHERE action = 'admin.teacher_contacted';

-- What follows is for the admin's pages. As in 0036: owner-owned SECURITY DEFINER functions behind AdminJwtGuard, tenant and staff
-- identity only; FORCE RLS binds the owner too, so it needs its own read policies.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'admin read functions must be created by the migrating owner role, not mudarris_app';
  END IF;
  EXECUTE format('CREATE POLICY admin_owner_select ON public.teacher_profiles FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY admin_owner_select ON public.onboarding_milestones FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY admin_owner_select ON public.sync_commands FOR SELECT TO %I USING (true)', current_user);
END
$$;

-- Who to talk to about a tenant, on which number, and when he was last written to. The number on his page stands in for his own when he
-- gave none.
CREATE FUNCTION admin_owner(p_tenant uuid)
RETURNS TABLE (email text, phone text, honorific text, contacted_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.email::text, coalesce(u.phone, p.contact_phone), p.honorific,
         (SELECT max(a.at) FROM public.audit_log a WHERE a.tenant_id = p_tenant AND a.action = 'admin.teacher_contacted')
    FROM public.memberships m
    JOIN public.staff_users u ON u.id = m.user_id
    LEFT JOIN public.teacher_profiles p ON p.tenant_id = m.tenant_id
   WHERE m.tenant_id = p_tenant AND m.role = 'owner'
   ORDER BY m.id LIMIT 1;
$$;

-- When the teacher or one of his staff last did something: what an app sent, or an act of theirs in the log. What the server does by
-- itself (a month's invoices) and what the admin does to the account say nothing about him.
CREATE FUNCTION admin_last_activity(p_tenant uuid)
RETURNS timestamptz
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT greatest(
    (SELECT max(c.received_at) FROM public.sync_commands c WHERE c.tenant_id = p_tenant),
    (SELECT a.at FROM public.audit_log a WHERE a.tenant_id = p_tenant AND a.actor_type = 'staff' ORDER BY a.at DESC LIMIT 1)
  );
$$;

-- The teachers of the last p_days, newest first, and the first steps each has reached.
CREATE FUNCTION admin_newcomers(p_days int)
RETURNS TABLE (
  id uuid, display_name text, honorific text, owner_email text, owner_phone text,
  created_at timestamptz, last_activity_at timestamptz, contacted_at timestamptz, milestones text[]
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT t.id, t.display_name, o.honorific, o.email, o.phone, t.created_at, public.admin_last_activity(t.id), o.contacted_at,
         coalesce((SELECT array_agg(m.key ORDER BY m.reached_at) FROM public.onboarding_milestones m WHERE m.tenant_id = t.id), '{}')
  FROM public.tenants t
  LEFT JOIN LATERAL public.admin_owner(t.id) o ON true
  WHERE t.status IN ('trial', 'active') AND t.created_at >= now() - make_interval(days => p_days)
  ORDER BY t.created_at DESC, t.id
  LIMIT 200;
$$;

-- The list and the page of 0036, with two things put right. The last activity was any line of the log: a teacher who only takes
-- attendance, which the log does not keep, looked gone, and one whose trial the admin extended looked busy. And the search takes a name
-- however its letters are written (أحمد, احمد), and the number a teacher writes from.
CREATE FUNCTION admin_search_text(p text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = public, pg_temp
AS $$
  SELECT translate(lower(coalesce(p, '')), 'أإآٱىةؤئ', 'اااايهوي');
$$;

CREATE OR REPLACE FUNCTION admin_list_tenants(p_q text, p_status text, p_limit int, p_offset int)
RETURNS TABLE (
  id uuid, slug text, display_name text, status text, created_at timestamptz, owner_email text,
  staff_count int, active_students int, last_activity_at timestamptz, total_count bigint
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH params AS (
    SELECT '%' || replace(replace(replace(public.admin_search_text(p_q), '\', '\\'), '%', '\%'), '_', '\_') || '%' AS pat
  ),
  base AS (
    SELECT t.id, t.slug::text AS slug, t.display_name, t.status, t.created_at, o.email AS owner_email, o.phone AS owner_phone
    FROM public.tenants t
    LEFT JOIN LATERAL public.admin_owner(t.id) o ON true
    WHERE p_status IS NULL OR t.status = p_status
  ),
  filtered AS (
    SELECT b.*, count(*) OVER () AS total_count
    FROM base b, params
    WHERE coalesce(p_q, '') = ''
       OR public.admin_search_text(b.display_name) LIKE params.pat
       OR b.slug ILIKE params.pat
       OR b.owner_email ILIKE params.pat
       OR b.owner_phone LIKE params.pat
    ORDER BY b.created_at DESC, b.id
    LIMIT least(greatest(coalesce(p_limit, 25), 1), 100)
    OFFSET greatest(coalesce(p_offset, 0), 0)
  )
  SELECT f.id, f.slug, f.display_name, f.status, f.created_at, f.owner_email,
         (SELECT count(*)::int FROM public.memberships m WHERE m.tenant_id = f.id AND m.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = f.id AND s.status = 'active' AND s.deleted_at IS NULL),
         public.admin_last_activity(f.id),
         f.total_count
  FROM filtered f
  ORDER BY f.created_at DESC, f.id;
$$;

CREATE OR REPLACE FUNCTION admin_tenant_detail(p_id uuid)
RETURNS TABLE (
  id uuid, slug text, display_name text, status text, created_at timestamptz, owner_email text,
  staff_count int, active_students int, last_activity_at timestamptz, total_count bigint,
  groups_active int, students_total int, family_devices int, pending_registrations int, staff jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT t.id, t.slug::text, t.display_name, t.status, t.created_at,
         (SELECT o.email FROM public.admin_owner(t.id) o),
         (SELECT count(*)::int FROM public.memberships m WHERE m.tenant_id = t.id AND m.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = t.id AND s.status = 'active' AND s.deleted_at IS NULL),
         public.admin_last_activity(t.id),
         1::bigint,
         (SELECT count(*)::int FROM public.groups g WHERE g.tenant_id = t.id AND g.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = t.id AND s.deleted_at IS NULL),
         (SELECT count(*)::int FROM public.family_devices d WHERE d.tenant_id = t.id AND d.revoked_at IS NULL),
         (SELECT count(*)::int FROM public.pending_registrations r WHERE r.tenant_id = t.id),
         coalesce((
           SELECT jsonb_agg(jsonb_build_object('email', u.email::text, 'role', m.role, 'status', m.status)
                            ORDER BY (m.role = 'owner') DESC, u.email)
           FROM public.memberships m JOIN public.staff_users u ON u.id = m.user_id
           WHERE m.tenant_id = t.id
         ), '[]'::jsonb)
  FROM public.tenants t
  WHERE t.id = p_id;
$$;

REVOKE ALL ON FUNCTION admin_owner(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION admin_last_activity(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION admin_newcomers(int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_owner(uuid) TO mudarris_app;
GRANT EXECUTE ON FUNCTION admin_newcomers(int) TO mudarris_app;
