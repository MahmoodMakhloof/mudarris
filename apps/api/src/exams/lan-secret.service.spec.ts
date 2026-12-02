import { LanSecretService, type LanSecretView } from './lan-secret.service';

describe('LanSecretService.liveSecrets', () => {
  const svc = (view: LanSecretView) => {
    const s = new LanSecretService(null as never, null as never, null as never, null as never);
    jest.spyOn(s, 'forTenant').mockResolvedValue(view);
    return s;
  };

  it('returns only the current secret when there is no in-grace previous (validUntil passed)', async () => {
    expect(await svc({ current: { version: 2, secret: 'c' }, previous: null }).liveSecrets('t')).toEqual([{ version: 2, secretB64url: 'c' }]);
  });

  it('returns current then previous (newest first) while within grace', async () => {
    const view: LanSecretView = { current: { version: 2, secret: 'c' }, previous: { version: 1, secret: 'p', validUntil: '2999-01-01T00:00:00.000Z' } };
    expect(await svc(view).liveSecrets('t')).toEqual([
      { version: 2, secretB64url: 'c' },
      { version: 1, secretB64url: 'p' },
    ]);
  });
});
