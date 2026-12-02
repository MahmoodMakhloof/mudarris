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

const SLUG = /^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$/;

export default function HomePage() {
  // DEMO_SLUG is read at build time; the demo CTA is hidden when it is unset or not a valid slug.
  const demo = process.env.DEMO_SLUG?.trim().toLowerCase() ?? '';
  return (
    <>
      <Hero hero={home.hero} demoSlug={SLUG.test(demo) ? demo : null} />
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
