import { Inject, Injectable } from '@nestjs/common';
import { Kysely, sql, type Transaction } from 'kysely';
import { apiError } from '../common/api-error';
import { CLOCK, type Clock } from '../common/clock';
import { KYSELY } from '../db/kysely';
import type { DB } from '../db/schema';
import { SLUG_RE } from '../settings/profile.service';
import { withTenant } from '../tenancy/with-tenant';
import { publicPageView, type PublicMovedView, type PublicPageView } from './public-page.view';

/** Upper bound of GET /public/sitemap (one sitemap file holds at most 50 000 URLs). */
export const SITEMAP_MAX = 50_000;
/** Tenants read at once while building the sitemap. */
const SITEMAP_CONCURRENCY = 4;
/** How long a built sitemap is served from memory. */
export const SITEMAP_TTL_MS = 10 * 60_000;

type Sitemap = { pages: { slug: string; updatedAt: string }[] };

const notFound = () => apiError(404, 'not_found', 'Teacher page not found');

/** Reads of the public teacher page (mudarris.online/<slug>) and the sitemap. */
@Injectable()
export class PublicPageService {
  /** The last built sitemap (per process) and the in-flight build that every concurrent caller shares. */
  private cached: { at: number; value: Sitemap } | null = null;
  private inflight: Promise<Sitemap> | null = null;

  constructor(
    @Inject(KYSELY) private readonly db: Kysely<DB>,
    @Inject(CLOCK) private readonly clock: Clock,
  ) {}

  /**
   * The page of the tenant whose current slug is `slug`; `{kind:'moved'}` for an old slug of a tenant
   * that still has a current one (any age: the redirect outlives the 90-day hold); else 404.
   * Slug resolution reads the global `tenants` / `tenant_slug_history` tables; tenant data goes through RLS.
   */
  async page(slug: string): Promise<PublicPageView | PublicMovedView> {
    if (!SLUG_RE.test(slug)) throw notFound();
    const t = await this.db.selectFrom('tenants').select(['id', 'status']).where('slug', '=', slug).executeTakeFirst();
    if (!t) {
      const moved = await this.db
        .selectFrom('tenant_slug_history as h')
        .innerJoin('tenants as t', 't.id', 'h.owner_tenant_id')
        .select('t.slug')
        .where('h.old_slug', '=', slug)
        .where('t.slug', 'is not', null)
        .executeTakeFirst();
      if (!moved?.slug) throw notFound();
      return { kind: 'moved', slug: moved.slug };
    }
    const view = await withTenant(this.db, t.id, async (trx) => {
      const p = await trx.selectFrom('teacher_profiles').selectAll().where('tenant_id', '=', t.id).executeTakeFirst();
      if (!p) return null;
      const links = await trx
        .selectFrom('teacher_links')
        .select(['platform', 'url'])
        .where('tenant_id', '=', t.id)
        .orderBy('sort_order')
        .orderBy('platform')
        .execute();
      const groups = p.page_show_schedule
        ? await trx
            .selectFrom('groups')
            .select(['name', 'subject', 'grade_year', 'is_online', 'schedule'])
            .where('tenant_id', '=', t.id)
            .where('status', '=', 'active')
            .orderBy('sort_order')
            .orderBy('name')
            .execute()
        : [];
      const at = (await this.updatedAt(trx, t.id)) ?? new Date(p.updated_at);
      return publicPageView(slug, p, t.status === 'suspended', links, groups, at);
    });
    if (!view) throw notFound();
    return view;
  }

  /**
   * Every listed page: a non-null slug and a tenant that is not suspended, by slug, at most SITEMAP_MAX.
   * Memoised for SITEMAP_TTL_MS and single-flight: the build opens one transaction per tenant, so concurrent
   * callers await the same build instead of each starving the pool.
   */
  sitemap(): Promise<Sitemap> {
    const now = this.clock();
    if (this.cached && now - this.cached.at < SITEMAP_TTL_MS) return Promise.resolve(this.cached.value);
    this.inflight ??= this.buildSitemap()
      .then((value) => {
        this.cached = { at: this.clock(), value };
        return value;
      })
      .finally(() => {
        this.inflight = null;
      });
    return this.inflight;
  }

  private async buildSitemap(): Promise<Sitemap> {
    const tenants = await this.db
      .selectFrom('tenants')
      .select(['id', 'slug'])
      .where('slug', 'is not', null)
      .where('status', '<>', 'suspended')
      .orderBy('slug')
      .limit(SITEMAP_MAX)
      .execute();
    const pages: ({ slug: string; updatedAt: string } | null)[] = new Array(tenants.length).fill(null);
    // Per-tenant RLS reads in small parallel batches; the web caches the result (revalidate 3600 s).
    for (let i = 0; i < tenants.length; i += SITEMAP_CONCURRENCY) {
      await Promise.all(
        tenants.slice(i, i + SITEMAP_CONCURRENCY).map(async (t, j) => {
          const at = await withTenant(this.db, t.id, (trx) => this.updatedAt(trx, t.id));
          // A tenant without a profile has no page to list.
          if (at) pages[i + j] = { slug: t.slug!, updatedAt: at.toISOString() };
        }),
      );
    }
    return { pages: pages.filter((p) => p !== null) };
  }

  /** max(updated_at) over the tenant's profile, links and groups (greatest() skips the nulls of empty sets). */
  private async updatedAt(trx: Transaction<DB>, tenantId: string): Promise<Date | null> {
    const r = await sql<{ at: Date | string | null }>`
      select greatest(
        (select updated_at from teacher_profiles where tenant_id = ${tenantId}),
        (select max(updated_at) from teacher_links where tenant_id = ${tenantId}),
        (select max(updated_at) from groups where tenant_id = ${tenantId})
      ) as at`.execute(trx);
    const at = r.rows[0]?.at;
    return at === null || at === undefined ? null : new Date(at);
  }
}
