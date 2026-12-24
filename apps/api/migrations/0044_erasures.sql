-- Erasing what is kept here about somebody who asks for it. Egypt's data law (151 of 2020) gives everybody that right, and
-- the privacy page promises it.
--
-- A student is erased by the teacher who keeps his data (student.erase). A teacher asks in the app, and whoever runs the
-- platform erases him on the server (mudarris erase-teacher): the API itself cannot. What stays is money without a name:
-- the teacher's accounts keep their sums, and the platform keeps what it was paid. The files (exam photos, logos) follow in
-- the retention job, which finds them through `erasures`.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION '0044 must be run by the migrating owner role, not mudarris_app';
  END IF;
  -- FORCE RLS binds the owner too (unless superuser), and the history has no tenant policy for these two.
  EXECUTE format($p$CREATE POLICY erase_owner_update ON public.audit_log FOR UPDATE TO %I
    USING (tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)$p$, current_user);
  -- A failed login has no tenant, and says which e-mail was tried.
  EXECUTE format($p$CREATE POLICY erase_owner_delete ON public.audit_log FOR DELETE TO %I
    USING (tenant_id IS NULL OR tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid)$p$, current_user);
END
$$;

-- Who was erased, and which teacher waits to be. Ids only, never a name. The rows stay so that the files can follow, and so
-- that a backup put back later does not bring anybody back (erase_again below).
-- The column is owner_tenant_id, as in tenant_slug_history: the list is the platform's own and is read across tenants.
CREATE TABLE erasures (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid,                                -- NULL: the teacher's whole account
  requested_at timestamptz NOT NULL DEFAULT now(),
  erased_at timestamptz,                          -- NULL: a teacher who asked and is still here
  files_erased_at timestamptz,
  CHECK (student_id IS NULL OR erased_at IS NOT NULL),
  CHECK (files_erased_at IS NULL OR erased_at IS NOT NULL)
);
CREATE UNIQUE INDEX erasures_subject_idx ON erasures (owner_tenant_id, (coalesce(student_id, owner_tenant_id)));
CREATE INDEX erasures_files_idx ON erasures (erased_at) WHERE files_erased_at IS NULL;
ALTER TABLE erasures ENABLE ROW LEVEL SECURITY;
ALTER TABLE erasures FORCE ROW LEVEL SECURITY;
CREATE POLICY own_or_platform_select ON erasures FOR SELECT
  USING (owner_tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid OR current_setting('app.platform', true) = 'on');
CREATE POLICY own_or_platform_update ON erasures FOR UPDATE
  USING (owner_tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid OR current_setting('app.platform', true) = 'on');
CREATE POLICY own_insert ON erasures FOR INSERT
  WITH CHECK (owner_tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid);
-- A teacher may take his request back while it waits. What was erased stays on the list.
CREATE POLICY own_waiting_delete ON erasures FOR DELETE
  USING (owner_tenant_id = nullif(current_setting('app.tenant_id', true), '')::uuid AND erased_at IS NULL);
GRANT SELECT, INSERT, DELETE ON erasures TO mudarris_app;
GRANT UPDATE (files_erased_at) ON erasures TO mudarris_app;

-- One student of the tenant in app.tenant_id. False: he has no such student.
-- The row itself stays, without a name, for the invoices and payments that hang on it; phones learn all of it from the
-- change feed like any other change.
CREATE FUNCTION erase_student(p_student uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tenant uuid := nullif(current_setting('app.tenant_id', true), '')::uuid;
  v_student public.students%ROWTYPE;
  v_words text[];
BEGIN
  SELECT * INTO v_student FROM public.students WHERE id = p_student AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;

  -- What he did, and what was written about it.
  DELETE FROM public.notifications
   WHERE tenant_id = v_tenant AND (student_id = p_student OR strpos(data::text, p_student::text) > 0);
  DELETE FROM public.essay_grade_events e USING public.exam_results r
   WHERE r.tenant_id = v_tenant AND r.student_id = p_student AND e.tenant_id = v_tenant AND e.result_id = r.id;
  DELETE FROM public.exam_result_submissions s USING public.exam_results r
   WHERE r.tenant_id = v_tenant AND r.student_id = p_student AND s.tenant_id = v_tenant AND s.result_id = r.id;
  DELETE FROM public.exam_results WHERE tenant_id = v_tenant AND student_id = p_student;
  DELETE FROM public.homework WHERE tenant_id = v_tenant AND student_id = p_student;
  DELETE FROM public.attendance WHERE tenant_id = v_tenant AND student_id = p_student;

  -- Who could open it, and who agreed to it.
  DELETE FROM public.family_devices d USING public.access_codes a
   WHERE a.tenant_id = v_tenant AND a.student_id = p_student AND d.tenant_id = v_tenant AND d.access_code_id = a.id;
  DELETE FROM public.access_codes WHERE tenant_id = v_tenant AND student_id = p_student;
  DELETE FROM public.guardian_consents WHERE tenant_id = v_tenant AND student_id = p_student;
  DELETE FROM public.pending_registrations
   WHERE tenant_id = v_tenant AND name = v_student.name AND parent_phone = v_student.parent_phone;

  -- The words beside the money. The sums stay.
  UPDATE public.payment_events SET note = NULL WHERE tenant_id = v_tenant AND student_id = p_student AND note IS NOT NULL;
  UPDATE public.invoice_adjustments SET note = NULL WHERE tenant_id = v_tenant AND student_id = p_student AND note IS NOT NULL;

  -- The history keeps who did what and when, not what the record said.
  v_words := array_remove(ARRAY[p_student::text, to_jsonb(v_student.name)::text, to_jsonb(v_student.phone)::text,
                                to_jsonb(v_student.parent_name)::text, to_jsonb(v_student.parent_phone)::text], NULL);
  UPDATE public.audit_log a SET data = '{}'
   WHERE a.tenant_id = v_tenant AND a.data <> '{}'
     AND (a.entity_id = p_student OR EXISTS (SELECT 1 FROM unnest(v_words) w WHERE strpos(a.data::text, w) > 0));

  UPDATE public.students
     SET name = 'طالب اتمسحت بياناته',
         -- The printed card stops meaning anything. Hexadecimal digits are all letters a card code may have.
         card_code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),
         phone = NULL, parent_name = NULL, parent_phone = NULL, notes = NULL, exemption_reason = NULL,
         private_schedule = NULL, family_id = NULL, join_date = NULL, group_id = NULL,
         status = 'inactive', deleted_at = coalesce(deleted_at, now())
   WHERE id = p_student AND tenant_id = v_tenant;

  INSERT INTO public.erasures (owner_tenant_id, student_id, erased_at) VALUES (v_tenant, p_student, now())
    ON CONFLICT (owner_tenant_id, (coalesce(student_id, owner_tenant_id)))
    DO UPDATE SET erased_at = now(), files_erased_at = NULL;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION erase_student(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION erase_student(uuid) TO mudarris_app;

-- A teacher and everything he kept here, with his login and his assistants'. False: there is no such teacher.
-- Not granted to the API: it runs as the owner, on the server.
CREATE FUNCTION erase_tenant(p_tenant uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_users uuid[];
  t text;
BEGIN
  PERFORM 1 FROM public.tenants WHERE id = p_tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  PERFORM set_config('app.tenant_id', p_tenant::text, true);

  -- What hangs on something goes before it. The change feed is last: every line above writes to it. (class_days and expenses are
  -- made by 0047 and 0048.)
  FOREACH t IN ARRAY ARRAY[
    'notification_deliveries', 'notifications', 'staff_devices', 'family_devices', 'access_codes', 'guardian_consents',
    'pending_registrations', 'essay_grade_events', 'exam_result_submissions', 'exam_results', 'exam_questions', 'exams',
    'exam_lan_secrets', 'question_bank', 'lesson_aliases', 'lessons', 'homework', 'attendance', 'class_days', 'expenses',
    'invoice_adjustments', 'money_conflicts', 'student_credits', 'payment_events', 'invoices', 'billing_calendar',
    'students', 'groups', 'teacher_links', 'teacher_profiles', 'family_invite_links', 'onboarding_milestones', 'lifecycle_events',
    'tenant_billing_summary', 'billing_cards', 'audit_log', 'sync_commands', 'sync_changes', 'tenant_sync_state'
  ] LOOP
    EXECUTE format('DELETE FROM public.%I WHERE tenant_id = $1', t) USING p_tenant;
  END LOOP;
  DELETE FROM public.tenant_slug_history WHERE owner_tenant_id = p_tenant;

  -- What the platform was paid stays: the plan, the sum and the day. What the payment company wrote about him does not.
  UPDATE public.subscriptions
     SET status = 'cancelled', cancelled_at = coalesce(cancelled_at, now()), auto_renew = false, payment_method = NULL
   WHERE tenant_id = p_tenant;
  UPDATE public.billing_payments SET raw = NULL, error = NULL WHERE tenant_id = p_tenant;
  UPDATE public.billing_events SET payload = '{}' WHERE tenant_id = p_tenant;

  -- His login and his assistants': a login works for one teacher only (memberships_user_id_key).
  SELECT array_agg(user_id) INTO v_users FROM public.memberships WHERE tenant_id = p_tenant;
  DELETE FROM public.audit_log a USING public.staff_users u
   WHERE u.id = ANY (v_users) AND a.tenant_id IS NULL
     AND (a.entity_id = u.id OR strpos(a.data::text, to_jsonb(u.email::text)::text) > 0);
  DELETE FROM public.memberships WHERE tenant_id = p_tenant;
  DELETE FROM public.refresh_tokens WHERE user_id = ANY (v_users);
  DELETE FROM public.password_reset_tokens WHERE user_id = ANY (v_users);
  DELETE FROM public.staff_users WHERE id = ANY (v_users);

  UPDATE public.tenants
     SET slug = NULL, display_name = 'حساب اتمسح', status = 'cancelled', referral_code = NULL, signup_ref = NULL
   WHERE id = p_tenant;

  DELETE FROM public.erasures WHERE owner_tenant_id = p_tenant AND student_id IS NOT NULL;
  INSERT INTO public.erasures (owner_tenant_id, erased_at) VALUES (p_tenant, now())
    ON CONFLICT (owner_tenant_id, (coalesce(student_id, owner_tenant_id)))
    DO UPDATE SET erased_at = now(), files_erased_at = NULL;
  INSERT INTO public.audit_log (id, tenant_id, actor_type, actor_id, action, entity, entity_id, data)
    VALUES (gen_random_uuid(), NULL, 'system', NULL, 'tenant.erased', 'tenant', p_tenant, '{}');
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION erase_tenant(uuid) FROM PUBLIC;

-- After a backup was put back: erases again whoever is on [p_list], the `erasures` of the database it replaced, as
-- [{"tenant": …, "student": … or null}]. Returns how many were back. Their files are looked for again, and so are those of
-- everybody erased before: the photos came back too.
CREATE FUNCTION erase_again(p_list jsonb)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r record;
  n int := 0;
BEGIN
  PERFORM set_config('app.platform', 'on', true);
  UPDATE public.erasures SET files_erased_at = NULL WHERE files_erased_at IS NOT NULL;
  -- Teachers first: a student of an erased teacher is gone with him.
  FOR r IN
    SELECT tenant, student FROM jsonb_to_recordset(coalesce(p_list, '[]')) AS x(tenant uuid, student uuid)
     ORDER BY student IS NOT NULL
  LOOP
    CONTINUE WHEN EXISTS (
      SELECT 1 FROM public.erasures e
       WHERE e.owner_tenant_id = r.tenant AND e.erased_at IS NOT NULL AND (e.student_id IS NULL OR e.student_id = r.student));
    IF r.student IS NULL THEN
      IF public.erase_tenant(r.tenant) THEN n := n + 1; END IF;
    ELSE
      PERFORM set_config('app.tenant_id', r.tenant::text, true);
      IF public.erase_student(r.student) THEN n := n + 1; END IF;
    END IF;
  END LOOP;
  RETURN n;
END;
$$;
REVOKE ALL ON FUNCTION erase_again(jsonb) FROM PUBLIC;
