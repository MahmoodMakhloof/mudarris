import { defineConfig, devices } from '@playwright/test';

// Chromium headless shell only (cached build 1228 for @playwright/test 1.61.1). No Firefox/WebKit.
const WEB_PORT = 3001;

export default defineConfig({
  testDir: './e2e',
  testMatch: '**/*.spec.ts',
  fullyParallel: false,
  workers: 1,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [['list'], ['html', { open: 'never' }]] : 'list',
  use: {
    baseURL: `http://127.0.0.1:${WEB_PORT}`,
    locale: 'ar-EG',
    trace: 'retain-on-failure',
  },
  projects: [{ name: 'chromium', use: { ...devices['Desktop Chrome'] } }],
  webServer: [
    {
      command: 'node --disable-warning=MODULE_TYPELESS_PACKAGE_JSON e2e/mock-api.ts',
      url: 'http://127.0.0.1:4010/health',
      env: { MOCK_API_MAIN: '1' },
      reuseExistingServer: !process.env.CI,
      timeout: 30_000,
    },
    {
      // prebuild (copy-brand) runs through `pnpm build`; the build itself is `next build`.
      command: 'pnpm run build && pnpm run start',
      url: `http://127.0.0.1:${WEB_PORT}/healthz`,
      env: {
        DEV_API_PROXY: '1',
        API_INTERNAL_URL: 'http://127.0.0.1:4010',
        SITE_URL: `http://127.0.0.1:${WEB_PORT}`,
        NEXT_TELEMETRY_DISABLED: '1',
      },
      reuseExistingServer: !process.env.CI,
      timeout: 300_000,
    },
  ],
});
