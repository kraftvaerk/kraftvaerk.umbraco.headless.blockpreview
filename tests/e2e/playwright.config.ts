import { defineConfig, devices } from '@playwright/test';
import * as path from 'node:path';

/**
 * Runs against one Umbraco site at a time. build.ps1 e2e starts the site and the example frontend,
 * then sets UMBRACO_URL / FRONTEND_URL (and UMBRACO_VERSION for reporting) for each version.
 */
const umbracoUrl = (process.env.UMBRACO_URL ?? 'https://localhost:44217').replace(/\/$/, '');
export const authFile = path.join(__dirname, '.auth', `${new URL(umbracoUrl).port || 'default'}.json`);
const version = process.env.UMBRACO_VERSION ?? 'local';

export default defineConfig({
  testDir: './tests',
  outputDir: `./test-results/v${version}`,
  timeout: 90_000,
  expect: { timeout: 30_000 },
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: [
    ['list'],
    ['json', { outputFile: `./test-results/v${version}/results.json` }],
    ['html', { outputFolder: `./playwright-report/v${version}`, open: 'never' }],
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
      use: { ...devices['Desktop Chrome'], storageState: authFile },
      dependencies: ['setup'],
    },
  ],
  metadata: { umbracoUrl, frontendUrl: process.env.FRONTEND_URL, version },
});
