import { Faq, FamilyShowcase, Features, FinalCta, Hero, LiveAttendance, Showcase, Steps, Trust } from '@/components/marketing/HomeSections';
import { JsonLd } from '@/components/marketing/JsonLd';
import { home } from '@/content/home';
import { appJsonLd, faqJsonLd, graph, organizationJsonLd, websiteJsonLd } from '@/lib/jsonld';
import { marketingMetadata, siteUrl } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({
  title: 'مدرّس | برنامج إدارة الدروس الخصوصية والسنتر',
  description: home.hero.subtitle,
  path: '/',
  absoluteTitle: true,
});

// The page stays static (cacheable). DEMO_SLUG is runtime config, so the demo button is a client island that asks
// /web-api/demo (see components/marketing/DemoCta.tsx); it is hidden when the slug is unset or invalid.
export default function HomePage() {
  const base = siteUrl();
  return (
    <>
      <JsonLd data={graph(organizationJsonLd(base), websiteJsonLd(base), appJsonLd(base, home.hero.subtitle), faqJsonLd(home.faq.items))} />
      <Hero hero={home.hero} />
      <LiveAttendance live={home.live} />
      <Showcase showcase={home.showcase} />
      <Features features={home.features} />
      <Steps steps={home.steps} />
      <FamilyShowcase family={home.family} />
      <Trust trust={home.trust} />
      <Faq faq={home.faq} />
      <FinalCta cta={home.finalCta} />
    </>
  );
}
