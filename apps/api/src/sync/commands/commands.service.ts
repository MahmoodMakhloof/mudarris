import { createHash } from 'node:crypto';
import { HttpException, Injectable, Logger } from '@nestjs/common';
import { sql, Transaction } from 'kysely';
import { AuditService } from '../../audit/audit.service';
import type { AccessClaims } from '../../auth/tokens';
import { canonicalJson } from '../../common/canonical-json';
import { zodMessage } from '../../common/validate';
import type { DB } from '../../db/schema';
import { SyncWriter } from '../sync-writer';
import { CommandRegistry } from './command.registry';
import { CommandRejection, type CommandInput, type CommandResult } from './command.types';
import { mapPgError } from './pg-errors';

/** sha256 over the canonical JSON of {type, payload}: key order never changes it. */
export const payloadHash = (type: string, payload: unknown): Buffer =>
  createHash('sha256').update(canonicalJson({ type, payload })).digest();

/**
 * CommandRejection, a 4xx HttpException from reused service code (R8), or a mapped pg
 * error; else null (= retry). 408 and 429 are transient (timeout / rate limit), so retry.
 */
function toRejection(err: unknown, log: (sqlState: string) => void): { code: string; message: string } | null {
  if (err instanceof CommandRejection) return { code: err.code, message: err.message };
  if (err instanceof HttpException) {
    const status = err.getStatus();
    if (status < 400 || status >= 500 || status === 408 || status === 429) return null;
    const body = err.getResponse();
    const b = typeof body === 'object' && body !== null ? (body as { code?: unknown; error?: { code?: unknown } }) : {};
    const code = typeof b.code === 'string' ? b.code : typeof b.error?.code === 'string' ? b.error.code : 'validation_failed';
    return { code, message: err.message };
  }
  const mapped = mapPgError(err);
  if (mapped) log(String((err as { code: unknown }).code));
  return mapped;
}

type Stored = Omit<CommandResult, 'replayed'> & { status: 'applied' | 'rejected' };

@Injectable()
export class CommandsService {
  private readonly logger = new Logger(CommandsService.name);

  constructor(
    private readonly writer: SyncWriter,
    private readonly registry: CommandRegistry,
    private readonly audit: AuditService,
  ) {}

  /**
   * Applies a batch in array order inside one SyncWriter transaction. The tenant seq
   * lock is taken first, so batches of one tenant run one at a time; a batch that
   * waited sees (read committed) every command the previous one stored, which is
   * what makes concurrent identical batches replay instead of applying twice.
   */
  async apply(actor: AccessClaims, commands: CommandInput[]): Promise<{ results: CommandResult[]; seq: number }> {
    const tenantId = actor.tid;
    const { result: results, seq } = await this.writer.run(tenantId, async (trx) => {
      const out: CommandResult[] = [];
      for (let i = 0; i < commands.length; i++) {
        const c = commands[i];
        const hash = payloadHash(c.type, c.payload);
        const prior = await trx
          .selectFrom('sync_commands')
          .select(['payload_hash', 'result'])
          .where('tenant_id', '=', tenantId)
          .where('command_id', '=', c.commandId)
          .executeTakeFirst();
        if (prior) {
          out.push(
            prior.payload_hash.equals(hash)
              ? { ...(prior.result as Stored), replayed: true }
              : {
                  commandId: c.commandId,
                  status: 'rejected',
                  code: 'command_id_reused',
                  message: 'This command id was already used for a different command',
                },
          );
          continue;
        }

        await sql`savepoint c`.execute(trx);
        let stored: Stored;
        try {
          stored = await this.applyOne(trx, actor, c);
          await this.store(trx, actor, c, hash, stored);
        } catch (err) {
          await sql`rollback to savepoint c`.execute(trx);
          const rejection = toRejection(err, (sqlState) =>
            this.logger.warn(`command ${JSON.stringify(c.type)} ${c.commandId} (tenant ${tenantId}) rejected from Postgres error SQLSTATE ${sqlState}`),
          );
          if (!rejection) {
            this.logger.error(
              `command ${c.type} ${c.commandId} (tenant ${tenantId}) failed; it and ${commands.length - i - 1} later command(s) get retry: ${
                err instanceof Error ? (err.stack ?? err.message) : String(err)
              }`,
            );
            for (const rest of commands.slice(i)) out.push({ commandId: rest.commandId, status: 'retry' });
            break;
          }
          stored = { commandId: c.commandId, status: 'rejected', ...rejection };
          await this.store(trx, actor, c, hash, stored);
        }
        await sql`release savepoint c`.execute(trx);
        out.push(stored);
      }
      return out;
    });
    return { results, seq };
  }

  /** Runs one command's checks, handler and after-apply hooks; throws CommandRejection / pg errors to reject. */
  private async applyOne(trx: Transaction<DB>, actor: AccessClaims, c: CommandInput): Promise<Stored> {
    if (c.invalid !== undefined) throw new CommandRejection('validation_failed', c.invalid);
    const handler = this.registry.get(c.type);
    if (!handler) throw new CommandRejection('unknown_command', `Unknown command type: ${c.type}`);
    // R10: a schema that throws (e.g. a refine) is a validation failure, never a retry that blocks the device queue.
    let parsed: ReturnType<typeof handler.schema.safeParse>;
    try {
      parsed = handler.schema.safeParse(c.payload);
    } catch {
      throw new CommandRejection('validation_failed', 'Invalid payload');
    }
    if (!parsed.success) throw new CommandRejection('validation_failed', zodMessage(parsed.error, 'payload'));
    if (handler.permission !== null && actor.role !== 'owner' && !actor.perms.includes(handler.permission)) {
      throw new CommandRejection('forbidden', 'You do not have permission for this command');
    }
    const ctx = { trx, tenantId: actor.tid, actor, commandId: c.commandId, clientTs: new Date(c.clientTs), audit: this.audit };
    const r = await handler.apply(ctx, parsed.data);
    // Same savepoint: a hook's rejection or failure undoes the handler's writes too (R4).
    for (const hook of this.registry.hooksFor(c.type)) await hook(ctx, parsed.data, r);
    return {
      commandId: c.commandId,
      status: 'applied',
      ...(r.entityId !== undefined ? { entityId: r.entityId } : {}),
      ...(r.data !== undefined ? { data: r.data } : {}),
    };
  }

  private async store(trx: Transaction<DB>, actor: AccessClaims, c: CommandInput, hash: Buffer, result: Stored): Promise<void> {
    await trx
      .insertInto('sync_commands')
      .values({
        tenant_id: actor.tid,
        command_id: c.commandId,
        type: c.type,
        payload_hash: hash,
        actor_id: actor.sub,
        client_ts: c.clientTs,
        status: result.status,
        result: JSON.stringify(result),
      })
      .execute();
  }
}
