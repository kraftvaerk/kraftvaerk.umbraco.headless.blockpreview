import type { UMB_AUTH_CONTEXT } from '@umbraco-cms/backoffice/auth';
import { BlockPreviewClient } from './blockpreview-api/BlockPreviewClient.js';

type UmbAuthContext = typeof UMB_AUTH_CONTEXT.TYPE;

/**
 * Creates a client for the package's backoffice API, authenticated the way the running Umbraco version expects.
 *
 * Umbraco-compat: Umbraco 17 moved the Management API to cookie authentication and Umbraco 19 removed
 * `UmbAuthContext.getLatestToken()` and `getServerUrl()` altogether. `getOpenApiConfiguration()` exists on 17, 18
 * and 19 and carries everything needed: `base` (server url), `credentials` (how to send the auth cookie) and
 * `token()`, which resolves to a placeholder the server swaps for the cookie (17/18) or to undefined (19). An empty
 * token makes the generated client omit the Authorization header, so the cookie alone authenticates the request.
 */
export function createBlockPreviewClient(authContext: UmbAuthContext | undefined): BlockPreviewClient {
  const config = authContext?.getOpenApiConfiguration();
  return new BlockPreviewClient({
    BASE: config?.base ?? '',
    WITH_CREDENTIALS: true,
    CREDENTIALS: config?.credentials ?? 'include',
    TOKEN: async () => (await config?.token()) ?? '',
  });
}
