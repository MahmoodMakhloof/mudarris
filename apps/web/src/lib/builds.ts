// The app builds on offer, from /downloads/manifest.json (apps/tool/make_manifest.sh writes it, Caddy serves it).

export type Build = { version: string; file: string; sha256: string; bytes: number; updatedAt: string };
export type AppKey = 'teacher' | 'family';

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

/** The builds there are; an app without a usable one is left out. Never throws: no manifest means no builds yet. */
export async function fetchBuilds(): Promise<Partial<Record<AppKey, Build>>> {
  const m = await fetch('/downloads/manifest.json', { cache: 'no-store' })
    .then((r) => (r.ok ? r.json() : null))
    .catch(() => null);
  const out: Partial<Record<AppKey, Build>> = {};
  if (m && typeof m === 'object') {
    for (const key of ['teacher', 'family'] as const) {
      const b = (m as Record<string, unknown>)[key];
      if (valid(b)) out[key] = b;
    }
  }
  return out;
}

export const megabytes = (bytes: number) => (bytes / 1024 / 1024).toFixed(1);
