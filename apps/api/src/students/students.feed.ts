import { Injectable, OnModuleInit } from '@nestjs/common';
import type { Transaction } from 'kysely';
import type { DB } from '../db/schema';
import { Permission } from '../permissions/permission.enum';
import { FeedRegistry } from '../sync/feed.registry';
import { studentView } from './students.service';

/** Registers `students` in the change feed (same view as GET /students/:id). */
@Injectable()
export class StudentsFeed implements OnModuleInit {
  constructor(private readonly registry: FeedRegistry) {}

  onModuleInit(): void {
    this.registry.register({
      entity: 'students',
      permission: Permission.ViewStudents,
      load: async (trx: Transaction<DB>, ids: string[]) => {
        const rows = await trx.selectFrom('students').select(['id', 'name', 'card_code']).where('id', 'in', ids).execute();
        return new Map(rows.map((r) => [r.id, studentView(r)]));
      },
    });
  }
}
