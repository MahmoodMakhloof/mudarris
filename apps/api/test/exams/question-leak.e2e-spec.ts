import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { MemoryObjectStore } from '../../src/storage/memory-object-store';
import { OBJECT_STORE } from '../../src/storage/object-store';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, feedAll, numericSpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { deepKeys } from '../support/family';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const SENTINEL = 'SENTINEL-STEM-7f3a';

/** Review Focus 3: question content and answer keys never leak through the feed; files only via signed URLs. */
describe('exam questions never leak', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  let now = Date.now();
  const store = new MemoryObjectStore(() => now);

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app, rateLimitPrefix: prefix } = await createTestApp(tdb, { overrides: [{ token: OBJECT_STORE, value: store }] }));
    redis = new Redis(loadEnv().REDIS_URL);
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await redis?.quit();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    now = Date.now();
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
  const get = (token: string, path: string) => request(app.getHttpServer()).get(path).set(bearer(token));
  const post = (token: string, path: string, body: object) => request(app.getHttpServer()).post(path).set(bearer(token)).send(body);
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];
  const fetchJson = async (url: string) => {
    const r = await store.fetch(url, { method: 'GET' });
    expect(r.status).toBe(200);
    return { raw: r.body!.toString('utf8'), json: JSON.parse(r.body!.toString('utf8')) };
  };

  /** Tenant A with a sentinel MCQ (with image), a numeric and an essay (with image) set on one exam. */
  async function scenario() {
    const a = await signupTeacher(app, 'a@mail.com');
    const g = await seedGroup(app, a.accessToken);
    const [mcqImage, essayImage, explImage] = [randomUUID(), randomUUID(), randomUUID()];
    const [mcq, num, essay] = await seedQuestions(app, a.accessToken, [
      { text: SENTINEL, imageId: mcqImage, correctOptions: [2, 0], explanation: 'Because', explanationImageId: explImage },
      numericSpec({ acceptedAnswers: ['0.5', '1/2'] }),
      essaySpec({ imageId: essayImage }),
    ]);
    const examId = await seedExam(app, a.accessToken, { groupId: g, questions: [mcq, num, essay] });
    return { a, g, examId, mcq, num, essay, mcqImage, essayImage, explImage };
  }

  it('the full owner feed carries no sentinel and no answer keys outside question_bank; sync_changes has no exam_questions', async () => {
    const { a, examId } = await scenario();
    const { changes } = await feedAll(app, a.accessToken);
    expect(changes.some((c) => c.entity === 'question_bank' && JSON.stringify(c).includes(SENTINEL))).toBe(true);
    const outside = changes.filter((c) => c.entity !== 'question_bank');
    expect(outside.some((c) => c.entity === 'exams' && c.id === examId)).toBe(true);
    expect(JSON.stringify(outside)).not.toContain(SENTINEL);
    const keys = deepKeys(outside);
    expect(keys).not.toContain('correctOptions');
    expect(keys).not.toContain('acceptedAnswers');
    expect(changes.map((c) => c.entity)).not.toContain('exam_questions');
    const n = await tdb.owner.query("select count(*)::int as n from sync_changes where entity = 'exam_questions'");
    expect(n.rows).toEqual([{ n: 0 }]);
    // The view_exams-only assistant never receives the bank.
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    const seen = (await feedAll(app, assistant)).changes;
    expect(seen.some((c) => c.entity === 'exams')).toBe(true);
    expect(seen.some((c) => c.entity === 'question_bank')).toBe(false);
    expect(JSON.stringify(seen)).not.toContain(SENTINEL);
  });

  it('questions-url: a content-addressed signed file whose hash is the feed questionsHash; 300 s expiry; tamper fails', async () => {
    const { a, examId } = await scenario();
    const feedExam = (await feedAll(app, a.accessToken)).changes.find((c) => c.entity === 'exams' && c.id === examId)!;
    const r = await get(a.accessToken, `/exams/${examId}/questions-url`);
    expect(r.status).toBe(200);
    expect(r.body).toEqual({ url: expect.any(String), expiresAt: expect.any(String), hash: feedExam.data!.questionsHash, bytes: expect.any(Number) });
    expect(Date.parse(r.body.expiresAt) - now).toBeLessThanOrEqual(300_000);
    expect(Date.parse(r.body.expiresAt) - now).toBeGreaterThan(298_000);
    expect(decodeURIComponent(r.body.url)).toContain(`t/${a.tenantId}/exams/${examId}/questions-${r.body.hash}.json`);
    const { raw, json } = await fetchJson(r.body.url);
    expect(Buffer.byteLength(raw)).toBe(r.body.bytes);
    expect(json.hash).toBe(feedExam.data!.questionsHash);
    expect(json).toMatchObject({ examId, set: 'questions' });
    expect(raw).toContain(SENTINEL);
    expect(json.questions).toHaveLength(3);
    expect(json.questions[0]).toMatchObject({ position: 0, type: 'mcq', isBonus: false, marks: '1.00', correctOptions: [2, 0], text: SENTINEL, explanation: 'Because', cancelled: false });
    expect(json.questions[1]).toMatchObject({ type: 'numeric', acceptedAnswers: ['0.5', '1/2'] });

    // Same content -> same key.
    const again = await get(a.accessToken, `/exams/${examId}/questions-url`);
    expect(new URL(again.body.url).pathname).toBe(new URL(r.body.url).pathname);

    // A signed GET used 301 s after issue is expired.
    now += 301_000;
    expect(await store.fetch(r.body.url, { method: 'GET' })).toMatchObject({ status: 403, code: 'expired' });
    now -= 301_000;
    // The same URL with the tenant segment swapped fails the signature.
    const swapped = r.body.url.replace(`t/${a.tenantId}/`, `t/${randomUUID()}/`);
    expect(swapped).not.toBe(r.body.url);
    expect(await store.fetch(swapped, { method: 'GET' })).toMatchObject({ status: 403, code: 'signature' });
  });

  it('essays-url: only essays, without key fields', async () => {
    const { a, examId } = await scenario();
    const r = await get(a.accessToken, `/exams/${examId}/essays-url`);
    expect(r.status).toBe(200);
    expect(decodeURIComponent(r.body.url)).toContain(`/essays-${r.body.hash}.json`);
    const { raw, json } = await fetchJson(r.body.url);
    expect(json).toMatchObject({ examId, set: 'essays', hash: r.body.hash });
    expect(json.questions).toHaveLength(1);
    expect(json.questions[0]).toMatchObject({ type: 'essay', position: 2 });
    expect(deepKeys(json)).not.toContain('correctOptions');
    expect(deepKeys(json)).not.toContain('acceptedAnswers');
    expect(raw).not.toContain(SENTINEL);
  });

  it('tenant B exam id -> 404, byte-identical to a random uuid (and to a non-uuid)', async () => {
    const { a } = await scenario();
    const b = await signupTeacher(app, 'b@mail.com');
    const gb = await seedGroup(app, b.accessToken);
    const [qb] = await seedQuestions(app, b.accessToken, [{}]);
    const examB = await seedExam(app, b.accessToken, { groupId: gb, questions: [qb] });
    for (const path of ['questions-url', 'essays-url']) {
      const cross = await get(a.accessToken, `/exams/${examB}/${path}`);
      const random = await get(a.accessToken, `/exams/${randomUUID()}/${path}`);
      const junk = await get(a.accessToken, `/exams/nope/${path}`);
      expect(cross.status).toBe(404);
      expect(cross.text).toBe(random.text);
      expect(junk.text).toBe(random.text);
      expect(cross.body).toEqual({ error: { code: 'not_found', message: 'Exam not found' } });
    }
    const cross = await post(a.accessToken, `/exams/${examB}/image-urls?set=questions`, { imageIds: [randomUUID()] });
    const random = await post(a.accessToken, `/exams/${randomUUID()}/image-urls?set=questions`, { imageIds: [randomUUID()] });
    expect(cross.status).toBe(404);
    expect(cross.text).toBe(random.text);
  });

  it('an exam without questions (or without essays) -> 404 not_found', async () => {
    const a = await signupTeacher(app, 'a@mail.com');
    const g = await seedGroup(app, a.accessToken);
    const empty = await seedExam(app, a.accessToken, { groupId: g });
    expect((await get(a.accessToken, `/exams/${empty}/questions-url`)).status).toBe(404);
    const [q] = await seedQuestions(app, a.accessToken, [{}]);
    const mcqOnly = await seedExam(app, a.accessToken, { groupId: g, questions: [q] });
    expect((await get(a.accessToken, `/exams/${mcqOnly}/questions-url`)).status).toBe(200);
    const e = await get(a.accessToken, `/exams/${mcqOnly}/essays-url`);
    expect(e.status).toBe(404);
    expect(e.body.error.code).toBe('not_found');
  });

  it('audiences: grade_exams-only, assistant preset, runner', async () => {
    const { a, examId } = await scenario();
    const grader = await staffSession(app, a.accessToken, { email: 'gr@mail.com', role: 'assistant', permissions: ['grade_exams'] });
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    const runner = await staffSession(app, a.accessToken, { email: 'run@mail.com', role: 'assistant', permissions: ['run_exams'] });
    const to = (status: string) => one(a.accessToken, 'exam.set_status', { examId, status });
    await to('ready');
    await to('running');

    expect((await get(grader, `/exams/${examId}/questions-url`)).status).toBe(403);
    const early = await get(grader, `/exams/${examId}/essays-url`);
    expect(early.status).toBe(403);
    expect(early.body.error.code).toBe('forbidden');
    expect((await post(grader, `/exams/${examId}/image-urls?set=essays`, { imageIds: [randomUUID()] })).status).toBe(403);
    expect((await post(grader, `/exams/${examId}/image-urls?set=questions`, { imageIds: [randomUUID()] })).status).toBe(403);
    for (const path of ['questions-url', 'essays-url']) expect((await get(assistant, `/exams/${examId}/${path}`)).status).toBe(403);
    expect((await post(assistant, `/exams/${examId}/image-urls?set=essays`, { imageIds: [randomUUID()] })).status).toBe(403);
    expect((await get(runner, `/exams/${examId}/questions-url`)).status).toBe(200);
    expect((await get(runner, `/exams/${examId}/essays-url`)).status).toBe(200);

    await to('finished');
    const late = await get(grader, `/exams/${examId}/essays-url`);
    expect(late.status).toBe(200);
    const { json } = await fetchJson(late.body.url);
    expect(json.questions.every((q: { type: string }) => q.type === 'essay')).toBe(true);
    expect(JSON.stringify(json)).not.toContain('"mcq"');
    expect((await get(grader, `/exams/${examId}/questions-url`)).status).toBe(403);
  });

  it('image-urls: only ids referenced by that set; others listed in unknown', async () => {
    const { a, examId, mcqImage, essayImage, explImage } = await scenario();
    const stranger = randomUUID();
    const ess = await post(a.accessToken, `/exams/${examId}/image-urls?set=essays`, { imageIds: [mcqImage, essayImage, stranger] });
    expect(ess.status).toBe(200);
    expect(ess.body.items.map((i: { imageId: string }) => i.imageId)).toEqual([essayImage]);
    expect(decodeURIComponent(ess.body.items[0].url)).toContain(`t/${a.tenantId}/qbank/${essayImage}`);
    expect(ess.body.items[0].expiresAt).toEqual(expect.any(String));
    expect(ess.body.unknown).toEqual([mcqImage, stranger]);
    const qs = await post(a.accessToken, `/exams/${examId}/image-urls?set=questions`, { imageIds: [mcqImage, explImage, essayImage, stranger] });
    expect(qs.status).toBe(200);
    expect(qs.body.items.map((i: { imageId: string }) => i.imageId)).toEqual([mcqImage, explImage, essayImage]);
    expect(qs.body.unknown).toEqual([stranger]);
    expect((await post(a.accessToken, `/exams/${examId}/image-urls?set=all`, { imageIds: [mcqImage] })).status).toBe(400);
    expect((await post(a.accessToken, `/exams/${examId}/image-urls?set=questions`, { imageIds: [] })).status).toBe(400);
    expect((await post(a.accessToken, `/exams/${examId}/image-urls?set=questions`, { imageIds: Array.from({ length: 301 }, () => randomUUID()) })).status).toBe(400);
  });

  it('a snapshot whose content no longer matches the stored hash is never served', async () => {
    const { a, examId } = await scenario();
    await tdb.owner.query(`update exam_questions set content = content || '{"text":"tampered"}' where exam_id = $1 and position = 0`, [examId]);
    const r = await get(a.accessToken, `/exams/${examId}/questions-url`);
    expect(r.status).toBe(500);
    expect(r.text).not.toContain('tampered');
  });
});
