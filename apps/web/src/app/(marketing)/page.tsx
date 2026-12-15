import { Faq, FamilyShowcase, Features, FinalCta, Hero, Pillars, Steps, Trust } from '@/components/marketing/HomeSections';
import { home } from '@/content/home';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({
  title: 'مدرّس — إدارة دروسك بفخامة تليق بيك',
  description: home.hero.subtitle,
  path: '/',
  absoluteTitle: true,
});

// The page stays static (cacheable). DEMO_SLUG is runtime config, so the demo button is a client island that asks
// /web-api/demo (see components/marketing/DemoCta.tsx); it is hidden when the slug is unset or invalid.
export default function HomePage() {
  return (
    <>
      <Hero hero={home.hero} />
      <Pillars pillars={home.pillars} />
      <Features features={home.features} />
      <Steps steps={home.steps} />
      <FamilyShowcase family={home.familyShowcase} />
      <Trust trust={home.trust} />
      <Faq faq={home.faq} />
      <FinalCta cta={home.finalCta} />
    </>
  );
}
