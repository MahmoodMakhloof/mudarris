import { beforeEach, describe, expect, it, vi } from 'vitest';

const authedFetch = vi.fn();
vi.mock('@/lib/session', () => ({ authedFetch: (...a: unknown[]) => authedFetch(...a) }));

const { sendCommands, profilePatch, setLink, deleteLink } = await import('@/lib/commands');

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const sent = (i: number) => JSON.parse((authedFetch.mock.calls[i]![1] as RequestInit).body as string).commands as { commandId: string; type: string; payload: unknown; clientTs: string }[];

beforeEach(() => {
  authedFetch.mockReset();
});

describe('sendCommands', () => {
  it('two commands go in one POST with uuids and ISO clientTs', async () => {
    authedFetch.mockImplementation(async (_p: string, init: RequestInit) => ({
      results: (JSON.parse(init.body as string).commands as { commandId: string }[]).map((c) => ({ commandId: c.commandId, status: 'applied' })),
    }));
    const res = await sendCommands([
      { type: 'profile.patch', payload: { fields: { slogan: 'x' } } },
      { type: 'teacher_link.delete', payload: { platform: 'x' } },
    ]);
    expect(authedFetch).toHaveBeenCalledTimes(1);
    expect(authedFetch.mock.calls[0]![0]).toBe('/sync/commands');
    expect((authedFetch.mock.calls[0]![1] as RequestInit).method).toBe('POST');
    const cmds = sent(0);
    expect(cmds).toHaveLength(2);
    for (const c of cmds) {
      expect(c.commandId).toMatch(UUID);
      expect(new Date(c.clientTs).toISOString()).toBe(c.clientTs);
    }
    expect(cmds[0]!.type).toBe('profile.patch');
    expect(res.map((r) => r.status)).toEqual(['applied', 'applied']);
  });

  it('a retry result is resent once with the same commandId', async () => {
    authedFetch
      .mockImplementationOnce(async (_p: string, init: RequestInit) => ({
        results: (JSON.parse(init.body as string).commands as { commandId: string }[]).map((c) => ({ commandId: c.commandId, status: 'retry' })),
      }))
      .mockImplementationOnce(async (_p: string, init: RequestInit) => ({
        results: (JSON.parse(init.body as string).commands as { commandId: string }[]).map((c) => ({ commandId: c.commandId, status: 'applied' })),
      }));
    const res = await sendCommands([{ type: 'profile.patch', payload: { fields: { bio: 'b' } } }]);
    expect(authedFetch).toHaveBeenCalledTimes(2);
    expect(sent(1)[0]!.commandId).toBe(sent(0)[0]!.commandId);
    expect(res[0]!.status).toBe('applied');
  });

  it('only the retried commands are resent, and a second retry is returned as is (no loop)', async () => {
    authedFetch
      .mockImplementationOnce(async (_p: string, init: RequestInit) => {
        const c = JSON.parse(init.body as string).commands as { commandId: string }[];
        return { results: [{ commandId: c[0]!.commandId, status: 'applied' }, { commandId: c[1]!.commandId, status: 'retry' }] };
      })
      .mockImplementationOnce(async (_p: string, init: RequestInit) => ({
        results: (JSON.parse(init.body as string).commands as { commandId: string }[]).map((c) => ({ commandId: c.commandId, status: 'retry' })),
      }));
    const res = await sendCommands([
      { type: 'profile.patch', payload: { fields: { bio: 'b' } } },
      { type: 'teacher_link.delete', payload: { platform: 'x' } },
    ]);
    expect(authedFetch).toHaveBeenCalledTimes(2);
    expect(sent(1)).toHaveLength(1);
    expect(sent(1)[0]!.commandId).toBe(sent(0)[1]!.commandId);
    expect(res.map((r) => r.status)).toEqual(['applied', 'retry']);
  });
});

describe('payload builders', () => {
  it('build the three command shapes', () => {
    expect(profilePatch({ slogan: 'x' })).toEqual({ type: 'profile.patch', payload: { fields: { slogan: 'x' } } });
    expect(setLink('whatsapp', 'https://wa.me/201012345678')).toEqual({
      type: 'teacher_link.set',
      payload: { platform: 'whatsapp', url: 'https://wa.me/201012345678' },
    });
    expect(deleteLink('x')).toEqual({ type: 'teacher_link.delete', payload: { platform: 'x' } });
  });
});
