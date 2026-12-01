import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { INestApplication } from '@nestjs/common';
import { CommandRegistry } from '../../src/sync/commands/command.registry';
import { ENTITY_DELETE_PERMISSIONS } from '../../src/sync/commands/entity-delete.command';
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
  }, 120_000);
  afterAll(async () => {
    await app?.close();
    await tdb?.destroy();
  }, 120_000);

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

  it('documents a "Side effect:" line exactly for the commands with after-apply hooks', () => {
    const registry = app.get(CommandRegistry);
    const hooked = registry.hookedTypes().sort();
    // Money hooks: billing edits reprice, attendance drives per-session invoices.
    expect(hooked).toEqual(expect.arrayContaining(['attendance.clear', 'attendance.mark', 'group.patch', 'profile.patch', 'student.patch']));
    const withSideEffect = registry
      .all()
      .map((h) => h.type)
      .filter((type) => {
        const start = doc.indexOf(`### \`${type}\``);
        const next = doc.indexOf('\n### ', start + 1);
        return /^Side effect: /m.test(doc.slice(start, next === -1 ? undefined : next));
      })
      .sort();
    expect(withSideEffect).toEqual(hooked);
  });

  it('lists every entity.delete kind (and only those) with its permission', () => {
    const start = doc.indexOf('### `entity.delete`');
    const next = doc.indexOf('\n### ', start + 1);
    const body = doc.slice(start, next === -1 ? undefined : next);
    const rows = [...body.matchAll(/^\|\s*`([^`]+)`\s*\|\s*`([^`]+)`\s*\|/gm)].map((m) => [m[1], m[2]]);
    expect(Object.fromEntries(rows)).toEqual(ENTITY_DELETE_PERMISSIONS);
    expect(rows).toHaveLength(Object.keys(ENTITY_DELETE_PERMISSIONS).length);
  });
});
