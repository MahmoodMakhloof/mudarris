import { randomUUID } from 'node:crypto';
import { createTestDb, TestDb } from '../support/db';

const ALL_PRIVILEGES = ['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER', 'MAINTAIN'];
const CRUD = ['SELECT', 'INSERT', 'UPDATE', 'DELETE'];
/** Every table in public and exactly what mudarris_app may do on it. A new table must be added here on purpose. */
const APP_GRANTS: Record<string, string[]> = {
  schema_migrations: [],
  tenants: ['SELECT', 'INSERT', 'UPDATE'],
  staff_users: ['SELECT', 'INSERT', 'UPDATE'],
  memberships: CRUD,
  refresh_tokens: CRUD,
  students: CRUD,
  access_codes: CRUD,
  family_devices: CRUD,
  audit_log: ['SELECT', 'INSERT'],
  tenant_sync_state: ['SELECT', 'INSERT', 'UPDATE'],
  sync_changes: ['SELECT', 'INSERT', 'UPDATE'],
  sync_commands: ['SELECT', 'INSERT'],
  teacher_profiles: ['SELECT', 'INSERT', 'UPDATE'],
  teacher_links: CRUD,
  groups: ['SELECT', 'INSERT', 'UPDATE'],
  lessons: CRUD,
  lesson_aliases: ['SELECT', 'INSERT', 'DELETE'],
  attendance: CRUD,
  homework: CRUD,
  // A class's log and its changes (0047): a row with nothing left to say is deleted.
  class_days: CRUD,
  // What a teacher spends (0048): his own notes, corrected and deleted freely.
  expenses: CRUD,
  pending_registrations: CRUD,
  // Phase 2b (money). payment_events is append-only: no UPDATE/DELETE, ever.
  billing_calendar: CRUD,
  invoices: ['SELECT', 'INSERT', 'UPDATE'],
  payment_events: ['SELECT', 'INSERT'],
  student_credits: ['SELECT', 'INSERT', 'UPDATE'],
  money_conflicts: ['SELECT', 'INSERT', 'UPDATE'],
  invoice_adjustments: ['SELECT', 'INSERT', 'UPDATE'],
  // Phase 2c (exams)
  question_bank: ['SELECT', 'INSERT', 'UPDATE'],
  exams: ['SELECT', 'INSERT', 'UPDATE'],
  exam_questions: CRUD,
  exam_results: ['SELECT', 'INSERT', 'UPDATE'],
  // Append-only ledgers: no UPDATE/DELETE, ever.
  exam_result_submissions: ['SELECT', 'INSERT'],
  essay_grade_events: ['SELECT', 'INSERT'],
  exam_lan_secrets: ['SELECT', 'INSERT', 'UPDATE'],
  // Phase 2d (notifications). notifications is append-only for the app: deletion only via the retention definer.
  notifications: ['SELECT', 'INSERT'],
  notification_deliveries: ['SELECT', 'INSERT', 'UPDATE'],
  staff_devices: CRUD,
  // Global like refresh_tokens (staff_users has no tenant), so not in NOT_SYNCED. Rows are voided via used_at.
  password_reset_tokens: CRUD,
  // Phase 6 (billing). plans and billing_settings are platform-wide: everyone reads them, writes need the platform context (0041). billing_events/onboarding_milestones/lifecycle_events are append-only.
  plans: ['SELECT', 'INSERT', 'UPDATE'],
  billing_settings: ['SELECT', 'UPDATE'],
  subscriptions: ['SELECT', 'INSERT', 'UPDATE'],
  billing_cards: ['SELECT', 'INSERT', 'UPDATE'],
  billing_payments: ['SELECT', 'INSERT', 'UPDATE'],
  billing_events: ['SELECT', 'INSERT'],
  referral_rewards: ['SELECT', 'INSERT', 'UPDATE'],
  family_invite_links: ['SELECT', 'INSERT', 'UPDATE'],
  onboarding_milestones: ['SELECT', 'INSERT'],
  lifecycle_events: ['SELECT', 'INSERT'],
  tenant_billing_summary: ['SELECT', 'INSERT', 'UPDATE'],
  // Phase 5: global like tenants (owner_tenant_id, not tenant_id: the old-slug lookup is cross-tenant
  // and unauthenticated, so no RLS and not in NOT_SYNCED). A re-hold is DELETE + INSERT, so no UPDATE.
  tenant_slug_history: ['SELECT', 'INSERT', 'DELETE'],
  // Phase 5: platform admins and their sessions, global (no tenant). Disabled/revoked, never deleted by the app.
  // UPDATE only on the columns in APP_COLUMN_GRANTS (0035), never table-wide.
  platform_admins: ['SELECT', 'INSERT'],
  platform_admin_sessions: ['SELECT', 'INSERT'],
  // The guardian's consent (0043). The texts and the records are append-only: what somebody agreed to is never edited.
  consent_texts: ['SELECT', 'INSERT'],
  consent_settings: ['SELECT', 'UPDATE'],
  guardian_consents: ['SELECT', 'INSERT'],
  // Who was erased, and which teacher waits to be (0044): ids only. DELETE is a teacher's request taken back (policy: only while it waits).
  erasures: ['SELECT', 'INSERT', 'DELETE'],
  // How to reach the people who run the platform (0045): one row, changed on /admin/contact.
  contact_settings: ['SELECT', 'UPDATE'],
};
/**
 * Column-level grants of mudarris_app (pg_attribute.attacl), as `table.column` -> privileges. Every column
 * privilege the app role holds must be listed here, and nothing else (table-level grants are APP_GRANTS).
 */
const APP_COLUMN_GRANTS: Record<string, string[]> = {
  // Phase 5 (0035): login only advances the TOTP step; status/password/secret change only as the owner.
  'platform_admins.totp_last_step': ['UPDATE'],
  // Refresh rotates the hash (keeping the previous one for reuse detection); logout/reuse revoke.
  'platform_admin_sessions.prev_token_hash': ['UPDATE'],
  'platform_admin_sessions.revoked_at': ['UPDATE'],
  'platform_admin_sessions.token_hash': ['UPDATE'],
  // The retention job says that the files are gone too (0044).
  'erasures.files_erased_at': ['UPDATE'],
};
/** Tenant tables deliberately outside the change feed. Every other tenant table must be synced. */
const NOT_SYNCED = ['memberships', 'access_codes', 'family_devices', 'audit_log', 'tenant_sync_state', 'sync_changes', 'sync_commands', 'lesson_aliases',
  // Question snapshots (with answer keys) never travel in the general feed: served only as signed, content-addressed files.
  'exam_questions',
  // Append-only result ledgers: the exam_results row carries the derived winner (devices never need the history).
  'exam_result_submissions', 'essay_grade_events',
  // Per-tenant LAN exam HMAC secret: served only by GET /exams/lan-secret (run_exams), never to the feed.
  'exam_lan_secrets',
  // Notification outbox, push deliveries and staff push devices: served by their own routes and the push worker.
  'notifications', 'notification_deliveries', 'staff_devices',
  // Billing: served by billing routes / jobs only. tenant_billing_summary is the one synced billing table.
  'subscriptions', 'billing_cards', 'billing_payments', 'billing_events', 'family_invite_links', 'onboarding_milestones', 'lifecycle_events',
  // Who agreed to what, and when: read by its own routes, never kept on a phone.
  'guardian_consents'];

/** Definer functions the API must not be able to call: they erase a whole teacher (0044) and run on the server only. */
const OWNER_ONLY = ['erase_tenant', 'erase_again'];

describe('migrations', () => {
  let db: TestDb;

  beforeAll(async () => {
    db = await createTestDb();
  }, 120_000);
  afterAll(async () => {
    await db?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await db.truncate();
  });

  it('creates mudarris_app as a non-superuser that cannot bypass RLS', async () => {
    const { rows } = await db.owner.query(
      "select rolbypassrls, rolsuper from pg_roles where rolname = 'mudarris_app'",
    );
    expect(rows).toEqual([{ rolbypassrls: false, rolsuper: false }]);
  });

  it('every public table with a tenant_id column forces RLS and has a tenant policy', async () => {
    const { rows } = await db.owner.query(`
      select c.relname, c.relrowsecurity, c.relforcerowsecurity,
             exists (
               select 1 from pg_policies p
               where p.schemaname = 'public' and p.tablename = c.relname
                 and (coalesce(p.qual, '') || coalesce(p.with_check, '')) like '%app.tenant_id%'
             ) as has_tenant_policy
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped
      where n.nspname = 'public' and c.relkind in ('r', 'p')
      order by c.relname`);
    expect(rows.length).toBeGreaterThanOrEqual(5);
    for (const r of rows) {
      const got = { table: r.relname, rls: r.relrowsecurity, force: r.relforcerowsecurity, policy: r.has_tenant_policy };
      expect(got).toEqual({ table: r.relname, rls: true, force: true, policy: true });
    }
  });

  it('every FK between two tenant-scoped tables includes tenant_id on both sides', async () => {
    const { rows } = await db.owner.query(`
      select con.conname,
             exists (select 1 from unnest(con.conkey) k
                     join pg_attribute a on a.attrelid = con.conrelid and a.attnum = k where a.attname = 'tenant_id') as child_has,
             exists (select 1 from unnest(con.confkey) k
                     join pg_attribute a on a.attrelid = con.confrelid and a.attnum = k where a.attname = 'tenant_id') as parent_has
      from pg_constraint con
      join pg_namespace n on n.oid = con.connamespace
      where con.contype = 'f' and n.nspname = 'public'
        and exists (select 1 from pg_attribute a where a.attrelid = con.conrelid and a.attname = 'tenant_id' and not a.attisdropped)
        and exists (select 1 from pg_attribute a where a.attrelid = con.confrelid and a.attname = 'tenant_id' and not a.attisdropped)
      order by con.conname`);
    expect(rows.length).toBeGreaterThanOrEqual(2);
    for (const r of rows) {
      expect({ fk: r.conname, child: r.child_has, parent: r.parent_has }).toEqual({ fk: r.conname, child: true, parent: true });
    }
  });

  it('every tenant table outside NOT_SYNCED has the sync_change_feed trigger', async () => {
    const { rows } = await db.owner.query(
      `select c.relname,
              exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'sync_change_feed' and not t.tgisinternal) as has_feed
       from pg_class c
       join pg_namespace n on n.oid = c.relnamespace
       join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped
       where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relname <> all($1::text[])
       order by c.relname`,
      [NOT_SYNCED],
    );
    expect(rows.map((r) => r.relname)).toContain('students');
    for (const r of rows) expect({ table: r.relname, feed: r.has_feed }).toEqual({ table: r.relname, feed: true });
  });

  it('every table with the feed trigger also has the id-immutability guard on the same id column', async () => {
    const { rows } = await db.owner.query(
      `select c.relname,
              (select encode(t.tgargs, 'escape') from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'sync_change_feed') as feed_args,
              (select encode(t.tgargs, 'escape') from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'sync_forbid_id_change') as guard_args
       from pg_class c
       where exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'sync_change_feed' and not t.tgisinternal)
       order by c.relname`,
    );
    expect(rows.map((r) => r.relname)).toContain('students');
    for (const r of rows) expect({ table: r.relname, guard: r.guard_args }).toEqual({ table: r.relname, guard: r.feed_args });
  });

  it('the app role cannot change a synced row id or tenant_id (23514); other updates still work', async () => {
    const [t, id] = [randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 's', 'c1')", [id, t]);
    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [t]);
      await client.query('savepoint s');
      await expect(client.query('update students set id = $1 where id = $2', [randomUUID(), id])).rejects.toMatchObject({ code: '23514' });
      await client.query('rollback to savepoint s');
      await expect(client.query("update students set name = 'renamed' where id = $1", [id])).resolves.toMatchObject({ rowCount: 1 });
      await client.query('commit');
    } finally {
      client.release();
    }
    await expect(db.owner.query('update teacher_links set tenant_id = tenant_id')).resolves.toBeDefined();
    expect((await db.owner.query('select name from students where id = $1', [id])).rows).toEqual([{ name: 'renamed' }]);
  });

  it('one attendance mark finds a student\'s phones by index, not by reading every family phone (0040)', async () => {
    const { rows } = await db.owner.query("select indexdef from pg_indexes where indexname = 'family_devices_access_code_idx'");
    expect(rows[0]?.indexdef).toMatch(/ON public\.family_devices USING btree \(tenant_id, access_code_id\)/);
  });

  it('mudarris_app table privileges match the allow-list exactly', async () => {
    const { rows } = await db.owner.query(
      `select c.relname, array(select p from unnest($1::text[]) p where has_table_privilege('mudarris_app', c.oid, p)) as privs
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')
       order by c.relname`,
      [ALL_PRIVILEGES],
    );
    const actual = Object.fromEntries(rows.map((r) => [r.relname, [...r.privs].sort()]));
    const expected = Object.fromEntries(Object.entries(APP_GRANTS).map(([t, p]) => [t, [...p].sort()]));
    expect(actual).toEqual(expected);
  });

  it('mudarris_app column privileges match APP_COLUMN_GRANTS exactly', async () => {
    const { rows } = await db.owner.query(
      `select c.relname || '.' || a.attname as col, array_agg(distinct x.privilege_type order by x.privilege_type) as privs
       from pg_attribute a
       join pg_class c on c.oid = a.attrelid
       join pg_namespace n on n.oid = c.relnamespace
       cross join lateral aclexplode(a.attacl) x
       where n.nspname = 'public' and a.attacl is not null and x.grantee = 'mudarris_app'::regrole
       group by 1 order by 1`,
    );
    const actual = Object.fromEntries(rows.map((r) => [r.col, [...r.privs].sort()]));
    const expected = Object.fromEntries(Object.entries(APP_COLUMN_GRANTS).map(([c, p]) => [c, [...p].sort()]));
    expect(actual).toEqual(expected);
  });

  it('every SECURITY DEFINER function pins search_path, is not executable by PUBLIC, and is executable by mudarris_app unless it is the owner\'s alone', async () => {
    const { rows } = await db.owner.query(
      `select p.proname,
              coalesce(p.proconfig, '{}') as config,
              has_function_privilege('mudarris_app', p.oid, 'EXECUTE') as app_exec,
              exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                      where a.grantee = 0 and a.privilege_type = 'EXECUTE') as public_exec
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.prosecdef
       order by p.proname`,
    );
    expect(rows.map((r) => r.proname)).toEqual(
      expect.arrayContaining([
        'admin_list_tenants', 'admin_platform_stats', 'admin_tenant_detail',
        'claim_notification_deliveries', 'prune_notifications', 'prune_push_token', 'prune_sync_commands', 'redeem_lookup',
      ]),
    );
    for (const r of rows) {
      expect({ fn: r.proname, config: r.config, app: r.app_exec, pub: r.public_exec }).toEqual({
        fn: r.proname,
        config: ['search_path=public, pg_temp'],
        app: !OWNER_ONLY.includes(r.proname),
        pub: false,
      });
    }
  });

  it('retention: owner-only policies exist, the app role has no DELETE policy path, and the prune functions are owner-owned definers', async () => {
    const { rows } = await db.owner.query(
      `select tablename, policyname, cmd, roles::text as roles from pg_policies
       where policyname in ('retention_owner_select', 'retention_owner_delete') order by tablename, policyname`,
    );
    expect(rows.map((r) => `${r.tablename}.${r.policyname}.${r.cmd}`)).toEqual([
      'notifications.retention_owner_delete.DELETE',
      'sync_commands.retention_owner_delete.DELETE',
      'sync_commands.retention_owner_select.SELECT',
    ]);
    for (const r of rows) expect(r.roles).not.toContain('mudarris_app');
    const fns = await db.owner.query("select proname from pg_proc where prosecdef and proname in ('prune_sync_commands', 'prune_notifications') order by proname");
    expect(fns.rows.map((r) => r.proname)).toEqual(['prune_notifications', 'prune_sync_commands']);
  });

  it('platform admin reads: owner-only select policies, never for mudarris_app; the audit (tenant_id, at) index exists', async () => {
    const { rows } = await db.owner.query(
      `select tablename, cmd, roles::text as roles from pg_policies where policyname = 'admin_owner_select' order by tablename`,
    );
    expect(rows.map((r) => r.tablename)).toEqual([
      'audit_log', 'groups', 'onboarding_milestones', 'pending_registrations', 'students', 'sync_commands', 'teacher_profiles',
    ]);
    expect(new Set(rows.map((r) => r.cmd))).toEqual(new Set(['SELECT']));
    for (const r of rows) expect(r.roles).not.toContain('mudarris_app');
    const idx = await db.owner.query(`select indexdef from pg_indexes where indexname = 'audit_log_tenant_created_idx'`);
    expect(idx.rows[0]?.indexdef).toMatch(/\(tenant_id, at DESC\)/);
  });

  it('a big table has the tenant rule alone: a second rule is joined by OR, and then a query that leaves the tenant to it reads every teacher', async () => {
    const { rows } = await db.owner.query<{ tablename: string }>(
      `select tablename from pg_policies where cmd in ('SELECT', 'ALL') and 'public' = any (roles)
       group by tablename having count(*) > 1 or bool_or(qual like '% OR %') order by tablename`,
    );
    // The billing tables hold a few rows a teacher; audit_log and memberships are always asked for one tenant by name.
    expect(rows.map((r) => r.tablename)).toEqual([
      'audit_log', 'billing_cards', 'billing_events', 'billing_payments', 'erasures', 'family_invite_links', 'lifecycle_events', 'memberships',
      'onboarding_milestones', 'referral_rewards', 'subscriptions', 'tenant_billing_summary',
    ]);
  });

  it('notifications is append-only for the app role: UPDATE and DELETE fail with 42501', async () => {
    const [t, n] = [randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [t]);
      await client.query(
        "insert into notifications(id, tenant_id, recipient, permission, kind, title, body, dedupe_key) values ($1, $2, 'staff', 'view_students', 'pending_registration', 't', 'b', 'k')",
        [n, t],
      );
      await client.query('savepoint s');
      await expect(client.query("update notifications set title = 'x'")).rejects.toMatchObject({ code: '42501' });
      await client.query('rollback to savepoint s');
      await expect(client.query('delete from notifications')).rejects.toMatchObject({ code: '42501' });
      await client.query('rollback to savepoint s');
      expect((await client.query('select title from notifications')).rows).toEqual([{ title: 't' }]);
      await client.query('commit');
    } finally {
      client.release();
    }
  });

  it('payment_events is append-only for the app role: UPDATE and DELETE fail with 42501', async () => {
    const [t, s, u, e] = [randomUUID(), randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1,'p@x.com','h','U')", [u]);
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 's', 'c1')", [s, t]);
    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [t]);
      await client.query(
        `insert into payment_events(id, tenant_id, student_id, kind, amount, client_ts, effective_ts, actor_id)
         values ($1, $2, $3, 'refund', 10, now(), now(), $4)`,
        [e, t, s, u],
      );
      await client.query('savepoint s');
      await expect(client.query('update payment_events set amount = 1')).rejects.toMatchObject({ code: '42501' });
      await client.query('rollback to savepoint s');
      await expect(client.query('delete from payment_events')).rejects.toMatchObject({ code: '42501' });
      await client.query('rollback to savepoint s');
      expect((await client.query('select amount from payment_events')).rows).toEqual([{ amount: '10.00' }]);
      await client.query('commit');
    } finally {
      client.release();
    }
  });

  it('exam_result_submissions and essay_grade_events are append-only for the app role: UPDATE and DELETE fail with 42501', async () => {
    const [t, s, u, g, e, sub, ev] = [randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID()];
    const r = randomUUID();
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1,'p@x.com','h','U')", [u]);
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 's', 'c1')", [s, t]);
    await db.owner.query("insert into groups(id, tenant_id, name, subject, stage, grade_year) values ($1, $2, 'G', 'Math', 'secondary', '1st_secondary')", [g, t]);
    await db.owner.query("insert into exams(id, tenant_id, group_id, kind, title, subject, exam_date, duration_minutes) values ($1,$2,$3,'online','E','Math','2026-12-10',30)", [e, t, g]);
    await db.owner.query('insert into exam_results(id, tenant_id, exam_id, student_id) values ($1,$2,$3,$4)', [r, t, e, s]);
    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [t]);
      await client.query(
        `insert into exam_result_submissions(id, tenant_id, result_id, source, attempt, revision, status, payload, payload_hash, client_ts, actor_id, exam_status_at_receipt)
         values ($1, $2, $3, 'online', 0, 1, 'submitted', '{}', $4, now(), $5, 'running')`,
        [sub, t, r, 'a'.repeat(64), u],
      );
      await client.query(
        `insert into essay_grade_events(id, tenant_id, result_id, question_id, marks, client_ts, effective_ts, actor_id)
         values ($1, $2, $3, $4, 2, now(), now(), $5)`,
        [ev, t, r, randomUUID(), u],
      );
      await client.query('savepoint s');
      for (const q of [
        "update exam_result_submissions set status = 'blocked'",
        'delete from exam_result_submissions',
        'update essay_grade_events set marks = 5',
        'delete from essay_grade_events',
      ]) {
        await expect(client.query(q)).rejects.toMatchObject({ code: '42501' });
        await client.query('rollback to savepoint s');
      }
      // R12: exam_status_at_receipt is an exam status.
      await expect(
        client.query(
          `insert into exam_result_submissions(id, tenant_id, result_id, source, attempt, revision, status, payload, payload_hash, client_ts, actor_id, exam_status_at_receipt)
           values ($1, $2, $3, 'online', 0, 2, 'submitted', '{}', $4, now(), $5, 'started')`,
          [randomUUID(), t, r, 'b'.repeat(64), u],
        ),
      ).rejects.toMatchObject({ code: '23514' });
      await client.query('rollback to savepoint s');
      expect((await client.query('select status from exam_result_submissions')).rows).toEqual([{ status: 'submitted' }]);
      expect((await client.query('select marks from essay_grade_events')).rows).toEqual([{ marks: '2.00' }]);
      await client.query('commit');
    } finally {
      client.release();
    }
  });

  it('exam_results: family_visible requires family_visible_at', async () => {
    const [t, s, g, e] = [randomUUID(), randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1, $2)', [t, 'T']);
    await db.owner.query("insert into students(id, tenant_id, name, card_code) values ($1, $2, 's', 'c1')", [s, t]);
    await db.owner.query("insert into groups(id, tenant_id, name, subject, stage, grade_year) values ($1, $2, 'G', 'Math', 'secondary', '1st_secondary')", [g, t]);
    await db.owner.query("insert into exams(id, tenant_id, group_id, kind, title, subject, exam_date, duration_minutes) values ($1,$2,$3,'online','E','Math','2026-12-10',30)", [e, t, g]);
    await expect(
      db.owner.query('insert into exam_results(id, tenant_id, exam_id, student_id, family_visible) values ($1,$2,$3,$4,true)', [randomUUID(), t, e, s]),
    ).rejects.toMatchObject({ code: '23514' });
  });

  it('isolates tenants for the app role', async () => {
    const [a, b] = [randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
    await db.owner.query(
      "insert into students(id, tenant_id, name, card_code) values ($1,$2,'sa','c1'),($3,$4,'sb','c1')",
      [randomUUID(), a, randomUUID(), b],
    );

    // no tenant context -> sees nothing
    expect((await db.app.query('select * from students')).rows).toHaveLength(0);

    const client = await db.app.connect();
    try {
      await client.query('begin');
      await client.query("select set_config('app.tenant_id', $1, true)", [a]);
      const seen = await client.query('select name from students');
      expect(seen.rows).toEqual([{ name: 'sa' }]);
      await expect(
        client.query("insert into students(id, tenant_id, name, card_code) values ($1,$2,'x','c2')", [
          randomUUID(),
          b,
        ]),
      ).rejects.toThrow(/row-level security/);
      await client.query('rollback');
    } finally {
      client.release();
    }
  });

  it('question_bank: a tenant-B lesson_id is refused (23503); a lesson delete nulls lesson_id and keeps tenant_id', async () => {
    const [a, b, lessonB, lessonA, q] = [randomUUID(), randomUUID(), randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
    await db.owner.query("insert into lessons(id, tenant_id, subject, stage, name) values ($1,$2,'Math','secondary','L'),($3,$4,'Math','secondary','L')", [lessonB, b, lessonA, a]);
    const ins = (id: string, lesson: string) =>
      db.owner.query("insert into question_bank(id, tenant_id, subject, stage, type, text, lesson_id) values ($1,$2,'Math','secondary','essay','q',$3)", [id, a, lesson]);
    await expect(ins(randomUUID(), lessonB)).rejects.toMatchObject({ code: '23503' });
    await ins(q, lessonA);
    await db.owner.query('delete from lessons where id = $1', [lessonA]);
    expect((await db.owner.query('select tenant_id, lesson_id from question_bank where id = $1', [q])).rows).toEqual([{ tenant_id: a, lesson_id: null }]);
  });

  it('exam_questions has no change-feed trigger (answer keys never reach sync_changes)', async () => {
    const { rows } = await db.owner.query(
      `select t.tgname from pg_trigger t join pg_proc p on p.oid = t.tgfoid
       where t.tgrelid = 'public.exam_questions'::regclass and not t.tgisinternal and p.proname = 'record_sync_change'`,
    );
    expect(rows).toEqual([]);
    const exams = await db.owner.query(
      `select count(*)::int as n from pg_trigger t join pg_proc p on p.oid = t.tgfoid
       where t.tgrelid = 'public.exams'::regclass and p.proname = 'record_sync_change'`,
    );
    expect(exams.rows).toEqual([{ n: 1 }]);
  });

  it('memberships: one tenant per user, status limited to active/disabled', async () => {
    const [a, b, u] = [randomUUID(), randomUUID(), randomUUID()];
    await db.owner.query('insert into tenants(id, display_name) values ($1,$2),($3,$4)', [a, 'A', b, 'B']);
    await db.owner.query("insert into staff_users(id, email, password_hash, display_name) values ($1,'u@x.com','h','U')", [u]);
    await db.owner.query("insert into memberships(id, tenant_id, user_id, role) values ($1,$2,$3,'owner')", [randomUUID(), a, u]);
    await expect(
      db.owner.query("insert into memberships(id, tenant_id, user_id, role) values ($1,$2,$3,'cashier')", [randomUUID(), b, u]),
    ).rejects.toThrow(/memberships_user_id_key/);
    await expect(db.owner.query("update memberships set status = 'banned' where user_id = $1", [u])).rejects.toThrow(
      /memberships_status_check/,
    );
  });

  it('lets audit_log take tenant-less inserts but never reads them back', async () => {
    await db.app.query(
      "insert into audit_log(id, actor_type, action, entity) values ($1,'anonymous','login.failed','user')",
      [randomUUID()],
    );
    expect((await db.app.query('select * from audit_log')).rows).toHaveLength(0);
    expect((await db.owner.query('select * from audit_log')).rows).toHaveLength(1);
  });
});
