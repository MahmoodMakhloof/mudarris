import { Body, Controller, HttpCode, Post, Req } from '@nestjs/common';
import { z } from 'zod';
import type { AccessClaims } from '../../auth/tokens';
import { UUID_RE } from '../../common/uuid';
import { parseBody } from '../../common/validate';
import { AuthenticatedOnly } from '../../permissions/require-permission.decorator';
import { CommandsService } from './commands.service';

const envelopeSchema = z.object({
  commands: z
    .array(
      z.object({
        commandId: z.string().regex(UUID_RE, 'must be a uuid').toLowerCase(),
        type: z.string().min(1).max(100),
        payload: z.unknown().refine((p) => p !== undefined, 'required'),
        clientTs: z.iso.datetime({ offset: true }),
      }),
    )
    .min(1)
    .max(100),
});

@Controller('sync')
export class CommandsController {
  constructor(private readonly commands: CommandsService) {}

  /** Per-command permissions are checked inside (a batch mixes command types). */
  @Post('commands')
  @HttpCode(200)
  @AuthenticatedOnly()
  post(@Req() req: { user: AccessClaims }, @Body() body: unknown) {
    const { commands } = parseBody(envelopeSchema, body);
    return this.commands.apply(req.user, commands);
  }
}
