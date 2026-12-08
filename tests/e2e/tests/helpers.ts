import { expect, type Page } from '@playwright/test';

export const ADMIN_EMAIL = process.env.UMBRACO_USER ?? 'admin@example.com';
export const ADMIN_PASSWORD = process.env.UMBRACO_PASSWORD ?? '1234567890';

/** Seeded by sites/uSync: the "Test" blog post, whose Block List holds a testBlock (preview enabled in blockpreview/state.json). */
export const TEST_DOCUMENT_KEY = '1d649970-2c0a-4df0-8422-94492edf6e9f';
export const TEST_BLOCK_ALIAS = 'testBlock';

/** Logs in through the real backoffice login form and waits until the backoffice app has loaded. */
export async function login(page: Page) {
  await page.goto('/umbraco');
  await page.locator('#username-input').fill(ADMIN_EMAIL);
  await page.locator('#password-input').fill(ADMIN_PASSWORD);
  await page.getByRole('button', { name: /^log ?in$/i }).click();
  await page.waitForURL(/\/umbraco\/section\//, { timeout: 60_000 });
  await expect(page.locator('umb-backoffice-header')).toBeVisible({ timeout: 60_000 });
}

export function documentEditUrl(key: string) {
  return `/umbraco/section/content/workspace/document/edit/${key}`;
}
