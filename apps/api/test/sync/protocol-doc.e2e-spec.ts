import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { INestApplication } from '@nestjs/common';
import { CommandRegistry } from '../../src/sync/commands/command.registry';
import { FeedRegistry } from '../../src/sync/feed.registry';
import { createTestApp } from '../support/app';
import { createTestDb, TestDb } from '../support/db';

const DOC = join(__dirname, '../../../../docs/SYNC_PROTOCOL.md');

/** Drift guard: docs/SYNC_PROTOCOL.md must describe exactly the registered commands and feed entities. */
describe('docs/SYNC_PROTOCOL.md matches the registries', () => {
  let tdb: TestDb;
  let app: INestApplication;
  let doc: string;

  beforeAll(async () => {
    tdb = await createTestDb();
    ({ app } = await createTestApp(tdb));
    doc = readFileSync(DOC, 'utf8');
  });
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  });

  it('has a "### `<type>`" heading for every registered command and no other command headings', () => {
    const registered = app
      .get(CommandRegistry)
      .all()
      .map((h) => h.type)
      .sort();
    expect(registered.length).toBeGreaterThan(0);
    const documented = [...doc.matchAll(/^### `([^`]+)`\s*$/gm)].map((m) => m[1]).sort();
    expect(documented).toEqual(registered);
  });

  it('lists every feed entity (and only those) in the "Feed entities" table', () => {
    const registered = app
      .get(FeedRegistry)
      .all()
      .map((e) => e.entity)
      .sort();
    expect(registered.length).toBeGreaterThan(0);
    const section = /^## Feed entities\s*$([\s\S]*?)(?=^## |(?![\s\S]))/m.exec(doc)?.[1];
    expect(section).toBeDefined();
    const documented = [...(section as string).matchAll(/^\|\s*`([^`]+)`\s*\|/gm)].map((m) => m[1]).sort();
    expect(documented).toEqual(registered);
  });

  it('records each feed entity view permission as registered', () => {
    const section = /^## Feed entities\s*$([\s\S]*?)(?=^## |(?![\s\S]))/m.exec(doc)?.[1] as string;
    for (const e of app.get(FeedRegistry).all()) {
      const row = section.split('\n').find((l) => l.startsWith(`| \`${e.entity}\` |`));
      expect(row).toContain(e.permission === null ? 'any staff' : `\`${e.permission}\``);
    }
  });

  it('records each command permission as registered', () => {
    for (const h of app.get(CommandRegistry).all()) {
      const start = doc.indexOf(`### \`${h.type}\``);
      const next = doc.indexOf('\n### ', start + 1);
      const body = doc.slice(start, next === -1 ? undefined : next);
      expect(body).toContain(h.permission === null ? 'Permission: per entity' : `Permission: \`${h.permission}\``);
    }
  });
});
