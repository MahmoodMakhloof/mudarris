import type { Transaction } from 'kysely';
import type { z } from 'zod';
import type { AuditService } from '../../audit/audit.service';
import type { AccessClaims } from '../../auth/tokens';
import type { DB } from '../../db/schema';
import type { Permission } from '../../permissions/permission.enum';

/** One device write as sent to POST /sync/commands. */
export interface CommandInput {
  commandId: string;
  type: string;
  payload: unknown;
  /** ISO-8601; stored, never compared with server time in 2a. */
  clientTs: string;
  /**
   * Set by the controller when `type`, `payload` or `clientTs` is malformed: the command
   * is rejected `validation_failed` with this message (stored like any rejection).
   */
  invalid?: string;
}

export type CommandStatus = 'applied' | 'rejected' | 'retry';

export type CommandResult = {
  commandId: string;
  status: CommandStatus;
  code?: string;
  message?: string;
  /** Structured rejection data, present only when the handler supplied it. */
  details?: object;
  entityId?: string;
  data?: object;
  replayed?: true;
};

export interface CommandContext {
  /** The batch transaction (tenant lock held, inside this command's savepoint). */
  trx: Transaction<DB>;
  tenantId: string;
  actor: AccessClaims;
  commandId: string;
  clientTs: Date;
  audit: AuditService;
}

export interface CommandHandler<P = unknown> {
  type: string;
  /** Needed unless the caller is the owner; 'owner' = nobody else, whatever he may do; null = the handler checks per payload (only entity.delete). */
  permission: Permission | 'owner' | null;
  schema: z.ZodType<P>;
  apply(ctx: CommandContext, payload: P): Promise<{ entityId?: string; data?: object }>;
}

/**
 * Runs after a command's handler, inside the same savepoint (its writes commit or roll back
 * with the handler's). Throwing CommandRejection rejects the whole command; any other error
 * is a retry. Never runs on replay. Lets a module react to another module's command without
 * that module knowing (e.g. money repricing after group.patch).
 */
export type AfterApplyHook = (ctx: CommandContext, payload: unknown, result: { entityId?: string; data?: object }) => Promise<void>;

/** Thrown by a handler to reject its command with a stable code (stored; replay returns it). */
export class CommandRejection extends Error {
  constructor(
    public readonly code: string,
    message?: string,
    /** Optional structured data (e.g. plan limit/used); stored with the rejection and returned to the client. */
    public readonly details?: Record<string, unknown>,
  ) {
    super(message ?? code);
    this.name = 'CommandRejection';
  }
}
