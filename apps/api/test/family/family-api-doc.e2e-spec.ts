import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import request from 'supertest';
import { PATH_METADATA, METHOD_METADATA } from '@nestjs/common/constants';
import { INestApplication, RequestMethod } from '@nestjs/common';
import { CLOCK } from '../../src/common/clock';
import {
  FAMILY_EXAMS_SOURCE,
  type FamilyExamResultSummary,
  type FamilyExamsSource,
} from '../../src/family/exams.source';
import { FamilyConsentController } from '../../src/family/family-consent.controller';
import { FamilyController } from '../../src/family/family.controller';
import { FamilyExamLanController } from '../../src/family/family-exam-lan.controller';
import { FamilyNotificationsController } from '../../src/family/family-notifications.controller';
import { AMOUNT_KEYS } from '../../src/family/views/money.student';
import { copy } from '../../src/notifications/copy';
import { NotificationService } from '../../src/notifications/notification.service';
import { sessionRowId } from '../../src/sessions/session-ids';
import { SyncWriter } from '../../src/sync/sync-writer';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { deepKeys, familyGet, familyToken } from '../support/family';
import { seedBillableStudent } from '../support/money';
import { cmd, postCommands, signupTeacher } from '../support/sync';

const DOC = join(__dirname, '../../../../docs/FAMILY_API.md');
const OPTIONAL = '<optional>';
const EXAM_ID = '11111111-1111-4111-8111-111111111111';

const exam: FamilyExamResultSummary = {
  examId: EXAM_ID,
  title: 'Algebra quiz',
  subject: 'math',
  examDate: '2026-12-01',
  status: 'graded',
  score: '17.00',
  totalMarks: '20.00',
  percent: 85,
  submittedAt: '2026-12-01T10:30:00.000Z',
};
const examsSource: FamilyExamsSource = {
  list: () => Promise.resolve([exam]),
  detail: (_t, _f, id) =>
    Promise.resolve(
      id === EXAM_ID
        ? {
            ...exam,
            answers: [
              {
                questionId: '22222222-2222-4222-8222-222222222222',
                number: 1,
                kind: 'mcq',
                answered: true,
                correct: true,
                marks: '2.00',
                maxMarks: '2.00',
                note: null,
              },
            ],
            gradedPaperUrls: [],
          }
        : null,
    ),
  latest: () => Promise.resolve(exam),
};

/** `a.b`, `a[]`, `a[].b`: every key path of a JSON value; an array adds `path[]` and the union of its elements. */
function keyPaths(v: unknown, prefix = '', out = new Set<string>()): Set<string> {
  if (Array.isArray(v)) {
    out.add(`${prefix}[]`);
    for (const e of v) keyPaths(e, `${prefix}[]`, out);
  } else if (v && typeof v === 'object') {
    for (const [k, x] of Object.entries(v)) {
      const p = prefix ? `${prefix}.${k}` : k;
      out.add(p);
      keyPaths(x, p, out);
    }
  }
  return out;
}

/** Paths whose documented value is the string "<optional>" (allowed to be missing live). */
function optionalPaths(v: unknown, prefix = '', out = new Set<string>()): Set<string> {
  if (Array.isArray(v)) for (const e of v) optionalPaths(e, `${prefix}[]`, out);
  else if (v && typeof v === 'object')
    for (const [k, x] of Object.entries(v)) {
      const p = prefix ? `${prefix}.${k}` : k;
      if (x === OPTIONAL) out.add(p);
      optionalPaths(x, p, out);
    }
  return out;
}

interface Section {
  heading: string;
  scope: string;
  /** Key paths from the section's `Nullable:` line, or undefined when the line is missing. */
  nullable: string[] | undefined;
  blocks: Record<'parent' | 'student', unknown | undefined>;
}

/** `Nullable: \`a\`, \`b[].c\` (note)` → ['a', 'b[].c']; `Nullable: none` → []; no line → undefined. */
function parseNullable(section: string): string[] | undefined {
  const line = /^Nullable: (.*)$/m.exec(section)?.[1];
  if (line === undefined) return undefined;
  return [...line.replace(/\([^)]*\)/g, '').matchAll(/`([^`]+)`/g)].map((m) => m[1]);
}

/** Every value found at a key path (`a.b[].c`), arrays flattened; missing branches contribute nothing. */
function valuesAt(v: unknown, path: string): unknown[] {
  let cur: unknown[] = [v];
  for (const tok of path.match(/\[\]|[^.[\]]+/g) ?? []) {
    cur =
      tok === '[]'
        ? cur.flatMap((x) => (Array.isArray(x) ? x : []))
        : cur.flatMap((x) => (x && typeof x === 'object' && !Array.isArray(x) && tok in x ? [(x as Record<string, unknown>)[tok]] : []));
  }
  return cur;
}

function parseDoc(text: string): Section[] {
  return text
    .split(/^(?=## )/m)
    .filter((s) => /^## (GET|POST|PUT|DELETE) \/family\//.test(s))
    .map((s) => {
      const blocks: Section['blocks'] = { parent: undefined, student: undefined };
      for (const m of s.matchAll(/Response \((parent|student)\):\s*\n```json\n([\s\S]*?)\n```/g))
        blocks[m[1] as 'parent' | 'student'] = JSON.parse(m[2]);
      return {
        heading: s.split('\n')[0].slice(3).trim(),
        scope: /^Scope: (parent|student|both)\s*$/m.exec(s)?.[1] ?? '',
        nullable: parseNullable(s),
        blocks,
      };
    });
}

describe('docs/FAMILY_API.md matches the live family responses', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let doc: string;
  const nowMs = Date.parse('2026-12-10T10:00:00Z');

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, {
      overrides: [
        { token: CLOCK, value: () => nowMs },
        { token: FAMILY_EXAMS_SOURCE, value: examsSource },
      ],
    }));
    doc = readFileSync(DOC, 'utf8');
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  const one = async (token: string, c: ReturnType<typeof cmd>) => {
    expect((await postCommands(app, token, [c])).body.results[0]).toMatchObject({ status: 'applied' });
  };

  /** One rich student: group with schedules, links, invoices, a refund, credit, all attendance and homework statuses. */
  let fixtureP: ReturnType<typeof buildFixture> | undefined;
  const fixture = () => (fixtureP ??= buildFixture());
  async function buildFixture() {
    // Guardians are asked for their consent, so its answer has something in it.
    await tdb.owner.query('update consent_settings set asked = true');
    const t = await signupTeacher(app, 'doc@mail.com');
    const A = await seedBillableStudent(app, t.accessToken, { price: '300.00', joinDate: '2025-01-01' });
    await tdb.owner.query(`update groups set schedule = $1::jsonb where id = $2`, [
      JSON.stringify([
        { day: 'saturday', time: '16:00', durationMinutes: 90, location: 'Hall A' },
        { day: 'monday', time: '16:00', durationMinutes: 90 },
      ]),
      A.groupId,
    ]);
    await one(t.accessToken, cmd('profile.patch', { fields: { graceDays: 5, payWallet: '01012345678', payInstapay: 'ahmed' } }));
    await one(t.accessToken, cmd('teacher_link.set', { platform: 'whatsapp', url: 'https://wa.me/201000000000' }));
    // November paid over, some of it handed back; what is left goes to December by itself.
    await one(t.accessToken, cmd('invoice.create', { studentId: A.studentId, month: '2026-11' }));
    await one(
      t.accessToken,
      cmd('payment.record', { studentId: A.studentId, month: '2026-11', amount: '370.00', method: 'cash' }),
    );
    await one(t.accessToken, cmd('credit.refund', { studentId: A.studentId, amount: '20.00', note: 'x' }));
    await one(t.accessToken, cmd('invoice.create', { studentId: A.studentId, month: '2026-12' }));
    await one(t.accessToken, cmd('invoice.add_extra', { studentId: A.studentId, month: '2026-12', title: 'Chapter 1 booklet', amount: '60.00' }));
    await one(
      t.accessToken,
      cmd('payment.record', { studentId: A.studentId, month: '2026-12', amount: '100.00', method: 'instapay' }),
    );
    const rows: [string, string, string][] = [
      ['attendance', '2026-12-02', 'present'],
      ['attendance', '2026-12-03', 'absent'],
      ['attendance', '2026-12-04', 'late'],
      ['homework', '2026-12-02', 'done'],
      ['homework', '2026-12-03', 'not_done'],
      ['homework', '2026-12-04', 'late'],
      ['homework', '2026-12-05', 'not_submitted'],
    ];
    for (const [table, date, status] of rows) {
      await tdb.owner.query(
        `insert into ${table} (id, tenant_id, student_id, group_id, date, status, marked_by, notes) values ($1,$2,$3,$4,$5,$6,$7,'Good work')`,
        [randomUUID(), t.tenantId, A.studentId, A.groupId, date, status, t.userId],
      );
    }
    await tdb.owner.query(
      `insert into class_days (id, tenant_id, group_id, date, topic, homework, plan, new_date, new_time, plan_note, updated_by)
       values ($1,$2,$3,'2026-12-05','Quadratic equations','Page 40, 1 to 10',null,null,null,null,$5),
              ($4,$2,$3,'2026-12-12',null,null,'moved','2026-12-13','18:30','The hall is closed on Saturday',$5)`,
      [randomUUID(), t.tenantId, A.groupId, randomUUID(), t.userId],
    );
    // A notification both scopes see (attendance at the fixture CLOCK day), so the student notifications example is live.
    // Enqueued directly with the attendance hook's exact shape: an attendance.mark command cannot be used here, because
    // the command checks the date against the DB clock (real today + 1) while the hook's backfill rule uses the fixture
    // CLOCK (2026-12-10 - 2), and no date satisfies both on a real day before 2026-12-07.
    const writer = app.get(SyncWriter);
    const notifications = app.get(NotificationService);
    await writer.run(t.tenantId, async (trx) => {
      const voice = await notifications.voice(trx);
      const date = '2026-12-10';
      await notifications.enqueue(
        trx,
        t.tenantId,
        {
          recipient: 'family',
          kind: 'attendance_present',
          studentId: A.studentId,
          audience: 'both',
          rendered: copy.attendance(voice, { student: 'Student', date, status: 'present' }),
          data: { studentId: A.studentId, groupId: A.groupId, date },
          dedupeKey: `attendance|${sessionRowId('attendance', A.studentId, A.groupId, date)}|present`,
        },
        new Date(nowMs),
        voice,
      );
    });
    return {
      parent: await familyToken(app, t.accessToken, A.studentId, 'parent'),
      student: await familyToken(app, t.accessToken, A.studentId, 'student'),
    };
  }

  const livePath = (heading: string) => heading.replace(/^GET /, '').replace(':examId', EXAM_ID);

  it('headings equal every routed method of the family controllers plus POST /family/redeem', () => {
    const routed = [FamilyController, FamilyNotificationsController, FamilyExamLanController, FamilyConsentController].flatMap((ctrl) => {
      const proto = ctrl.prototype as unknown as Record<string, unknown>;
      return Object.getOwnPropertyNames(proto)
        .filter((n) => n !== 'constructor' && Reflect.getMetadata(METHOD_METADATA, proto[n] as object) !== undefined)
        .map((n) => {
          const method = RequestMethod[Reflect.getMetadata(METHOD_METADATA, proto[n] as object) as RequestMethod];
          return `${method} /family/${Reflect.getMetadata(PATH_METADATA, proto[n] as object)}`;
        });
    });
    expect(routed).toEqual(expect.arrayContaining(['PUT /family/push-token', 'POST /family/notifications/seen', 'GET /family/notifications']));
    const documented = parseDoc(doc).map((s) => s.heading);
    expect([...documented].sort()).toEqual([...routed, 'POST /family/redeem'].sort());
  });

  it('every documented route declares a scope line', () => {
    for (const s of parseDoc(doc)) expect(`${s.heading} -> ${s.scope}`).toMatch(/-> (parent|student|both)$/);
  });

  it('no documented student response contains an amount key', () => {
    for (const s of parseDoc(doc)) {
      if (s.blocks.student === undefined) continue;
      expect(deepKeys(s.blocks.student).filter((k) => (AMOUNT_KEYS as readonly string[]).includes(k))).toEqual([]);
    }
  });

  it('every section has a Nullable line whose paths exist in its example', () => {
    for (const s of parseDoc(doc)) {
      expect({ heading: s.heading, hasLine: s.nullable !== undefined }).toEqual({ heading: s.heading, hasLine: true });
      const documented = new Set([...keyPaths(s.blocks.parent), ...keyPaths(s.blocks.student)]);
      expect({ heading: s.heading, unknown: (s.nullable ?? []).filter((p) => !documented.has(p)) }).toEqual({ heading: s.heading, unknown: [] });
    }
  });

  it('live responses: documented keys not listed as Nullable are never null; listed ones really occur or are legal', async () => {
    const f = await fixture();
    for (const s of parseDoc(doc).filter((x) => x.heading.startsWith('GET '))) {
      for (const scope of ['parent', 'student'] as const) {
        if (s.scope === 'parent' && scope === 'student') continue;
        const live = await familyGet(app, f[scope], livePath(s.heading));
        expect(live.status).toBe(200);
        const example = s.blocks[scope] ?? s.blocks.parent;
        const nullable = new Set(s.nullable);
        const optional = optionalPaths(example);
        const nulls = [...keyPaths(example)]
          .filter((p) => !nullable.has(p) && !optional.has(p) && !p.endsWith('[]'))
          .filter((p) => valuesAt(live.body, p).some((x) => x === null));
        expect({ route: s.heading, scope, nulls }).toEqual({ route: s.heading, scope, nulls: [] });
      }
    }
  });

  it('subscription.month is null exactly when the state is none', async () => {
    const t = await signupTeacher(app, 'sub@mail.com');
    const sid = randomUUID();
    await one(t.accessToken, cmd('student.create', { id: sid, cardCode: 'SXXB2345', name: 'Sub' }));
    const tok = await familyToken(app, t.accessToken, sid, 'student');
    const home = (await familyGet(app, tok, '/family/home')).body;
    expect(home.subscription).toEqual({ state: 'none', month: null });
  });

  it('POST /family/redeem: live key paths equal the documented example; bad deviceName is 400', async () => {
    const s = parseDoc(doc).find((x) => x.heading === 'POST /family/redeem')!;
    const t = await signupTeacher(app, 'redeem@mail.com');
    const sid = randomUUID();
    await one(t.accessToken, cmd('student.create', { id: sid, cardCode: 'REDM2345', name: 'Red' }));
    const rot = await request(app.getHttpServer()).post(`/students/${sid}/access-codes/parent/rotate`).set({ Authorization: `Bearer ${t.accessToken}` });
    expect(rot.status).toBe(201);
    const r = await request(app.getHttpServer()).post('/family/redeem').send({ code: rot.body.code, deviceName: 'Phone' });
    expect(r.status).toBe(200);
    expect([...keyPaths(r.body)].sort()).toEqual([...keyPaths(s.blocks.parent)].sort());
    expect(typeof r.body.deviceToken).toBe('string');
    expect(r.body.deviceToken).toHaveLength(43);
    for (const deviceName of ['', '   ', 'x'.repeat(101), 5]) {
      const bad = await request(app.getHttpServer()).post('/family/redeem').send({ code: rot.body.code, deviceName });
      expect([deviceName, bad.status, bad.body.error?.code]).toEqual([deviceName, 400, 'validation_failed']);
    }
  });

  it('live key paths equal the documented example key paths for every route and scope', async () => {
    const f = await fixture();
    for (const s of parseDoc(doc).filter((x) => x.heading.startsWith('GET '))) {
      const path = livePath(s.heading);
      for (const scope of ['parent', 'student'] as const) {
        const live = await familyGet(app, f[scope], path);
        if (s.scope === 'parent' && scope === 'student') {
          expect(`${s.heading} ${live.status} ${live.body.error?.code}`).toBe(`${s.heading} 403 forbidden_scope`);
          continue;
        }
        expect(`${s.heading} ${scope} ${live.status}`).toBe(`${s.heading} ${scope} 200`);
        const example = s.blocks[scope] ?? s.blocks.parent;
        expect(example).toBeDefined();
        const optional = optionalPaths(example);
        const documented = [...keyPaths(example)];
        const actual = keyPaths(live.body);
        const missing = documented.filter((p) => !actual.has(p) && !optional.has(p));
        const undocumented = [...actual].filter((p) => !documented.includes(p));
        expect({ route: s.heading, scope, missing, undocumented }).toEqual({
          route: s.heading,
          scope,
          missing: [],
          undocumented: [],
        });
      }
    }
  });
});
