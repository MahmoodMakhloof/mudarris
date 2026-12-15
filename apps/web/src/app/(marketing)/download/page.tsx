import { CONTAINER } from '@/components/marketing/HomeSections';
import { DownloadCards } from '@/components/marketing/DownloadCards';
import { download } from '@/content/download';
import { marketingMetadata } from '@/lib/site';

export const dynamic = 'force-static';

export const metadata = marketingMetadata({ title: 'تحميل التطبيقات', description: download.lead, path: '/download' });

// Static shell; the builds come from /downloads/manifest.json in the browser (DownloadCards).
export default function DownloadPage() {
  return (
    <div className={`${CONTAINER} py-14 md:py-20`}>
      <h1 className="font-display text-[34px] leading-[1.25] font-bold md:text-[44px]">{download.title}</h1>
      <p className="mt-3 max-w-2xl text-[16px] leading-[1.8] text-text-muted">{download.lead}</p>
      <div className="mt-10">
        <DownloadCards />
      </div>
      <section className="mt-12 max-w-2xl" aria-labelledby="install-title">
        <h2 id="install-title" className="font-display text-[22px] leading-[1.4] font-bold">
          {download.installTitle}
        </h2>
        <ol className="mt-4 flex list-decimal flex-col gap-2 ps-6 text-[15px] leading-[1.8]">
          {download.installSteps.map((s) => (
            <li key={s}>{s}</li>
          ))}
        </ol>
        <p className="mt-4 text-[14px] text-text-muted">{download.installNote}</p>
      </section>
    </div>
  );
}
