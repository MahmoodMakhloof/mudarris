import { Inject, Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { z } from 'zod';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { canonicalEgyptPhone, GRADES } from '../common/egypt';
import { newId } from '../common/ids';
import { stripBidiControls } from '../common/text';
import { zUuid } from '../common/uuid';
import { parseBody } from '../common/validate';
import { ENV, type Env } from '../config/env.module';
import { ConsentService } from '../consent/consent.service';
import { guardianName } from '../consent/guardian-name';
import { KYSELY } from '../db/kysely';
import { copy } from '../notifications/copy';
import { NotificationService } from '../notifications/notification.service';
import type { DB } from '../db/schema';
import { publicGroups } from '../public/public-groups';
import { RateLimiter, rateLimited } from '../rate-limit/rate-limiter';
import { SyncWriter } from '../sync/sync-writer';
import { withTenant } from '../tenancy/with-tenant';
import { ipBucket } from './ip-bucket';
import { signFormToken, verifyFormToken } from './form-token';
import { TURNSTILE_VERIFIER, type TurnstileVerifier } from './turnstile';

export const MAX_PENDING_PER_PARENT_PHONE = 5;

const phone = z.string().transform((s, ctx) => {
  const p = canonicalEgyptPhone(s);
  if (!p) ctx.addIssue({ code: 'custom', message: 'must be an Egyptian mobile number' });
  return p as string;
});

/** Length in code points, matching Postgres char_length. */
const cpLen = (min: number, max: number) =>
  z.string().refine((s) => [...s].length >= min && [...s].length <= max, `must be ${min}-${max} characters`);

const spaces = (s: string) => stripBidiControls(s).trim().replace(/\s+/g, ' ');

const submitSchema = z.object({
  name: z.string().transform(spaces).pipe(cpLen(5, 80)),
  gradeYear: z.enum(GRADES),
  phone: z.union([phone, z.literal('').transform(() => null), z.null()]).optional(),
  parentPhone: phone,
  areaName: z.string().transform(spaces).pipe(cpLen(2, 60)),
  exemptionReason: z.string().overwrite(stripBidiControls).trim().max(100).nullable().optional(),
  groupId: zUuid.nullish(),
  // Only while guardians are asked (0043): who agrees, and to which text.
  guardianName: guardianName.nullish(),
  consentVersion: z.number().int().min(1).nullish(),
  formToken: z.string().max(512),
  website: z.string().max(500).nullish(),
  turnstileToken: z.string().max(4096).nullish(),
});

const RECEIVED = { status: 'received' } as const;

@Injectable()
export class RegistrationsService {
  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(ENV) private readonly env: Env,
    @Inject(CLOCK) private readonly clock: Clock,
    @Inject(TURNSTILE_VERIFIER) private readonly turnstile: TurnstileVerifier,
    private readonly limiter: RateLimiter,
    private readonly writer: SyncWriter,
    private readonly notifications: NotificationService,
    private readonly consent: ConsentService,
  ) {}

  /** Slug -> tenant id (the tenants table is global, outside RLS); null when unknown. */
  private async resolveTenant(slug: string): Promise<{ id: string; status: string } | null> {
    if (slug.length > 64) return null;
    const t = await this.db.selectFrom('tenants').select(['id', 'status']).where('slug', '=', slug).executeTakeFirst();
    return t ?? null;
  }

  /**
   * The profile of an open registration page; 404 when the slug is unknown, registration is closed
   * or the tenant is suspended (same answer, so a suspension is not observable from outside).
   */
  private async openProfile(slug: string) {
    const tenant = await this.resolveTenant(slug);
    const tenantId = tenant && tenant.status !== 'suspended' ? tenant.id : null;
    const profile = tenantId
      ? await withTenant(this.db, tenantId, (trx) =>
          trx
            .selectFrom('teacher_profiles')
            .select(['registration_open', 'grades_taught', 'exemption_reasons', 'page_show_schedule'])
            .where('tenant_id', '=', tenantId)
            .executeTakeFirst()
            .then(
              async (p) =>
                p && {
                  ...p,
                  consent: await this.consent.rules(trx),
                  groups: p.page_show_schedule ? await publicGroups(trx, tenantId) : [],
                },
            ),
        )
      : undefined;
    if (!tenantId || !profile || !profile.registration_open)
      throw apiError(404, 'not_found', 'Registration page not found');
    const { asked, version, text } = profile.consent;
    return {
      tenantId,
      gradesTaught: profile.grades_taught,
      exemptionReasons: profile.exemption_reasons,
      consent: asked ? { version, text } : null,
      groups: profile.groups,
    };
  }

  async form(slug: string) {
    const p = await this.openProfile(slug);
    return {
      formToken: signFormToken(this.env.FORM_TOKEN_SECRET, p.tenantId, this.clock()),
      gradeYears: p.gradesTaught.length ? GRADES.filter((g) => p.gradesTaught.includes(g)) : [...GRADES],
      exemptionReasons: p.exemptionReasons,
      turnstileSiteKeyRequired: this.env.TURNSTILE_ENABLED,
      consent: p.consent,
      groups: p.groups,
    };
  }

  async submit(slug: string, rawBody: unknown, ip: string) {
    if (await this.limiter.hit(`reg:ip:${ipBucket(ip)}`, 5, 10 * 60_000))
      throw rateLimited('Too many registrations from this address');
    const p = await this.openProfile(slug);

    const b = parseBody(submitSchema, rawBody);
    if (p.gradesTaught.length && !p.gradesTaught.includes(b.gradeYear)) {
      throw apiError(400, 'validation_failed', 'gradeYear: not offered by this teacher');
    }
    if (b.exemptionReason && !p.exemptionReasons.some((r) => r.key === b.exemptionReason)) {
      throw apiError(400, 'validation_failed', 'exemptionReason: unknown reason');
    }

    if (p.consent) {
      if (!b.guardianName) throw apiError(400, 'validation_failed', 'guardianName: required');
      if (b.consentVersion == null) throw apiError(400, 'validation_failed', 'consentVersion: required');
      // The text changed while the form was open: it is read again before anybody agrees to it.
      if (b.consentVersion !== p.consent.version) throw apiError(409, 'consent_changed', 'The consent text has changed');
    }

    const tokenStatus = verifyFormToken(this.env.FORM_TOKEN_SECRET, b.formToken, p.tenantId, this.clock());
    if (tokenStatus === 'invalid' || tokenStatus === 'expired')
      throw apiError(400, 'validation_failed', 'formToken: invalid or expired');

    if (this.env.TURNSTILE_ENABLED && !(b.turnstileToken && (await this.turnstile.verify(b.turnstileToken, ip)))) {
      throw apiError(403, 'captcha_failed', 'Captcha verification failed');
    }

    // Bots (honeypot, too-fast fill) get the same answer as real submissions.
    if (b.website || tokenStatus === 'too_fast') return RECEIVED;

    const nameNorm = b.name.toLowerCase();
    // The group he asks for, while the page shows it for that grade. A request is never refused over it.
    const group = p.groups.find((g) => g.id === b.groupId && g.gradeYear === b.gradeYear) ?? null;
    const outcome = await this.writer
      .run(p.tenantId, async (trx) => {
        const dup = await trx
          .selectFrom('pending_registrations')
          .select('id')
          .where('parent_phone', '=', b.parentPhone)
          .where('name_norm', '=', nameNorm)
          .executeTakeFirst();
        if (dup) {
          // Sent again with a group: he changed his mind about the time.
          if (group)
            await trx
              .updateTable('pending_registrations')
              .set({ grade_year: b.gradeYear, group_id: group.id })
              .where('id', '=', dup.id)
              .execute();
          return 'duplicate' as const;
        }
        const waiting = await trx
          .selectFrom('pending_registrations')
          .select((eb) => eb.fn.countAll<string>().as('n'))
          .where('parent_phone', '=', b.parentPhone)
          .executeTakeFirstOrThrow();
        if (Number(waiting.n) >= MAX_PENDING_PER_PARENT_PHONE) return 'too_many' as const;
        // Only rows actually created count against the tenant's hourly budget (bots/duplicates never do).
        if (await this.limiter.hit(`reg:t:${p.tenantId}`, 60, 3600_000)) return 'limited' as const;
        const id = newId();
        await trx
          .insertInto('pending_registrations')
          .values({
            id,
            tenant_id: p.tenantId,
            name: b.name,
            name_norm: nameNorm,
            grade_year: b.gradeYear,
            phone: b.phone ?? null,
            parent_phone: b.parentPhone,
            area_name: b.areaName,
            exemption_reason: b.exemptionReason || null,
            group_id: group?.id ?? null,
            guardian_name: p.consent ? b.guardianName : null,
            consent_version: p.consent?.version ?? null,
          })
          .execute();
        // Staff alert in the same transaction: a failure rolls the registration back (500, or 400 for a
        // 23514 below); this public route has nothing queued client-side to lose.
        await this.notifications.enqueue(
          trx,
          p.tenantId,
          {
            recipient: 'staff',
            kind: 'pending_registration',
            rendered: copy.pendingRegistration({ name: b.name, gradeYear: b.gradeYear, group: group?.name ?? null }),
            data: { registrationId: id },
            dedupeKey: `pending_registration|${id}`,
          },
          new Date(this.clock()),
        );
        return 'created' as const;
      })
      .catch((err: unknown) => {
        // A CHECK violation on this anonymous route is bad input, never a 500.
        if ((err as { code?: string }).code === '23514')
          throw apiError(400, 'validation_failed', 'invalid registration data');
        throw err;
      });
    if (outcome.result === 'limited') throw rateLimited('Too many registrations for this page');
    if (outcome.result === 'too_many')
      throw apiError(422, 'too_many_pending', 'Too many waiting registrations for this parent phone');
    return RECEIVED;
  }
}
