import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { compile } from '@tailwindcss/node';
import { describe, expect, it } from 'vitest';

// Guards against dead utilities (Tailwind 4.1 has no `inline-size-*` / `min-block-size-*`: they compile to nothing).
// Every class-like token in src/ must either be a custom `md-*` class from globals.css or compile to real CSS.

const WEB = join(__dirname, '..');
const SRC = join(WEB, 'src');

function files(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = join(dir, e.name);
    if (e.isDirectory()) return files(p);
    return /\.tsx$/.test(e.name) ? [p] : [];
  });
}

// Hyphenated string literals in ui/ that are not classes.
const NOT_CLASSES = new Set(['aria-describedby', 'en-US']);

const escapeClass = (c: string) => c.replace(/[^\w-]/g, '\\$&');

function classTokens(): Map<string, string> {
  const out = new Map<string, string>(); // token -> first file
  const add = (list: string, f: string) => {
    for (const t of list.replace(/\$\{[^}]*\}/g, ' ').split(/\s+/)) if (t && !out.has(t)) out.set(t, f);
  };
  for (const f of files(SRC)) {
    const src = readFileSync(f, 'utf8');
    const rel = f.slice(SRC.length + 1);
    for (const m of src.matchAll(/className=(?:"([^"]*)"|\{`([^`]*)`\}|\{'([^']*)'\})/g)) add(m[1] ?? m[2] ?? m[3] ?? '', rel);
    // Class maps in ui/ (BASE, KIND, TONE, ...) and any string literal made only of class-like tokens with a hyphen.
    for (const m of src.matchAll(/(['"`])((?:(?!\1)[^\n\\])*)\1/g)) {
      const s = m[2];
      if (/^[\w:[\]!@/.%()#&>*=,'-]+(?: [\w:[\]!@/.%()#&>*=,'-]+)*\s?$/.test(s) && /-/.test(s) && !/^(\.|@|use |\/)/.test(s) && f.includes('/components/ui/')) {
        add(s, rel);
      }
    }
  }
  return out;
}

describe('every Tailwind class used in src compiles to CSS', () => {
  it('has no dead utilities', async () => {
    const globals = readFileSync(join(SRC, 'app/globals.css'), 'utf8');
    const custom = new Set([...globals.matchAll(/\.(md-[\w-]+)/g)].map((m) => m[1]));
    const tokens = classTokens();
    expect(tokens.size).toBeGreaterThan(50);

    const compiler = await compile('@import "tailwindcss";\n@import "@mudarris/tokens/tokens.css";', {
      base: WEB,
      onDependency: () => {},
    });
    const candidates = [...tokens.keys()].filter((t) => !custom.has(t) && !t.startsWith('md-') && !NOT_CLASSES.has(t));
    const css = compiler.build(candidates);
    const dead = candidates.filter((t) => !css.includes(`.${escapeClass(t)}`)).map((t) => `${t} (${tokens.get(t)})`);
    expect(dead).toEqual([]);
  });

  it('catches a known dead utility', async () => {
    const compiler = await compile('@import "tailwindcss";', { base: WEB, onDependency: () => {} });
    expect(compiler.build(['inline-size-full'])).not.toContain('inline-size-full');
    expect(compiler.build(['w-full'])).toContain('.w-full');
  });
});
