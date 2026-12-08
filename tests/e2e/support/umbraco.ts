// Shared by every Kraftvaerk Umbraco package repo (edit it in kraftvaerk-umbraco/shared/files, run sync-shared.ps1).
import { expect, type Page } from '@playwright/test';

/** The fixed login of every dev site (sites/v17, v18, v19 appsettings.json: Umbraco:CMS:Unattended). */
export const ADMIN_EMAIL = 'admin@example.com';
export const ADMIN_PASSWORD = '1234567890';

/**
 * Logs in as admin through the real backoffice login form (works on Umbraco 17, 18 and 19) and waits until the
 * backoffice app has loaded. A page that already has a session (storageState) skips the form.
 */
export async function login(page: Page) {
  await page.goto('/umbraco');
  const username = page.locator('input[name="username"]');
  const header = page.locator('umb-backoffice-header');
  await expect(username.or(header).first()).toBeVisible({ timeout: 60_000 });
  if (await username.isVisible()) {
    await username.fill(ADMIN_EMAIL);
    await page.locator('input[name="password"]').fill(ADMIN_PASSWORD);
    await page.getByRole('button', { name: /^log ?in$/i }).click();
  }
  await page.waitForURL(/\/umbraco\/section\//, { timeout: 60_000 });
  await expect(header).toBeVisible({ timeout: 60_000 });
}
