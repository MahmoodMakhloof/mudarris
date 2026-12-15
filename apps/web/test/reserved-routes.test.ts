import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const APP = join(__dirname, '../src/app');
const RESERVED = new Set<string>(
  JSON.parse(readFileSync(join(__dirname, '../../api/src/settings/reserved-slugs.json'), 'utf8')) as string[],
);

/** Top-level URL segments: directories under src/app, descending through (group) folders. */
function topLevelSegments(dir: string): string[] {
  const out: string[] = [];
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (!e.isDirectory()) continue;
    if (e.name.startsWith('_') || e.name.startsWith('@')) continue; // private folders, parallel-route slots
    if (e.name.startsWith('(') && e.name.endsWith(')')) out.push(...topLevelSegments(join(dir, e.name)));
    else if (e.name === '[slug]') continue;
    else out.push(e.name);
  }
  return out;
}

describe('reserved routes', () => {
  it('finds at least the healthz segment', () => {
    expect(topLevelSegments(APP)).toContain('healthz');
  });

  it('every top-level route segment of src/app is a reserved slug', () => {
    const missing = topLevelSegments(APP).filter((s) => !RESERVED.has(s));
    expect(missing).toEqual([]);
  });
});
