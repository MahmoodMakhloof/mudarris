import { DownloadCards } from '@/components/marketing/DownloadCards';
import { TopBand } from '@/components/marketing/HomeSections';
import { SitePage } from '@/components/marketing/SitePage';
import { download } from '@/content/download';
import { bandViewport, marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: 'تحميل التطبيقات', description: download.lead, path: '/download' });
export const viewport = bandViewport('green');

// Static shell; the builds come from /downloads/manifest.json in the browser (DownloadCards).
export default function DownloadPage() {
  return (
    <SitePage accent="green">
      <TopBand accent="green" title={download.title} lead={download.lead} />
      <div className="md-part">
        <div className="md-wrap">
          <DownloadCards />
          <section className="mt-16 max-w-3xl" aria-labelledby="install-title">
            <h2 id="install-title">{download.installTitle}</h2>
            <ol className="mt-6 flex list-decimal flex-col gap-3 ps-6 text-[18px] leading-[1.8]">
              {download.installSteps.map((s) => (
                <li key={s}>{s}</li>
              ))}
            </ol>
            <p className="mt-6 text-[16px] text-text-muted">{download.installNote}</p>
          </section>
        </div>
      </div>
    </SitePage>
  );
}
