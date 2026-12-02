// Command batches for POST /sync/commands (docs/SYNC_PROTOCOL.md "Command envelope"). Client only.
import { authedFetch } from './session';

export type CommandInput = { type: string; payload: object };
export type CommandResult = { commandId: string; status: 'applied' | 'rejected' | 'retry'; code?: string; message?: string };

type Wire = { commandId: string; type: string; payload: object; clientTs: string };

async function post(commands: Wire[]): Promise<CommandResult[]> {
  const r = await authedFetch<{ results: CommandResult[] }>('/sync/commands', { method: 'POST', body: JSON.stringify({ commands }) });
  return r.results;
}

/**
 * Sends the commands in one batch, in order. A `retry` result is a transient server failure: those commands (and only
 * those) are resent once with the SAME commandId, so a command that did land comes back as a replay, never twice.
 * Results are returned in input order; a command still `retry` after the resend is returned as `retry`.
 */
export async function sendCommands(cmds: CommandInput[]): Promise<CommandResult[]> {
  const wire: Wire[] = cmds.map((c) => ({ commandId: crypto.randomUUID(), type: c.type, payload: c.payload, clientTs: new Date().toISOString() }));
  const results = await post(wire);
  const byId = new Map(results.map((r) => [r.commandId, r]));
  const again = wire.filter((w) => byId.get(w.commandId)?.status !== 'applied' && byId.get(w.commandId)?.status !== 'rejected');
  if (again.length > 0) for (const r of await post(again)) byId.set(r.commandId, r);
  return wire.map((w) => byId.get(w.commandId) ?? { commandId: w.commandId, status: 'retry' as const });
}

export const profilePatch = (fields: Record<string, unknown>): CommandInput => ({ type: 'profile.patch', payload: { fields } });
export const setLink = (platform: string, url: string): CommandInput => ({ type: 'teacher_link.set', payload: { platform, url } });
export const deleteLink = (platform: string): CommandInput => ({ type: 'teacher_link.delete', payload: { platform } });
