import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import Redis from 'ioredis';
import request from 'supertest';
import { loadEnv } from '../../src/config/env';
import { examQuestionId } from '../../src/exams/exam-ids';
import { MemoryObjectStore } from '../../src/storage/memory-object-store';
import { OBJECT_STORE } from '../../src/storage/object-store';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { essaySpec, seedExam, seedGroup, seedQuestions } from '../support/exams';
import { cmd, postCommands, signupTeacher, staffSession } from '../support/sync';

const CARD_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const cardCode = () => Array.from({ length: 8 }, () => CARD_ALPHABET[Math.floor(Math.random() * CARD_ALPHABET.length)]).join('');

describe('answer photos', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let redis: Redis;
  let prefix: string;
  const store = new MemoryObjectStore(() => Date.now());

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
    await tdb.truncate();
    const keys = await redis.keys(`${prefix}:*`);
    if (keys.length) await redis.del(...keys);
  });

  const post = (token: string, path: string, body: object) => request(app.getHttpServer()).post(path).set({ Authorization: `Bearer ${token}` }).send(body);
  const one = async (token: string, type: string, payload: object) => (await postCommands(app, token, [cmd(type, payload)])).body.results[0];

  /** An essay exam; one student submitted with photo `photo` on the essay. */
  async function scenario() {
    const a = await signupTeacher(app, 'a@mail.com');
    const groupId = await seedGroup(app, a.accessToken);
    const sid = randomUUID();
    expect(await one(a.accessToken, 'student.create', { id: sid, cardCode: cardCode(), name: 'S', groupId })).toMatchObject({ status: 'applied' });
    const [q] = await seedQuestions(app, a.accessToken, [essaySpec()]);
    const examId = await seedExam(app, a.accessToken, { groupId, questions: [q], status: 'running' });
    const photo = randomUUID();
    const submitted = await one(a.accessToken, 'exam_result.submit', {
      examId, studentId: sid, attempt: 0, revision: 1, status: 'submitted', startedAt: '2026-12-10T09:00:00.000Z',
      answers: [{ questionId: examQuestionId(examId, q), textAnswer: 'see photo', photoIds: [photo] }],
    });
    expect(submitted).toMatchObject({ status: 'applied' });
    return { a, sid, examId, photo };
  }

  it('upload URL → fake-store PUT → read URL → the same bytes', async () => {
    const { a, sid, examId, photo } = await scenario();
    const up = await post(a.accessToken, `/exams/${examId}/answer-photos/upload-urls`, { photos: [{ studentId: sid, photoId: photo, contentType: 'image/jpeg', bytes: 5 }] });
    expect(up.status).toBe(200);
    expect(up.body.items).toEqual([{ studentId: sid, photoId: photo, url: expect.any(String), expiresAt: expect.any(String), headers: expect.any(Object) }]);
    expect(decodeURIComponent(up.body.items[0].url)).toContain(`t/${a.tenantId}/exams/${examId}/answers/${sid}/${photo}`);
    const bytes = Buffer.from('JPEG!');
    expect(await store.fetch(up.body.items[0].url, { method: 'PUT', body: bytes, headers: up.body.items[0].headers })).toMatchObject({ status: 200 });

    const unknownPhoto = randomUUID();
    const rd = await post(a.accessToken, `/exams/${examId}/answer-photos/read-urls`, { items: [{ studentId: sid, photoId: photo }, { studentId: sid, photoId: unknownPhoto }] });
    expect(rd.status).toBe(200);
    expect(rd.body).toEqual({ items: [{ studentId: sid, photoId: photo, url: expect.any(String), expiresAt: expect.any(String) }], unknown: [{ studentId: sid, photoId: unknownPhoto }] });
    const got = await store.fetch(rd.body.items[0].url, { method: 'GET' });
    expect(got.status).toBe(200);
    expect(got.body?.equals(bytes)).toBe(true);
  });

  it('size, type, schema and tenant checks', async () => {
    const { a, sid, examId, photo } = await scenario();
    const up = (photos: object[], exam = examId) => post(a.accessToken, `/exams/${exam}/answer-photos/upload-urls`, { photos });
    const p = (over: object = {}) => ({ studentId: sid, photoId: photo, contentType: 'image/png', bytes: 5_242_880, ...over });
    expect((await up([p()])).status).toBe(200);
    expect((await up([p({ bytes: 5_242_881 })])).status).toBe(400);
    expect((await up([p({ contentType: 'image/gif' })])).status).toBe(400);
    expect((await up([])).status).toBe(400);
    expect((await up(Array.from({ length: 51 }, () => p({ photoId: randomUUID() })))).status).toBe(400);

    const b = await signupTeacher(app, 'b@mail.com');
    const sb = randomUUID();
    await one(b.accessToken, 'student.create', { id: sb, cardCode: cardCode(), name: 'B' });
    const gb = await seedGroup(app, b.accessToken);
    const eb = await seedExam(app, b.accessToken, { groupId: gb });
    const crossStudent = await up([p({ studentId: sb })]);
    const randomStudent = await up([p({ studentId: randomUUID() })]);
    expect(crossStudent.status).toBe(404);
    expect(crossStudent.body).toEqual(randomStudent.body);
    const crossExam = await up([p()], eb);
    const randomExam = await up([p()], randomUUID());
    expect(crossExam.status).toBe(404);
    expect(crossExam.body).toEqual(randomExam.body);
    expect((await post(a.accessToken, `/exams/${eb}/answer-photos/read-urls`, { items: [{ studentId: sid, photoId: photo }] })).status).toBe(404);
    expect((await post(a.accessToken, `/exams/${examId}/answer-photos/read-urls`, { items: [] })).status).toBe(400);
  });

  it('permissions: assistant preset cannot upload; view_results may read; run_exams or grade_exams may upload', async () => {
    const { a, sid, examId, photo } = await scenario();
    const body = { photos: [{ studentId: sid, photoId: photo, contentType: 'image/webp', bytes: 10 }] };
    const assistant = await staffSession(app, a.accessToken, { email: 'as@mail.com', role: 'assistant' });
    expect((await post(assistant, `/exams/${examId}/answer-photos/upload-urls`, body)).status).toBe(403);
    const read = await post(assistant, `/exams/${examId}/answer-photos/read-urls`, { items: [{ studentId: sid, photoId: photo }] });
    expect(read.status).toBe(200);
    expect(read.body.items).toHaveLength(1);
    const cashier = await staffSession(app, a.accessToken, { email: 'c@mail.com', role: 'cashier' });
    expect((await post(cashier, `/exams/${examId}/answer-photos/read-urls`, { items: [{ studentId: sid, photoId: photo }] })).status).toBe(403);
    for (const [email, perm] of [['r@mail.com', 'run_exams'], ['g@mail.com', 'grade_exams']]) {
      const t = await staffSession(app, a.accessToken, { email, role: 'cashier', permissions: [perm] });
      expect((await post(t, `/exams/${examId}/answer-photos/upload-urls`, body)).status).toBe(200);
    }
  });
});
