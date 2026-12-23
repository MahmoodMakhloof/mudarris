import Link from 'next/link';
import { notFound } from 'next/navigation';
import { AttendanceDemo } from '@/components/marketing/AttendanceDemo';
import { Faq, FinalCta, Tiles, TopBand } from '@/components/marketing/HomeSections';
import { Icon } from '@/components/marketing/Icons';
import { JsonLd } from '@/components/marketing/JsonLd';
import { SitePage } from '@/components/marketing/SitePage';
import { Button } from '@/components/ui/Button';
import { attendanceDemo, featurePage, featurePages, featurePagesCopy as copy } from '@/content/features';
import { home } from '@/content/home';
import { breadcrumbJsonLd, faqJsonLd, graph, organizationJsonLd } from '@/lib/jsonld';
import { bandViewport, marketingMetadata, siteUrl } from '@/lib/site';

export const dynamic = 'force-static';
export const dynamicParams = false;
export const generateStaticParams = () => featurePages.map((f) => ({ feature: f.slug }));

type Props = { params: Promise<{ feature: string }> };

export async function generateMetadata({ params }: Props) {
  const page = featurePage((await params).feature);
  if (!page) return {};
  return marketingMetadata({ title: page.metaTitle, description: page.description, path: `/features/${page.slug}`, share: page.slug });
}

export async function generateViewport({ params }: Props) {
  return bandViewport(featurePage((await params).feature)?.accent ?? 'green');
}

export default async function FeaturePage({ params }: Props) {
  const page = featurePage((await params).feature);
  if (!page) notFound();
  const base = siteUrl();
  const { accent } = page;
  return (
    <SitePage accent={accent}>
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
      <TopBand accent={accent} title={page.title} lead={page.lead} shot={{ name: page.shot, alt: page.alt }}>
        <Button native href="/signup" className="md-cta">
          {home.hero.primaryCta}
        </Button>
        <Button href="/download" kind="ghost" className="md-cta">
          {copy.download}
        </Button>
      </TopBand>

      <section className="md-part md-part--sheet" aria-labelledby="how-title">
        <div className="md-wrap">
          <h2 id="how-title">{page.blocksTitle}</h2>
          <Tiles points={page.blocks.map((b) => ({ ...b, accent }))} />
        </div>
      </section>

      {page.slug === 'attendance' && (
        <section className="md-part" aria-labelledby="demo-title">
          <div className="md-wrap md-try">
            <div>
              <h2 id="demo-title">{attendanceDemo.title}</h2>
              <p className="md-part__lead">{attendanceDemo.lead}</p>
            </div>
            <AttendanceDemo live={attendanceDemo} />
          </div>
        </section>
      )}

      <Faq faq={{ title: home.faq.title, items: page.faq }} />

      <nav aria-label={copy.others} className="md-others">
        {featurePages
          .filter((f) => f.slug !== page.slug)
          .map((f) => (
            <Link key={f.slug} href={`/features/${f.slug}`} prefetch={false} data-accent={f.accent}>
              <Icon name={f.icon} size={34} />
              {f.title}
            </Link>
          ))}
      </nav>
      <FinalCta cta={home.finalCta} />
    </SitePage>
  );
}
