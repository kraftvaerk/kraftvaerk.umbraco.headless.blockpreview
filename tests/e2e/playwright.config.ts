import { defineConfig, devices } from '@playwright/test';
import * as path from 'node:path';

/**
 * Shared Playwright config, identical in every Kraftvaerk Umbraco package repo
 * (edit it in kraftvaerk-umbraco/shared/files and run sync-shared.ps1).
 *
 * `./build.ps1 e2e` starts one site (and the example frontend, if the repo has one) per Umbraco version and sets:
 *   UMBRACO_URL       site under test, e.g. https://localhost:44119 (required)
 *   FRONTEND_URL      example frontend, e.g. http://localhost:3219 (headless packages only)
 *   UMBRACO_VERSION   17 | 18 | 19
 *   E2E_RESULTS_FILE  JSON report; build.ps1 reads the pass/fail counts from it
 * To run against a site you started yourself (`./build.ps1 run -Umbraco 19`), set UMBRACO_URL (+ FRONTEND_URL) and
 * run `npx playwright test` in tests/e2e. Ports per repo and version are listed in the README.
 */
export const umbracoUrl = (process.env.UMBRACO_URL ?? '').replace(/\/$/, '');
if (!umbracoUrl) {
  throw new Error('UMBRACO_URL is not set. Run ./build.ps1 e2e, or start a site and set UMBRACO_URL to its https URL.');
}
export const frontendUrl = (process.env.FRONTEND_URL ?? '').replace(/\/$/, '');
export const umbracoVersion = process.env.UMBRACO_VERSION ?? '';
/** Logged-in admin session written by tests/auth.setup.ts, one per site. */
export const storageState = path.join(__dirname, '.auth', `admin-${new URL(umbracoUrl).port || 'default'}.json`);

const label = umbracoVersion ? `v${umbracoVersion}` : 'local';

export default defineConfig({
  testDir: './tests',
  outputDir: `./test-results/${label}`,
  timeout: 90_000,
  expect: { timeout: 20_000 },
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  forbidOnly: !!process.env.CI,
  reporter: [
    ['list'],
    ['json', { outputFile: process.env.E2E_RESULTS_FILE ?? `./test-results/${label}/results.json` }],
  ],
  use: {
    baseURL: umbracoUrl,
    ignoreHTTPSErrors: true,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    { name: 'setup', testMatch: /auth\.setup\.ts/ },
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'], storageState },
      dependencies: ['setup'],
    },
  ],
  metadata: { umbracoUrl, frontendUrl, umbracoVersion },
});
