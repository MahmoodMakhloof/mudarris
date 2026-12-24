import { Injectable, OnModuleInit } from '@nestjs/common';
import { z } from 'zod';
import { canonicalEgyptPhone, canonicalInstapay, GRADES } from '../common/egypt';
import { stripBidiControls } from '../common/text';
import { Permission } from '../permissions/permission.enum';
import { CommandRegistry } from '../sync/commands/command.registry';
import { CommandRejection } from '../sync/commands/command.types';
import { FeedRegistry } from '../sync/feed.registry';
import { ACCENTS } from './accents';
import { BILLING_FIELDS, ProfileService } from './profile.service';
import { GENDER_OF_HONORIFIC, splitTeacherName } from './teacher-name';

export { ACCENTS };

const TIMEZONES = new Set<string>(Intl.supportedValuesOf('timeZone'));

const text = (max: number) => z.string().overwrite(stripBidiControls).trim().max(max);

/** A string in its one stored form, or null to clear it. */
const canonical = (form: (v: string) => string | null, message: string) =>
  z
    .string()
    .max(200)
    .nullable()
    .transform((v, ctx) => {
      if (v === null) return null;
      const c = form(v);
      if (c === null) ctx.addIssue({ code: 'custom', message });
      return c;
    });

const fieldsSchema = z
  .object({
    displayName: text(200).min(1),
    honorific: z.enum(['mister', 'ustaz', 'miss', 'ustaza']),
    gender: z.enum(['male', 'female']),
    subjects: z.array(text(60).min(1)).max(30),
    gradesTaught: z.array(z.enum(GRADES)).max(GRADES.length),
    timezone: z.string().refine((z) => TIMEZONES.has(z), 'unknown time zone'),
    currency: z.literal('EGP'),
    contactPhone: canonical(canonicalEgyptPhone, 'must be an Egyptian mobile number'),
    payWallet: canonical(canonicalEgyptPhone, 'must be an Egyptian mobile number'),
    payInstapay: canonical(canonicalInstapay, 'must be an InstaPay address, mobile or link'),
    slogan: text(200).nullable(),
    bio: text(2000).nullable(),
    registrationOpen: z.boolean(),
    accent: z.enum(ACCENTS),
    pageShowSchedule: z.boolean(),
    dailySummaryEnabled: z.boolean(),
    dailySummaryHour: z.number().int().min(0).max(23),
    quietHoursStart: z.number().int().min(0).max(23).nullable(),
    quietHoursEnd: z.number().int().min(0).max(23).nullable(),
    feeReminders: z.boolean(),
    billingMode: z.enum(['monthly', 'per_session']),
    billDay: z.number().int().min(1).max(28),
    halfMonthThreshold: z.number().int().min(1).max(28),
    graceDays: z.number().int().min(0).max(27),
    // numeric(5,2): more than 2 decimals would be silently rounded by Postgres, so reject instead.
    siblingDiscountPercent: z
      .number()
      .min(0)
      .max(100)
      .refine((n) => /^\d+(\.\d{1,2})?$/.test(String(n)), 'at most 2 decimal places'),
    exemptionReasons: z
      .array(z.object({ key: z.string().regex(/^[a-z0-9_]{1,32}$/), label: text(100).min(1) }).strict())
      .max(50)
      .refine((a) => new Set(a.map((r) => r.key)).size === a.length, 'exemption keys must be unique'),
  })
  .partial()
  .strict()
  .refine((f) => Object.values(f).some((v) => v !== undefined), 'at least one field is required');

const patchSchema = z.object({ fields: fieldsSchema }).strict();

const COLUMNS = {
  displayName: 'display_name',
  honorific: 'honorific',
  gender: 'gender',
  subjects: 'subjects',
  gradesTaught: 'grades_taught',
  timezone: 'timezone',
  currency: 'currency',
  contactPhone: 'contact_phone',
  payWallet: 'pay_wallet',
  payInstapay: 'pay_instapay',
  slogan: 'slogan',
  bio: 'bio',
  registrationOpen: 'registration_open',
  accent: 'accent',
  pageShowSchedule: 'page_show_schedule',
  dailySummaryEnabled: 'daily_summary_enabled',
  dailySummaryHour: 'daily_summary_hour',
  quietHoursStart: 'quiet_hours_start',
  quietHoursEnd: 'quiet_hours_end',
  feeReminders: 'fee_reminders',
  ...BILLING_FIELDS,
} as const;

/** profile.patch command + the `teacher_profiles` feed entity (id = tenant id). */
@Injectable()
export class ProfileCommands implements OnModuleInit {
  constructor(
    private readonly commands: CommandRegistry,
    private readonly feed: FeedRegistry,
    private readonly profile: ProfileService,
  ) {}

  onModuleInit(): void {
    this.feed.register({ entity: 'teacher_profiles', permission: null, load: (trx, ids) => this.profile.loadProfiles(trx, ids) });
    this.commands.register({
      type: 'profile.patch',
      permission: Permission.ManageSettings,
      schema: patchSchema,
      apply: async (ctx, { fields }) => {
        const cur = await ctx.trx
          .selectFrom('teacher_profiles')
          .selectAll()
          .where('tenant_id', '=', ctx.tenantId)
          .executeTakeFirst();
        if (!cur) throw new CommandRejection('not_found', 'Profile not found');
        // Whoever changes these changes whose pocket the fees go to.
        if ((fields.payWallet !== undefined || fields.payInstapay !== undefined) && ctx.actor.role !== 'owner') {
          throw new CommandRejection('forbidden', 'Only the owner says where the fees are sent');
        }

        // A title typed into the name («أ. سامي», «مستر أحمد») belongs to `honorific`: it is taken off the stored
        // name, and a recognised title word is adopted as the honorific unless this patch sets one itself.
        const typedName = fields.displayName !== undefined ? splitTeacherName(fields.displayName) : undefined;
        const adopted = fields.honorific === undefined && fields.gender === undefined ? typedName?.honorific : undefined;
        const honorific = fields.honorific ?? adopted ?? cur.honorific;
        const gender = fields.gender ?? (adopted ? GENDER_OF_HONORIFIC[adopted] : cur.gender);
        if ((honorific === 'mister' || honorific === 'ustaz') !== (gender === 'male')) {
          throw new CommandRejection('validation_failed', 'honorific and gender do not match');
        }
        // Quiet hours are checked on the merged row (as the quiet_hours_pair CHECK): both null or both set, and different.
        // `undefined` = not sent (keep the stored value); an explicit null clears it.
        const quietStart = fields.quietHoursStart !== undefined ? fields.quietHoursStart : cur.quiet_hours_start;
        const quietEnd = fields.quietHoursEnd !== undefined ? fields.quietHoursEnd : cur.quiet_hours_end;
        if ((quietStart === null) !== (quietEnd === null) || (quietStart !== null && quietStart === quietEnd)) {
          throw new CommandRejection('validation_failed', 'quiet hours need both a start and an end, and they must differ');
        }

        const set: Record<string, unknown> = {};
        for (const [key, col] of Object.entries(COLUMNS)) {
          const v = fields[key as keyof typeof fields];
          if (v === undefined) continue;
          set[col] = col === 'exemption_reasons' ? JSON.stringify(v) : v;
        }
        if (typedName) set.display_name = typedName.name;
        if (adopted) {
          set.honorific = adopted;
          set.gender = GENDER_OF_HONORIFIC[adopted];
        }
        const updated = await ctx.trx
          .updateTable('teacher_profiles')
          .set(set)
          .where('tenant_id', '=', ctx.tenantId)
          .returning(['billing_mode', 'bill_day', 'half_month_threshold', 'grace_days', 'sibling_discount_percent', 'exemption_reasons', 'pay_wallet', 'pay_instapay'])
          .executeTakeFirstOrThrow();

        const before: Record<string, unknown> = {};
        const after: Record<string, unknown> = {};
        for (const [key, col] of Object.entries(BILLING_FIELDS)) {
          if (fields[key as keyof typeof fields] === undefined) continue;
          const b = cur[col];
          const a = updated[col];
          if (JSON.stringify(b) !== JSON.stringify(a)) {
            before[key] = b;
            after[key] = a;
          }
        }
        if (Object.keys(after).length > 0) {
          await ctx.audit.record(ctx.trx, {
            tenantId: ctx.tenantId,
            actorType: 'staff',
            actorId: ctx.actor.sub,
            action: 'settings.billing_rules_changed',
            entity: 'teacher_profile',
            entityId: ctx.tenantId,
            data: { before, after },
          });
        }
        const payTo = (p: { pay_wallet: string | null; pay_instapay: string | null }) => ({ wallet: p.pay_wallet, instapay: p.pay_instapay });
        const was = payTo(cur), now = payTo(updated);
        if (was.wallet !== now.wallet || was.instapay !== now.instapay) {
          await ctx.audit.record(ctx.trx, {
            tenantId: ctx.tenantId,
            actorType: 'staff',
            actorId: ctx.actor.sub,
            action: 'settings.pay_to_changed',
            entity: 'teacher_profile',
            entityId: ctx.tenantId,
            data: { before: was, after: now },
          });
        }
        return { entityId: ctx.tenantId };
      },
    });
  }
}
