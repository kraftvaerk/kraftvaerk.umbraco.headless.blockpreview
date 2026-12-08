import { test as setup } from '@playwright/test';
import { authFile } from '../playwright.config';
import { login } from './helpers';

setup('log in as admin@example.com', async ({ page }) => {
  await login(page);
  await page.context().storageState({ path: authFile });
});
