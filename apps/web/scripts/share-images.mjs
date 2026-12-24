// The pictures links to the marketing pages are shared with (public/share, 1200 x 630): the top of each page itself,
// photographed from a running site. Run it again when a page's top band changes:
//   pnpm build && pnpm start   (another terminal)
//   node scripts/share-images.mjs [http://127.0.0.1:3001]
import { chromium } from '@playwright/test';
import { fileURLToPath } from 'node:url';

const base = process.argv[2] ?? 'http://127.0.0.1:3001';
const out = fileURLToPath(new URL('../public/share/', import.meta.url));
const PAGES = { home: '/', attendance: '/features/attendance', payments: '/features/payments', exams: '/features/exams', 'family-app': '/features/family-app', 'follow-up': '/features/follow-up', 'teacher-page': '/features/teacher-page' };

// Only the name, the heading and the phone; larger than on the page, because these are seen small.
const LOOK = `
  .md-head nav, .md-top__cta, .md-top__note { display: none !important; }
  .md-head { block-size: 118px !important; }
  .md-head .md-logo { block-size: 64px !important; }
  .md-wrap { padding-inline: 56px !important; }
  .md-top__grid { min-block-size: 0 !important; block-size: 512px; align-items: start !important; }
  .md-top__grid > div:first-child { padding-block-start: 26px; }
  .md-top h1 { font-size: 106px !important; line-height: 1.14 !important; }
  .md-top:not(.md-top--page) .md-top__lead { display: none !important; }
  .md-top--page h1 { font-size: 76px !important; line-height: 1.28 !important; }
  .md-top__lead { font-size: 25px !important; line-height: 1.65 !important; max-inline-size: 30ch !important; }
  .md-top { overflow: visible !important; }
  .md-top__phone { block-size: 600px !important; margin-block-start: -84px; }
  .md-chip:nth-of-type(4) { inset-block-start: 380px !important; }
  .md-strip { position: fixed !important; inset-block-start: auto !important; inset-block-end: 0; inset-inline: 0; }
`;

const browser = await chromium.launch({ channel: process.env.CI ? undefined : 'chrome' });
const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, reducedMotion: 'reduce', colorScheme: 'light' });
for (const [name, path] of Object.entries(PAGES)) {
  await page.goto(base + path, { waitUntil: 'load' });
  await page.addStyleTag({ content: LOOK });
  await page.evaluate(() => document.fonts.ready);
  // The picture on the phone is decoded apart from the page: without this it can still be black.
  await page.evaluate(() => Promise.all([...document.querySelectorAll('.md-top img')].map((i) => i.decode())));
  await page.screenshot({ path: `${out}${name}.jpg`, type: 'jpeg', quality: 88 });
}
await browser.close();
