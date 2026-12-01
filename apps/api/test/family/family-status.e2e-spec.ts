import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { FAMILY_READS_ALLOWED } from '../../src/family/family-auth.guard';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { familyGet, familyToken } from '../support/family';
import { cmd, postCommands, signupTeacher } from '../support/sync';

describe('family reads: tenant status policy hook', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let allowed = true;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { overrides: [{ token: FAMILY_READS_ALLOWED, value: () => allowed }] }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

  it('a policy that returns false is 403 forbidden (status never exposed); true reads normally', async () => {
    const t = await signupTeacher(app, 'status@mail.com');
    const studentId = randomUUID();
    const r = await postCommands(app, t.accessToken, [cmd('student.create', { id: studentId, cardCode: 'ABCD2345', name: 'Omar' })]);
    expect(r.body.results[0].status).toBe('applied');
    const tok = await familyToken(app, t.accessToken, studentId, 'parent');
    expect((await familyGet(app, tok, '/family/me')).status).toBe(200);
    allowed = false;
    try {
      const blocked = await familyGet(app, tok, '/family/me');
      expect(blocked.status).toBe(403);
      expect(blocked.body.error.code).toBe('forbidden');
      expect(JSON.stringify(blocked.body)).not.toMatch(/trial|active|suspended|past_due/);
    } finally {
      allowed = true;
    }
    expect((await familyGet(app, tok, '/family/me')).status).toBe(200);
  });
});
