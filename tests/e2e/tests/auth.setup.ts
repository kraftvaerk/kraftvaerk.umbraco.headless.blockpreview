// Shared by every Kraftvaerk Umbraco package repo (edit it in kraftvaerk-umbraco/shared/files, run sync-shared.ps1).
import { test as setup } from '@playwright/test';
import { storageState } from '../playwright.config';
import { login } from '../support/umbraco';

setup('log in to the backoffice as admin@example.com', async ({ page }) => {
  await login(page);
  await page.context().storageState({ path: storageState });
});
