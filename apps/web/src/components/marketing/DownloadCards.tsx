'use client';

import { useEffect, useState } from 'react';
import { Pill } from '@/components/ui/Pill';
import { download } from '@/content/download';
import { fetchBuilds, megabytes, type AppKey, type Build } from '@/lib/builds';
import { Icon } from './Icons';

const APPS: AppKey[] = ['teacher', 'family'];

export function DownloadCards() {
  // undefined = loading.
  const [builds, setBuilds] = useState<Partial<Record<AppKey, Build>> | undefined>(undefined);

  useEffect(() => {
    let live = true;
    void fetchBuilds().then((b) => {
      if (live) setBuilds(b);
    });
    return () => {
      live = false;
    };
  }, []);

  return (
    <ul className="grid gap-5 md:grid-cols-2" aria-busy={builds === undefined || undefined}>
      {APPS.map((key) => {
        const app = download.apps[key];
        const build = builds?.[key] ?? null;
        return (
          <li key={key} className="md-app flex flex-col rounded-[28px] border border-hairline bg-surface p-6 md:p-9">
            <div className="flex items-center gap-4">
              <span data-accent={app.accent} className="md-tile">
                <Icon name={app.icon} size={32} stroke={1.9} />
              </span>
              <h2>{app.name}</h2>
              {builds !== undefined && !build && (
                <span className="ms-auto">
                  <Pill tone="neutral">{download.soon}</Pill>
                </span>
              )}
            </div>
            <p className="mt-5 flex-1 text-[18px] leading-[1.8] text-text-muted">{app.body}</p>
            {builds === undefined && <p className="mt-6 text-[14px] text-text-muted">{download.loading}</p>}
            {build && (
              <div className="mt-6">
                <a
                  href={`/downloads/${build.file}`}
                  download
                  className="md-cta inline-flex w-full items-center justify-center bg-primary font-semibold text-on-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus"
                >
                  {`${download.button} ${app.name}`}
                </a>
                <dl className="mt-4 flex flex-wrap gap-x-6 gap-y-1 text-[13px] text-text-muted">
                  <div className="flex gap-1">
                    <dt>{download.version}:</dt>
                    <dd dir="ltr">{build.version}</dd>
                  </div>
                  <div className="flex gap-1">
                    <dt>{download.size}:</dt>
                    <dd>{`${megabytes(build.bytes)} ${download.sizeUnit}`}</dd>
                  </div>
                </dl>
                <details className="mt-3 text-[13px] text-text-muted">
                  <summary className="cursor-pointer">{download.checksum}</summary>
                  <code dir="ltr" className="mt-2 block break-all rounded-sm bg-bg p-2 text-start font-mono text-[12px]">
                    {build.sha256}
                  </code>
                </details>
              </div>
            )}
          </li>
        );
      })}
    </ul>
  );
}
