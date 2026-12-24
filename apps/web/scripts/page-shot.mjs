// The picture of a teacher's public page on the marketing pages (public/app/teacher-page.webp, 720 x 1480), photographed from a
// running site with a full teacher on it. It saves a PNG; keep it there as WebP (quality 86) like the pictures of the apps:
//   node scripts/page-shot.mjs http://127.0.0.1:3001/mr-ahmed /tmp/teacher-page.png
import { chromium } from '@playwright/test';

const [url, out] = process.argv.slice(2);
const browser = await chromium.launch({ channel: process.env.CI ? undefined : 'chrome' });
const page = await browser.newPage({ viewport: { width: 360, height: 740 }, deviceScaleFactor: 2, reducedMotion: 'reduce', colorScheme: 'light' });
await page.goto(url, { waitUntil: 'networkidle' });
await page.evaluate(() => document.fonts.ready);
// Down a little, so that the name and the first group are both on the part of the phone that the site shows.
await page.evaluate(() => window.scrollTo(0, 124));
await page.screenshot({ path: out });
await browser.close();
