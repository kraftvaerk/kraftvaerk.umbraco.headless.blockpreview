import { expect, test } from '@playwright/test';
import { TEST_BLOCK_ALIAS, TEST_DOCUMENT_KEY, documentEditUrl } from './helpers';

/**
 * The headline feature: a block in the backoffice block editor shows HTML rendered by the customer's
 * frontend (example-frontend), fetched through the package's preview endpoint.
 */
const PREVIEW_ROUTE = /\/api\/v1\/Kraftvaerk\.Umbraco\.Headless\.Blockpreview\/?$/i;

test.describe('headless block preview', () => {
  for (const [editor, tag] of [
    ['Block List', 'umb-property-editor-ui-block-list'],
    ['Block Grid', 'umb-property-editor-ui-block-grid'],
  ] as const) {
    test(`renders the frontend HTML for a ${editor} block inside the block editor`, async ({ page }) => {
      const previewResponse = page.waitForResponse(
        (r) => PREVIEW_ROUTE.test(new URL(r.url()).pathname) && r.request().method() === 'POST',
      );

      await page.goto(documentEditUrl(TEST_DOCUMENT_KEY));

      // The package's custom view replaces the default block card.
      const preview = page.locator(`${tag} umb-headless-preview`).first();
      await expect(preview).toBeAttached();

      // Rendered by example-frontend, trimmed by Selector "#__preview" and wrapped by Template.
      const rendered = preview.locator('.__block-preview');
      await expect(rendered).toContainText(`Content Type: ${TEST_BLOCK_ALIAS}`);
      await expect(rendered).toBeVisible();
      // No fallback card (uui-ref-node with the error underneath).
      await expect(preview.locator('uui-ref-node')).toHaveCount(0);

      // The backoffice really went through the package endpoint and got HTML back.
      const response = await previewResponse;
      expect(response.status()).toBe(200);
      const body = await response.json();
      expect(body.html).toContain('__block-preview');
      expect(body.html).not.toContain('<body'); // Selector removed the document shell
    });
  }

  test('the Toggle Preview block action switches between the preview and the default card', async ({ page }) => {
    await page.goto(documentEditUrl(TEST_DOCUMENT_KEY));
    const preview = page.locator('umb-property-editor-ui-block-list umb-headless-preview').first();
    await expect(preview.locator('.__block-preview')).toContainText(`Content Type: ${TEST_BLOCK_ALIAS}`);

    // Toggle Preview (the package's block action) switches every block to the default card and back.
    await page.locator('umb-property-editor-ui-block-list').getByRole('button', { name: 'Toggle Preview' }).first().click();
    await expect(preview.locator('uui-ref-node')).toBeVisible();
    await expect(preview.locator('.__block-preview')).toHaveCount(0);

    // The card's label is rendered with UFM like Umbraco's own block cards: the seeded label
    // "**Label** ${ textbox } #${ $index }" shows bold markdown, the property value and $index, never the raw syntax.
    // Each ${ } becomes a <umb-ufm-js-expression> that keeps the expression as its light-DOM text and renders the result
    // in its shadow root, so the results are read from there.
    const label = preview.locator('uui-ref-node umb-ufm-render');
    await expect(label.locator('strong')).toHaveText('Label');
    await expect(label).not.toContainText('${');
    await expect
      .poll(() => label.locator('umb-ufm-js-expression').evaluateAll((els) => els.map((el) => el.shadowRoot?.textContent?.trim())))
      .toEqual(['æøå', '0']);

    await page.locator('umb-property-editor-ui-block-list').getByRole('button', { name: 'Toggle Preview' }).first().click();
    await expect(preview.locator('.__block-preview')).toContainText(`Content Type: ${TEST_BLOCK_ALIAS}`);
  });
});

test.describe('backoffice extension', () => {
  test('loads the preview-enabled blocks seeded in blockpreview/state.json on startup', async ({ page }) => {
    // The extension's entry point asks the package which blocks have preview enabled (OPTIONS on the package route).
    const enabledBlocks = page.waitForResponse(
      (r) => PREVIEW_ROUTE.test(new URL(r.url()).pathname) && r.request().method() === 'OPTIONS',
    );
    await page.goto('/umbraco');

    const res = await enabledBlocks;
    expect(res.status()).toBe(200);
    const blocks = (await res.json()) as Array<{ alias?: string; enabled: boolean }>;
    expect(blocks.find((b) => b.alias === TEST_BLOCK_ALIAS)?.enabled).toBe(true);
  });
});
