import { Inject, Injectable, Logger, OnModuleInit } from '@nestjs/common';
import { sql } from 'kysely';
import { CLOCK, type Clock } from '../common/clock';
import { tenantTodaySql } from '../common/dates';
import { classDay, type ClassDayRow } from '../sessions/class-days';
import { CommandRegistry } from '../sync/commands/command.registry';
import type { CommandContext } from '../sync/commands/command.types';
import { copy, type ClassPlan } from './copy';
import { BACKFILL_DAYS, guardNotification } from './notification.hooks';
import { NotificationService } from './notification.service';

type Told = { plan: string; date: string; newDate: string; newTime: string };

/**
 * What the families of a group hear about one class, parent and student alike:
 *  - `homework_set`, once for a class, when its homework is first written (a later correction is in the app);
 *  - `class_change` when a class is cancelled, moved or added, and when it is back as it was. Only a change from what the family was last
 *    told is said (`class_change|<class id>|<n>|<student>`), so the same command twice is one message and cancel → back → cancel is three.
 * Runs like every other hook: inside the command, in its own savepoint, never rejecting it.
 */
@Injectable()
export class ClassNotifier implements OnModuleInit {
  private readonly logger = new Logger(ClassNotifier.name);

  constructor(
    private readonly commands: CommandRegistry,
    private readonly notifications: NotificationService,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  onModuleInit(): void {
    this.commands.afterApply('class.log', (ctx, payload) =>
      this.guarded(ctx, 'class.log', () => this.onLog(ctx, payload as { groupId: string; date: string; homework?: string | null })),
    );
    this.commands.afterApply('class.plan', (ctx, payload, result) =>
      this.guarded(ctx, 'class.plan', () => this.onPlan(ctx, payload as { groupId: string; date: string }, result.entityId!)),
    );
  }

  private guarded(ctx: CommandContext, type: string, fn: () => Promise<void>): Promise<void> {
    return guardNotification(ctx.trx, this.logger, 'notify', `${type} ${ctx.commandId} (tenant ${ctx.tenantId})`, fn);
  }

  private students(ctx: CommandContext, groupId: string): Promise<{ id: string }[]> {
    return ctx.trx
      .selectFrom('students')
      .select('id')
      .where('group_id', '=', groupId)
      .where('status', '=', 'active')
      .where('deleted_at', 'is', null)
      .orderBy('id')
      .execute();
  }

  /** Whether `date` is at least `days` before the tenant's today. */
  private async past(ctx: CommandContext, tz: string, now: Date, date: string, days: number): Promise<boolean> {
    const { rows } = await sql<{ past: boolean }>`select ${date}::date < ${tenantTodaySql(tz, now.toISOString())} - ${days}::int as past`.execute(ctx.trx);
    return rows[0].past;
  }

  private async onLog(ctx: CommandContext, p: { groupId: string; date: string; homework?: string | null }): Promise<void> {
    if (!p.homework) return;
    const voice = await this.notifications.voice(ctx.trx);
    const now = new Date(this.clock());
    if (await this.past(ctx, voice.timezone, now, p.date, BACKFILL_DAYS)) return;
    const row = await classDay(ctx.trx, p.groupId, p.date);
    if (!row?.homework) return;
    const rendered = copy.homeworkSet(voice, { date: p.date, homework: row.homework });
    for (const s of await this.students(ctx, p.groupId)) {
      await this.notifications.enqueue(
        ctx.trx,
        ctx.tenantId,
        {
          recipient: 'family',
          kind: 'homework_set',
          studentId: s.id,
          audience: 'both',
          rendered,
          data: { studentId: s.id, groupId: p.groupId, date: p.date },
          dedupeKey: `homework_set|${row.id}|${s.id}`,
        },
        now,
        voice,
      );
    }
  }

  private async onPlan(ctx: CommandContext, p: { groupId: string; date: string }, id: string): Promise<void> {
    const voice = await this.notifications.voice(ctx.trx);
    const now = new Date(this.clock());
    // Without a row the class is as the timetable says.
    const row: ClassDayRow | null = await classDay(ctx.trx, p.groupId, p.date);
    const change: ClassPlan = row ?? { plan: null, date: p.date, newDate: null, newTime: null, note: null };
    // The old day of a moved class may be behind us while the new one is ahead.
    if (await this.past(ctx, voice.timezone, now, change.newDate && change.newDate > p.date ? change.newDate : p.date, 0)) return;
    const told: Told = { plan: change.plan ?? '', date: change.date, newDate: change.newDate ?? '', newTime: change.newTime ?? '' };

    const students = await this.students(ctx, p.groupId);
    if (students.length === 0) return;
    const { rows: before } = await sql<{ student_id: string; data: Told; n: number }>`
      select distinct on (student_id) student_id, data, split_part(dedupe_key, '|', 3)::int as n
        from notifications
       where recipient = 'family' and tenant_id = ${ctx.tenantId} and student_id = any(${students.map((s) => s.id)}::uuid[])
         and kind = 'class_change' and dedupe_key like ${`class_change|${id}|%`}
       order by student_id, n desc`.execute(ctx.trx);
    const last = new Map(before.map((r) => [r.student_id, r]));

    for (const s of students) {
      const prev = last.get(s.id);
      if (!prev && change.plan === null) continue;
      if (prev && (['plan', 'newDate', 'newTime'] as const).every((k) => (prev.data[k] ?? '') === told[k])) continue;
      await this.notifications.enqueue(
        ctx.trx,
        ctx.tenantId,
        {
          recipient: 'family',
          kind: 'class_change',
          studentId: s.id,
          audience: 'both',
          rendered: copy.classChange(voice, change, (prev?.data.plan || null) as ClassPlan['plan']),
          data: { studentId: s.id, groupId: p.groupId, ...told },
          dedupeKey: `class_change|${id}|${(prev?.n ?? 0) + 1}|${s.id}`,
        },
        now,
        voice,
      );
    }
  }
}
