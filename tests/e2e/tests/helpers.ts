// Login: ../support/umbraco.ts (shared); tests/auth.setup.ts stores the admin session for every spec.

/** Seeded by sites/uSync: the "Test" blog post, whose Block List holds a testBlock (preview enabled in blockpreview/state.json). */
export const TEST_DOCUMENT_KEY = '1d649970-2c0a-4df0-8422-94492edf6e9f';
export const TEST_BLOCK_ALIAS = 'testBlock';

export function documentEditUrl(key: string) {
  return `/umbraco/section/content/workspace/document/edit/${key}`;
}
