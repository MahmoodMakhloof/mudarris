import { Controller, Get, INestApplication } from '@nestjs/common';
import request from 'supertest';
import { Permission } from '../../src/permissions/permission.enum';
import { RequireAnyPermission, RequirePermission } from '../../src/permissions/require-permission.decorator';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';
import { signupTeacher, staffSession } from '../support/sync';

@Controller('test-any')
class AnyController {
  @Get('either')
  @RequireAnyPermission(Permission.RunExams, Permission.CreateExams)
  either() {
    return { ok: true };
  }

  @Get('both')
  @RequirePermission(Permission.ViewExams)
  @RequireAnyPermission(Permission.RunExams, Permission.CreateExams)
  both() {
    return { ok: true };
  }
}

describe('@RequireAnyPermission', () => {
  let tdb: TestDb;
  let app: INestApplication;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb, { controllers: [AnyController] }));
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);
  beforeEach(async () => {
    await tdb.truncate();
  });

  const get = (token: string, path: string) => request(app.getHttpServer()).get(path).set({ Authorization: `Bearer ${token}` });

  it('passes the owner and any holder of at least one listed permission; refuses others', async () => {
    const owner = await signupTeacher(app, 'a@mail.com');
    const run = await staffSession(app, owner.accessToken, { email: 'run@mail.com', role: 'assistant', permissions: ['run_exams'] });
    const create = await staffSession(app, owner.accessToken, { email: 'create@mail.com', role: 'assistant', permissions: ['create_exams'] });
    const neither = await staffSession(app, owner.accessToken, { email: 'none@mail.com', role: 'assistant', permissions: ['view_exams'] });
    expect((await get(owner.accessToken, '/test-any/either')).status).toBe(200);
    expect((await get(run, '/test-any/either')).status).toBe(200);
    expect((await get(create, '/test-any/either')).status).toBe(200);
    expect((await get(neither, '/test-any/either')).status).toBe(403);
  });

  it('combined with @RequirePermission on the same target, both must hold', async () => {
    const owner = await signupTeacher(app, 'a@mail.com');
    const both = await staffSession(app, owner.accessToken, { email: 'both@mail.com', role: 'assistant', permissions: ['view_exams', 'run_exams'] });
    const onlyAny = await staffSession(app, owner.accessToken, { email: 'any@mail.com', role: 'assistant', permissions: ['run_exams'] });
    const onlyView = await staffSession(app, owner.accessToken, { email: 'view@mail.com', role: 'assistant', permissions: ['view_exams'] });
    expect((await get(owner.accessToken, '/test-any/both')).status).toBe(200);
    expect((await get(both, '/test-any/both')).status).toBe(200);
    expect((await get(onlyAny, '/test-any/both')).status).toBe(403);
    expect((await get(onlyView, '/test-any/both')).status).toBe(403);
  });
});
