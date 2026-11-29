import { INestApplication } from '@nestjs/common';
import request from 'supertest';

/** Signs up a fresh teacher (new tenant, owner membership) and returns its identifiers. */
export async function signupTeacher(
  app: INestApplication,
  email: string,
): Promise<{ accessToken: string; tenantId: string; userId: string }> {
  const r = await request(app.getHttpServer())
    .post('/auth/signup')
    .send({ email, password: 'secret123', displayName: 'Owner', teacherName: 'Teacher' });
  if (r.status !== 201) throw new Error(`signupTeacher failed: ${r.status} ${JSON.stringify(r.body)}`);
  return { accessToken: r.body.accessToken, tenantId: r.body.tenant.id, userId: r.body.user.id };
}
