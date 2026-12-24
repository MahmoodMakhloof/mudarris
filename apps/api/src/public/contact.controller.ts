import { Controller, Get, Inject } from '@nestjs/common';
import type { Kysely } from 'kysely';
import { Public } from '../auth/public.decorator';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';

/** How to reach the people who run the platform: mudarris.online/contact shows it, and both apps open that page. */
@Controller('public/contact')
export class PublicContactController {
  constructor(@Inject(KYSELY) private readonly db: Kysely<DB>) {}

  @Get()
  @Public()
  show() {
    return this.db.selectFrom('contact_settings').select(['whatsapp', 'email']).executeTakeFirstOrThrow();
  }
}
