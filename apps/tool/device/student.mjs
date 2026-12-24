// A student without the app, in a browser on the teacher's Wi-Fi: node student.mjs <address> <card code> <folder for pictures>
// Goes in with the code, waits for the teacher, answers and hands in. Playwright comes from the website's own packages.
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(fileURLToPath(new URL('../../web/package.json', import.meta.url)));
const { chromium } = require('@playwright/test');
const [address, code, shots] = process.argv.slice(2);

const browser = await chromium.launch({ channel: 'chrome' });
const context = await browser.newContext({ viewport: { width: 390, height: 780 }, locale: 'ar-EG', hasTouch: true, isMobile: true });
const page = await context.newPage();
page.setDefaultTimeout(180_000);
const wrong = [];
page.on('pageerror', (e) => wrong.push(String(e)));
const shot = (name) => page.screenshot({ path: `${shots}/browser-${name}.png` });

try {
  await page.goto(address);
  await shot('1-code');
  await page.fill('#studentId', code);
  await page.click('#loginBtn');
  await page.waitForSelector('#waiting:not([hidden])');
  await shot('2-asks');
  await page.waitForURL('**/exam');
  console.log('the teacher let him in');
  await page.waitForSelector('.question-card');
  // The app's own font, from the teacher's phone.
  if (!(await page.evaluate(() => document.fonts.load('700 20px Zain').then((f) => f.length > 0)))) wrong.push('the font did not come');
  await shot('3-question');
  await page.click('.option >> nth=1');
  await page.waitForSelector('.option.selected');
  await page.click('#qToolbar .btn:last-child');
  await page.waitForSelector('#submitModal', { state: 'visible' });
  await page.click('#submitModal .btn:not(.quiet)');
  await page.waitForSelector('#resultOverlay', { state: 'visible' });
  await shot('4-handed-in');
  console.log('answered and handed in');
} catch (e) {
  wrong.push(String(e));
  await shot('lost').catch(() => {});
}
await browser.close();
for (const w of wrong) console.log(`WRONG: ${w}`);
process.exit(wrong.length ? 1 : 0);
