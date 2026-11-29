import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { newId } from '../common/ids';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { linkView, ProfileService } from './profile.service';

const PLATFORMS = ['website', 'youtube', 'facebook', 'tiktok', 'instagram', 'telegram', 'x', 'whatsapp'] as const;
const platform = z.enum(PLATFORMS);

const httpsUrl = z
  .string()
  .trim()
  .max(500)
  .refine((u) => {
    if (!/^https:\/\//i.test(u)) return false;
    try {
      return new URL(u).hostname.length > 0;
    } catch {
      return false;
    }
  }, 'must be an https:// URL');

const setSchema = z.object({ platform, url: httpsUrl, sortOrder: z.number().int().min(0).max(1000).optional() }).strict();
const deleteSchema = z.object({ platform }).strict();

/** teacher_link.set / teacher_link.delete + the `teacher_links` feed entity. */
@Injectable()
export class LinksCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly profile: ProfileService,
  ) {}

  onModuleInit(): void {
    this.feed.register({ entity: 'teacher_links', permission: null, load: (trx, ids) => this.profile.loadLinks(trx, ids) });

    this.commands.register({
      type: 'teacher_link.set',
      permission: Permission.ManageSettings,
      schema: setSchema,
      apply: async (ctx, p) => {
        // The tenant seq lock serialises writers, so select-then-write cannot race.
        const cur = await ctx.trx.selectFrom('teacher_links').select('id').where('platform', '=', p.platform).executeTakeFirst();
        if (cur) {
          await ctx.trx
            .updateTable('teacher_links')
            .set({ url: p.url, ...(p.sortOrder !== undefined ? { sort_order: p.sortOrder } : {}) })
            .where('id', '=', cur.id)
            .execute();
          return { entityId: cur.id };
        }
        const id = newId();
        await ctx.trx
          .insertInto('teacher_links')
          .values({ id, tenant_id: ctx.tenantId, platform: p.platform, url: p.url, sort_order: p.sortOrder ?? 0 })
          .execute();
        return { entityId: id };
      },
    });

    this.commands.register({
      type: 'teacher_link.delete',
      permission: Permission.ManageSettings,
      schema: deleteSchema,
      apply: async (ctx, p) => {
        const gone = await ctx.trx
          .deleteFrom('teacher_links')
          .where('platform', '=', p.platform)
          .returning(['id', 'platform', 'url', 'sort_order'])
          .executeTakeFirst();
        if (!gone) throw new CommandRejection('not_found', 'Link not found');
        await ctx.audit.record(ctx.trx, {
          tenantId: ctx.tenantId,
          actorType: 'staff',
          actorId: ctx.actor.sub,
          action: 'teacher_link.deleted',
          entity: 'teacher_link',
          entityId: gone.id,
          data: { before: linkView(gone) },
        });
        return { entityId: gone.id };
      },
    });
  }
}
