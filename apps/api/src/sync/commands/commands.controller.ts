import { Body, Controller, HttpCode, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../../auth/tokens';
import { isValidIsoTimestamp } from '../../common/dates';
import { UUID_RE } from '../../common/uuid';
import { parseBody } from '../../common/validate';
import { AuthenticatedOnly } from '../../permissions/require-permission.decorator';
import type { CommandInput } from './command.types';
import { CommandsService } from './commands.service';

/**
 * Whole-batch shape only: an object with 1..100 commands, each an object with a uuid
 * `commandId`. Anything wrong here is a client bug -> 400 and nothing is applied.
 * The rest of each command (type, payload, clientTs) is checked per command so one bad
 * command becomes a stored `rejected validation_failed` instead of blocking the batch.
 */
const envelopeSchema = z.object({
  commands: z
    .array(z.looseObject({ commandId: z.string().regex(UUID_RE, 'must be a uuid').toLowerCase() }))
    .min(1)
    .max(100),
});

/** Per-command checks; returns the problems (empty = valid). */
function commandProblems(c: Record<string, unknown>): string[] {
  const problems: string[] = [];
  if (typeof c.type !== 'string' || c.type.length < 1 || c.type.length > 100 || c.type.includes('\u0000')) {
    problems.push('type: must be a string of 1 to 100 chars without NUL');
  }
  if (c.payload === undefined) problems.push('payload: required');
  if (!isValidIsoTimestamp(c.clientTs)) problems.push('clientTs: must be an ISO-8601 timestamp with offset (years 1900-2999)');
  return problems;
}

/** Normalises one envelope entry; malformed ones carry `invalid` and safe stored values. */
function toCommandInput(c: Record<string, unknown> & { commandId: string }): CommandInput {
  const problems = commandProblems(c);
  return {
    commandId: c.commandId,
    // Postgres text cannot hold NUL: store a sanitised type so store() can never fail the batch.
    type: typeof c.type === 'string' ? c.type.replaceAll('\u0000', '\uFFFD') : '',
    payload: c.payload,
    // An invalid clientTs is never sent to Postgres; the receipt time is stored instead.
    clientTs: isValidIsoTimestamp(c.clientTs) ? c.clientTs : new Date().toISOString(),
    ...(problems.length ? { invalid: problems.join('; ') } : {}),
  };
}

@Controller('sync')
export class CommandsController {
  constructor(private readonly commands: CommandsService) {}

  /** Per-command permissions are checked inside (a batch mixes command types). */
  @Post('commands')
  @HttpCode(200)
  @AuthenticatedOnly()
  post(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    const { commands } = parseBody(envelopeSchema, body);
    return this.commands.apply(req.user, commands.map(toCommandInput));
  }
}
