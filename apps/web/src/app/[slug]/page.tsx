import { createHash } from 'node:crypto';
import type { Metadata } from 'next';
import { TeacherPageView } from '@/components/teacher-page/TeacherPageView';
import { gradeLabel } from '@/lib/labels';
import { loadPublicPage, serializeJsonLd, teacherJsonLd, teacherName, type PublicPage } from '@/lib/public-page';
import { siteUrl } from '@/lib/site';

// ISR: rendered on first request, then cached 60 s (and on-demand via the `teacher:<slug>` tag, Task 14).
export const revalidate = 60;
export const dynamicParams = true;
export function generateStaticParams(): { slug: string }[] {
  return [];
}

type Props = { params: Promise<{ slug: string }> };

/** Changes whenever the page data does, so share caches refetch the OG image. */
export const ogVersion = (p: Pick<PublicPage, 'updatedAt'>) => createHash('sha1').update(p.updatedAt).digest('hex').slice(0, 8);

function description(p: PublicPage): string {
  if (p.slogan?.trim()) return p.slogan.trim();
  const grades = p.gradesTaught.map(gradeLabel).filter(Boolean).join('، ');
  return [p.subjects.join('، '), grades].filter(Boolean).join(' — ');
}

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const page = await loadPublicPage((await params).slug);
  const title = teacherName(page);
  const desc = description(page);
  const path = `/${page.slug}`;
  const image = `/og/${page.slug}?v=${ogVersion(page)}`;
  return {
    title,
    description: desc,
    alternates: { canonical: path },
    openGraph: { title, description: desc, url: path, siteName: 'مدرِس', locale: 'ar_EG', type: 'profile', images: [image] },
    twitter: { card: 'summary_large_image', title, description: desc, images: [image] },
  };
}

export default async function TeacherPage({ params }: Props) {
  const page = await loadPublicPage((await params).slug);
  return (
    <>
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: serializeJsonLd(teacherJsonLd(page, siteUrl())) }} />
      <TeacherPageView page={page} />
    </>
  );
}
