import { Day } from '@/components/marketing/day/Day';
import { Faq, FinalCta, Hero, OwnPage, Setup, Trust } from '@/components/marketing/HomeSections';
import { JsonLd } from '@/components/marketing/JsonLd';
import { SitePage } from '@/components/marketing/SitePage';
import { home } from '@/content/home';
import { appJsonLd, faqJsonLd, graph, organizationJsonLd, websiteJsonLd } from '@/lib/jsonld';
import { bandViewport, marketingMetadata, siteUrl } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({
  title: 'مدرِس | برنامج إدارة الدروس الخصوصية للمدرس ومساعدينه',
  description: home.hero.subtitle,
  path: '/',
  absoluteTitle: true,
  share: 'home',
});
export const viewport = bandViewport('green');

// The page stays static (cacheable). DEMO_SLUG is runtime config, so the demo button is a client island that asks
// /web-api/demo (see components/marketing/DemoCta.tsx); it is hidden when the slug is unset or invalid.
export default function HomePage() {
  const base = siteUrl();
  return (
    <SitePage accent="green">
      <JsonLd data={graph(organizationJsonLd(base), websiteJsonLd(base), appJsonLd(base, home.hero.subtitle), faqJsonLd(home.faq.items))} />
      <Hero hero={home.hero} />
      <Day day={home.day} />
      <Setup setup={home.setup} />
      <OwnPage page={home.page} />
      <Trust trust={home.trust} />
      <Faq faq={home.faq} />
      <FinalCta cta={home.finalCta} />
    </SitePage>
  );
}
