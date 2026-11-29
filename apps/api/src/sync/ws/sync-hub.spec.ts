import type { Env } from '../../config/env.module';
import { SyncHub, SyncSubscriber } from './sync-hub';

function fakeSub(failFirst = false) {
  let failures = failFirst ? 1 : 0;
  let onMessage: (c: string, m: string) => void = () => undefined;
  const sub = {
    subscribe: jest.fn(async () => {
      if (failures-- > 0) throw new Error('redis down');
    }),
    unsubscribe: jest.fn(async () => undefined),
    on: jest.fn((ev: string, cb: never) => {
      if (ev === 'message') onMessage = cb;
    }),
    quit: jest.fn(async () => undefined),
    disconnect: jest.fn(),
  };
  return { sub: sub as unknown as SyncSubscriber, mocks: sub, emit: (c: string, m: string) => onMessage(c, m) };
}
const T = '11111111-1111-4111-8111-111111111111';
const env = { REDIS_URL: 'redis://unused' } as Env;

describe('SyncHub', () => {
  it('a failed first SUBSCRIBE leaves no state and a later join re-subscribes', async () => {
    const f = fakeSub(true);
    const hub = new SyncHub(env, f.sub);
    await expect(hub.subscribe(T, () => undefined)).rejects.toThrow('redis down');
    expect(hub.activeChannels()).toBe(0);
    const got: number[] = [];
    const off = await hub.subscribe(T, (s) => got.push(s));
    expect(f.mocks.subscribe).toHaveBeenCalledTimes(2);
    f.emit(`sync:tenant:${T}`, '7');
    expect(got).toEqual([7]);
    off();
  });

  it('concurrent joiners share one SUBSCRIBE and all fail together if it fails', async () => {
    const f = fakeSub(true);
    const hub = new SyncHub(env, f.sub);
    const r = await Promise.allSettled([hub.subscribe(T, () => undefined), hub.subscribe(T, () => undefined)]);
    expect(r.map((x) => x.status)).toEqual(['rejected', 'rejected']);
    expect(f.mocks.subscribe).toHaveBeenCalledTimes(1);
    expect(hub.activeChannels()).toBe(0);
  });

  it('the map is empty and the channel unsubscribed after the last listener leaves', async () => {
    const f = fakeSub();
    const hub = new SyncHub(env, f.sub);
    const a = await hub.subscribe(T, () => undefined);
    const b = await hub.subscribe(T, () => undefined);
    expect(f.mocks.subscribe).toHaveBeenCalledTimes(1);
    a();
    expect(hub.activeChannels()).toBe(1);
    b();
    expect(hub.activeChannels()).toBe(0);
    expect(f.mocks.unsubscribe).toHaveBeenCalledTimes(1);
  });
});
