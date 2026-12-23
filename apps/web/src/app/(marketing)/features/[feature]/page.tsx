import Link from 'next/link';
import { notFound } from 'next/navigation';
import { AppShot } from '@/components/marketing/AppShot';
import { CONTAINER, Faq, FinalCta } from '@/components/marketing/HomeSections';
import { Icon } from '@/components/marketing/Icons';
import { JsonLd } from '@/components/marketing/JsonLd';
import { Button } from '@/components/ui/Button';
import { featurePage, featurePages } from '@/content/features';
import { home } from '@/content/home';
import { breadcrumbJsonLd, faqJsonLd, graph, organizationJsonLd } from '@/lib/jsonld';
import { marketingMetadata, siteUrl } from '@/lib/site';

export const dynamic = 'force-static';
export const dynamicParams = false;
export const generateStaticParams = () => featurePages.map((f) => ({ feature: f.slug }));

type Props = { params: Promise<{ feature: string }> };

export async function generateMetadata({ params }: Props) {
  const page = featurePage((await params).feature);
  if (!page) return {};
  return marketingMetadata({ title: page.metaTitle, description: page.description, path: `/features/${page.slug}` });
}

export default async function FeaturePage({ params }: Props) {
  const page = featurePage((await params).feature);
  if (!page) notFound();
  const base = siteUrl();
  const others = featurePages.filter((f) => f.slug !== page.slug);
  return (
    <>
      <JsonLd
        data={graph(
          organizationJsonLd(base),
          breadcrumbJsonLd(base, [
            { name: 'الرئيسية', path: '/' },
            { name: page.title, path: `/features/${page.slug}` },
          ]),
          faqJsonLd(page.faq),
        )}
      />
      <div className="overflow-hidden" style={{ background: `var(--md-${page.section}-soft)` }}>
        <div className={`${CONTAINER} grid items-center gap-10 pt-12 md:grid-cols-2 md:pt-0`}>
          <div className="md:py-20">
            <h1 className="text-[34px] leading-[1.35] font-bold text-balance md:text-[46px]">{page.title}</h1>
            <p className="mt-4 max-w-[42ch] text-[17px] leading-[1.85]">{page.lead}</p>
            <div className="mt-8 flex flex-wrap gap-3">
              <Button native href="/signup" className="min-h-12 px-6">
                {home.hero.primaryCta}
              </Button>
              <Button href="/download" kind="ghost" className="min-h-12 px-6">
                حمّل التطبيق
              </Button>
            </div>
          </div>
          <div className="mx-auto h-[400px] w-full max-w-[290px] md:h-[540px] md:max-w-[310px] md:pt-14">
            <AppShot shot={page.shot} alt={page.alt} eager />
          </div>
        </div>
      </div>

      <div className={`${CONTAINER} grid gap-x-14 gap-y-10 py-16 md:grid-cols-2 md:py-24`}>
        {page.blocks.map((b) => (
          <section key={b.title} className="flex gap-4">
            <span className="mt-0.5 shrink-0" style={{ color: `var(--md-${page.section})` }}>
              <Icon name="check" size={26} />
            </span>
            <div>
              <h2 className="text-[21px] leading-[1.4] font-bold">{b.title}</h2>
              <p className="mt-2 text-[16px] leading-[1.85] text-text-muted">{b.body}</p>
            </div>
          </section>
        ))}
      </div>

      <Faq faq={{ title: home.faq.title, items: page.faq }} />

      <nav aria-label="مميزات تانية" className={`${CONTAINER} py-14`}>
        <h2 className="text-[22px] font-bold">شوف كمان</h2>
        <ul className="mt-5 grid gap-3 md:grid-cols-3">
          {others.map((f) => (
            <li key={f.slug}>
              <Link href={`/features/${f.slug}`} className="flex h-full min-h-20 items-center rounded-card p-5 text-[17px] leading-[1.5] font-bold" style={{ background: `var(--md-${f.section}-soft)`, color: `var(--md-${f.section})` }}>
                {f.title}
              </Link>
            </li>
          ))}
        </ul>
      </nav>
      <FinalCta cta={home.finalCta} />
    </>
  );
}
