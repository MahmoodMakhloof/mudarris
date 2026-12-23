'use client';

import { useEffect, useState } from 'react';
import { Pill } from '@/components/ui/Pill';
import { download } from '@/content/download';
import { Icon } from './Icons';

type Build = { version: string; file: string; sha256: string; bytes: number; updatedAt: string };
type Manifest = { teacher?: Build; family?: Build };
type AppKey = keyof typeof download.apps;

const APPS: AppKey[] = ['teacher', 'family'];
// The file name becomes an href under /downloads/: allow plain .apk names only (no paths, no schemes).
const SAFE_FILE = /^[a-z0-9][a-z0-9._-]{0,100}\.apk$/i;
const SHA256 = /^[0-9a-f]{64}$/i;

function valid(b: unknown): b is Build {
  if (!b || typeof b !== 'object') return false;
  const x = b as Record<string, unknown>;
  return (
    typeof x.file === 'string' &&
    SAFE_FILE.test(x.file) &&
    !x.file.includes('..') &&
    typeof x.version === 'string' &&
    typeof x.sha256 === 'string' &&
    SHA256.test(x.sha256) &&
    typeof x.bytes === 'number' &&
    Number.isFinite(x.bytes) &&
    x.bytes > 0
  );
}

const mb = (bytes: number) => (bytes / 1024 / 1024).toFixed(1);

export function DownloadCards() {
  // undefined = loading; null = no manifest.
  const [manifest, setManifest] = useState<Manifest | null | undefined>(undefined);

  useEffect(() => {
    let live = true;
    fetch('/downloads/manifest.json', { cache: 'no-store' })
      .then((r) => (r.ok ? r.json() : null))
      .catch(() => null)
      .then((m: unknown) => {
        if (live) setManifest(m && typeof m === 'object' ? (m as Manifest) : null);
      });
    return () => {
      live = false;
    };
  }, []);

  return (
    <ul className="grid gap-5 md:grid-cols-2" aria-busy={manifest === undefined || undefined}>
      {APPS.map((key) => {
        const app = download.apps[key];
        const raw = manifest?.[key];
        const build = valid(raw) ? raw : null;
        return (
          <li key={key} className="md-app flex flex-col rounded-[28px] border border-hairline bg-surface p-6 md:p-9">
            <div className="flex items-center gap-4">
              <span data-accent={app.accent} className="md-tile">
                <Icon name={app.icon} size={32} stroke={1.9} />
              </span>
              <h2>{app.name}</h2>
              {manifest !== undefined && !build && (
                <span className="ms-auto">
                  <Pill tone="neutral">{download.soon}</Pill>
                </span>
              )}
            </div>
            <p className="mt-5 flex-1 text-[18px] leading-[1.8] text-text-muted">{app.body}</p>
            {manifest === undefined && <p className="mt-6 text-[14px] text-text-muted">{download.loading}</p>}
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
                    <dd>{`${mb(build.bytes)} ${download.sizeUnit}`}</dd>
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
