import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

describe('question bank', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const scope = { subject: 'Math', stage: 'secondary', gradeYear: '1st_secondary', term: 'term1' };
  const mcq = (over: object = {}) => ({
    id: randomUUID(), ...scope, type: 'mcq', text: '2+2?', optionCount: 4, options: ['3', '4', '5', '22'], correctOptions: [1, 3], difficulty: 'easy', ...over,
  });
  const bankFeed = async (token: string) =>
    (await request(app.getHttpServer()).get('/sync/changes?after=0').set(bearer(token))).body.changes.filter((c: { entity: string }) => c.entity === 'question_bank');

  it('creates an MCQ; the feed row carries the answer key and defaults', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const q = mcq();
    expect(await one(a.accessToken, 'question.create', q)).toMatchObject({ status: 'applied', entityId: q.id });
    const rows = await bankFeed(a.accessToken);
    expect(rows).toEqual([
      expect.objectContaining({
        id: q.id, op: 'upsert',
        data: expect.objectContaining({ type: 'mcq', correctOptions: [1, 3], optionCount: 4, options: ['3', '4', '5', '22'], defaultMarks: '1.00', timesUsed: 0, tags: [], deletedAt: null, optionsInImage: false, lessonId: null }),
      }),
    ]);
    const audit = await tdb.owner.query("select action from audit_log where entity_id = $1", [q.id]);
    expect(audit.rows).toEqual([{ action: 'question.created' }]);
    expect(await one(a.accessToken, 'question.create', q)).toMatchObject({ status: 'rejected', code: 'already_exists' });
  });

  it.each([
    ['correctOptions out of range', { correctOptions: [4] }],
    ['correctOptions duplicates', { correctOptions: [1, 1] }],
    ['options length != optionCount', { options: ['a', 'b', 'c'] }],
    ['optionCount 7', { optionCount: 7, options: ['1', '2', '3', '4', '5', '6', '7'] }],
    ['empty option without optionsInImage', { options: ['a', '', 'c', 'd'] }],
    ['no text and no image', { text: undefined }],
    ['mcq without correctOptions', { correctOptions: undefined }],
    ['bad marks', { defaultMarks: '0.001' }],
    ['zero marks', { defaultMarks: '0.00' }],
    ['21 tags', { tags: Array.from({ length: 21 }, (_, i) => `t${i}`) }],
  ])('mcq: %s -> validation_failed', async (_n, over) => {
    const a = await signupTeacher(app, 'a@mail.com');
    expect(await one(a.accessToken, 'question.create', mcq(over))).toMatchObject({ status: 'rejected', code: 'validation_failed' });
  });

  it('accepts empty option strings with optionsInImage, and options-less image MCQs', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const r1 = await one(a.accessToken, 'question.create', mcq({ optionsInImage: true, options: ['', '', '', ''], text: undefined, imageId: randomUUID() }));
    const r2 = await one(a.accessToken, 'question.create', mcq({ optionsInImage: true, options: undefined, text: undefined, imageId: randomUUID() }));
    expect(r1.status).toBe('applied');
    expect(r2.status).toBe('applied');
  });

  it('numeric and essay shapes', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const base = { ...scope, text: 'x?', difficulty: 'hard' };
    expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'numeric', acceptedAnswers: ['1/2', '0.5', '٠٫٥'] })).toMatchObject({ status: 'applied' });
    for (const bad of [['1e3'], [], Array.from({ length: 11 }, () => '1'), ['abc']]) {
      expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'numeric', acceptedAnswers: bad })).toMatchObject({ code: 'validation_failed' });
    }
    expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'numeric' })).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'essay' })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'essay', options: ['a', 'b'] })).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, 'question.create', { id: randomUUID(), ...base, type: 'essay', acceptedAnswers: ['1'] })).toMatchObject({ code: 'validation_failed' });
  });

  it('lessonId: tenant-B -> not_found, alias resolves to canonical', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const b = await signupTeacher(app, 'b@mail.com');
    const [lb, canonical, alias] = [randomUUID(), randomUUID(), randomUUID()];
    await one(b.accessToken, 'lesson.create', { id: lb, ...scope, name: 'Algebra' });
    expect(await one(a.accessToken, 'question.create', mcq({ lessonId: lb }))).toMatchObject({ status: 'rejected', code: 'not_found' });
    expect(await one(a.accessToken, 'question.create', mcq({ lessonId: randomUUID() }))).toMatchObject({ code: 'not_found' });
    await one(a.accessToken, 'lesson.create', { id: canonical, ...scope, name: 'Algebra' });
    await one(a.accessToken, 'lesson.create', { id: alias, ...scope, name: 'ALGEBRA' });
    const q = mcq({ lessonId: alias });
    expect(await one(a.accessToken, 'question.create', q)).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select lesson_id from question_bank where id = $1', [q.id])).rows).toEqual([{ lesson_id: canonical }]);
    // patch via alias too
    const q2 = mcq();
    await one(a.accessToken, 'question.create', q2);
    expect(await one(a.accessToken, 'question.patch', { id: q2.id, fields: { lessonId: alias } })).toMatchObject({ status: 'applied' });
    expect((await tdb.owner.query('select lesson_id from question_bank where id = $1', [q2.id])).rows).toEqual([{ lesson_id: canonical }]);
    expect(await one(a.accessToken, 'question.patch', { id: q2.id, fields: { lessonId: lb } })).toMatchObject({ code: 'not_found' });
  });

  it('patch re-validates the merged row and audits before/after', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const q = mcq();
    await one(a.accessToken, 'question.create', q);
    expect(await one(a.accessToken, 'question.patch', { id: q.id, fields: { type: 'numeric' } })).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, 'question.patch', { id: q.id, fields: { correctOptions: [9] } })).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, 'question.patch', { id: q.id, fields: {} })).toMatchObject({ code: 'validation_failed' });
    expect(await one(a.accessToken, 'question.patch', { id: randomUUID(), fields: { text: 'x' } })).toMatchObject({ code: 'not_found' });
    expect(
      await one(a.accessToken, 'question.patch', { id: q.id, fields: { type: 'numeric', acceptedAnswers: ['4'], optionCount: null, options: null, correctOptions: null } }),
    ).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'question.patch', { id: q.id, fields: { text: '3+3?', defaultMarks: '2.50' } })).toMatchObject({ status: 'applied' });
    const row = (await tdb.owner.query('select type, text, default_marks, correct_options from question_bank where id = $1', [q.id])).rows[0];
    expect(row).toEqual({ type: 'numeric', text: '3+3?', default_marks: '2.50', correct_options: null });
    const audit = await tdb.owner.query("select data from audit_log where action = 'question.patched' and entity_id = $1 order by at", [q.id]);
    expect(audit.rows).toHaveLength(2);
    expect(audit.rows[1].data.before.text).toBe('2+2?');
    expect(audit.rows[1].data.after.text).toBe('3+3?');
  });

  it('entity.delete question soft-deletes, is idempotent and audits', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const q = mcq();
    await one(a.accessToken, 'question.create', q);
    expect(await one(a.accessToken, 'entity.delete', { entity: 'question', id: q.id })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'entity.delete', { entity: 'question', id: q.id })).toMatchObject({ status: 'applied' });
    expect(await one(a.accessToken, 'entity.delete', { entity: 'question', id: randomUUID() })).toMatchObject({ code: 'not_found' });
    const [row] = (await tdb.owner.query('select deleted_at from question_bank where id = $1', [q.id])).rows;
    expect(row.deleted_at).not.toBeNull();
    expect((await tdb.owner.query("select 1 from audit_log where action = 'question.deleted'")).rows).toHaveLength(1);
    const feed = await bankFeed(a.accessToken);
    expect(feed[feed.length - 1].data.deletedAt).not.toBeNull();
  });

  it('patching a soft-deleted question is rejected entity_deleted', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const q = mcq();
    await one(a.accessToken, 'question.create', q);
    await one(a.accessToken, 'entity.delete', { entity: 'question', id: q.id });
    expect(await one(a.accessToken, 'question.patch', { id: q.id, fields: { text: 'x' } })).toMatchObject({ status: 'rejected', code: 'entity_deleted' });
  });

  it('deleting a referenced lesson nulls lessonId and emits a question_bank feed upsert', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const lesson = randomUUID();
    await one(a.accessToken, 'lesson.create', { id: lesson, ...scope, name: 'Algebra' });
    const q = mcq({ lessonId: lesson });
    await one(a.accessToken, 'question.create', q);
    const seqBefore = (await bankFeed(a.accessToken))[0].seq;
    expect(await one(a.accessToken, 'entity.delete', { entity: 'lesson', id: lesson })).toMatchObject({ status: 'applied' });
    const rows = await bankFeed(a.accessToken);
    expect(rows).toHaveLength(1); // the feed keeps the latest entry per row
    expect(rows[0].seq).toBeGreaterThan(seqBefore);
    expect(rows[0]).toMatchObject({ id: q.id, op: 'upsert', data: { lessonId: null } });
    expect((await tdb.owner.query('select lesson_id from question_bank where id = $1', [q.id])).rows).toEqual([{ lesson_id: null }]);
  });

  it('commands need create_exams; the feed goes only to create_exams holders', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const q = mcq();
    await one(a.accessToken, 'question.create', q);
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    const creator = await staffSession(app, a.accessToken, { email: 'cr@mail.com', role: 'assistant', permissions: ['create_exams'] });
    expect(await bankFeed(a.accessToken)).toHaveLength(1);
    expect(await bankFeed(assistant)).toEqual([]);
    expect(await bankFeed(creator)).toHaveLength(1);
    expect(await one(assistant, 'question.create', mcq())).toMatchObject({ status: 'rejected', code: 'forbidden' });
    expect(await one(assistant, 'question.patch', { id: q.id, fields: { text: 'x' } })).toMatchObject({ code: 'forbidden' });
    expect(await one(assistant, 'entity.delete', { entity: 'question', id: q.id })).toMatchObject({ code: 'forbidden' });
  });

  describe('signed image URLs', () => {
    const post = (token: string, path: string, body: object) => request(app.getHttpServer()).post(path).set(bearer(token)).send(body);

    it('issues upload URLs under t/<tenant>/qbank/<imageId> and read URLs; validates', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const imageId = randomUUID();
      const up = await post(a.accessToken, '/question-bank/image-upload-urls', { items: [{ imageId, contentType: 'image/png', bytes: 2_097_152 }] });
      expect(up.status).toBe(200);
      expect(up.body.items).toHaveLength(1);
      expect(up.body.items[0]).toMatchObject({ imageId, headers: expect.any(Object) });
      expect(decodeURIComponent(up.body.items[0].url)).toContain(`t/${a.tenantId}/qbank/${imageId}`);
      expect(typeof up.body.items[0].expiresAt).toBe('string');
      const rd = await post(a.accessToken, '/question-bank/image-read-urls', { imageIds: [imageId] });
      expect(rd.status).toBe(200);
      expect(decodeURIComponent(rd.body.items[0].url)).toContain(`t/${a.tenantId}/qbank/${imageId}`);
      expect(rd.body.items[0]).toMatchObject({ imageId });
    });

    it('rejects oversize, wrong type, bad shape and counts', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const item = (o: object = {}) => ({ imageId: randomUUID(), contentType: 'image/png', bytes: 100, ...o });
      const up = (items: object[]) => post(a.accessToken, '/question-bank/image-upload-urls', { items });
      expect((await up([item({ bytes: 2_097_153 })])).status).toBe(400);
      expect((await up([item({ contentType: 'image/gif' })])).status).toBe(400);
      expect((await up([item({ bytes: 0 })])).status).toBe(400);
      expect((await up([item({ imageId: 'nope' })])).status).toBe(400);
      expect((await up([])).status).toBe(400);
      expect((await up(Array.from({ length: 51 }, () => item()))).status).toBe(400);
      expect((await up(Array.from({ length: 50 }, () => item()))).status).toBe(200);
      const rd = (imageIds: string[]) => post(a.accessToken, '/question-bank/image-read-urls', { imageIds });
      expect((await rd([])).status).toBe(400);
      expect((await rd(Array.from({ length: 301 }, () => randomUUID()))).status).toBe(400);
      expect((await rd(Array.from({ length: 300 }, () => randomUUID()))).status).toBe(200);
    });

    it('needs create_exams', async () => {
      const a = await signupTeacher(app, 'a@mail.com');
      const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
      const body = { items: [{ imageId: randomUUID(), contentType: 'image/png', bytes: 5 }] };
      expect((await post(assistant, '/question-bank/image-upload-urls', body)).status).toBe(403);
      expect((await post(assistant, '/question-bank/image-read-urls', { imageIds: [randomUUID()] })).status).toBe(403);
    });
  });
});
