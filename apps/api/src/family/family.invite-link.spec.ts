import { FamilyController } from './family.controller';
import type { FamilyContext } from './family-auth.guard';

const ctx = (scope: 'parent' | 'student') => ({ family: { tenantId: 't', studentId: 's', scope, deviceId: 'd' } as FamilyContext });
const make = () => new FamilyController({} as never, {} as never, {} as never, { familyInvite: async () => ({ text: 'x', url: 'https://u' }) } as never);

describe('GET /family/invite-link scope check', () => {
  it('parent scope gets the link', async () => {
    await expect(make().inviteLink(ctx('parent'), {})).resolves.toEqual({ text: 'x', url: 'https://u' });
  });
  it('student scope is refused 403 forbidden_scope', async () => {
    await expect(make().inviteLink(ctx('student'), {})).rejects.toMatchObject({ status: 403 });
  });
});
