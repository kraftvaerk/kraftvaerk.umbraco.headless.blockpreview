# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project follows
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- The backoffice extension is built with Vite 7 (was 5), which clears the Vite and Rollup build-tool advisories.
- `HtmlAgilityPack` is 1.13.2 on `net11.0` (was 1.13.1).
- Tested against Umbraco 17.9.0 and 18.4.0 (was 17.8.3 and 18.3.3); the supported ranges are unchanged.

### Fixed

- Blocks whose element type gets a multi node tree picker or decimal property from a composition failed to preview
  with `String "[{"type":"document"" is not a valid udi` (regression in 1.5.1, #9).

## [1.6.1] - 2026-12-10

### Fixed

- Block labels on the default card (after *Toggle Preview*, and when a preview fails) are rendered with
  `<umb-ufm-render>`, like Umbraco's own block views. Markdown, `${ }` expressions, `$settings` and `$index` now work,
  and the label no longer shows raw UFM on first load (#10, by Rich Green).

## [1.6.0] - 2026-12-10

### Added

- **Umbraco 19 support** (19.0.0 and later 19.x). The package now multi-targets `net10.0` (Umbraco 17 and 18)
  and `net11.0` (Umbraco 19).
- The same backoffice extension bundle runs on Umbraco 17, 18 and 19 (verified end-to-end in a browser on all three).
- Playwright end-to-end tests (`tests/e2e`) that log in to the backoffice, open a document with Block List and
  Block Grid blocks and assert that the preview HTML rendered by the example frontend shows up in the block editor.
- Unit test matrix: the xUnit project runs against Umbraco 17.8.3, 18.3.3 and 19.0.0, with new tests for the
  preview endpoint (culture applied before blocks are built, payload sent to the frontend, selector/template,
  caching and error mapping).
- `build.ps1` with `build`, `test`, `pack`, `run`, `e2e`, `verify` and `clean-sites`, and a GitHub Actions workflow
  (build, unit test matrix, pack; no publishing).
- Dev sites for Umbraco 17, 18 and 19 under `sites/` (fixed ports, unattended install, seeded through uSync),
  switchable between the project reference and the packed nupkg (`-p:UseLocalPackage=true`).

### Changed

- Minimum Umbraco 17 version raised to 17.5.3 (`net10.0` asset: `[17.5.3, 19.0.0)`). Earlier 17.x releases are affected by [GHSA-wr57-hqmp-fgvh](https://github.com/advisories/GHSA-wr57-hqmp-fgvh); sites that cannot upgrade Umbraco yet stay on 1.5.x.
- Build, tests and docs follow the shared Kraftvaerk Umbraco package standard: one `build.ps1` for all packages, unit tests also run against the 17.5.3 floor, and a binary-compatibility test resolves every Umbraco type and member the package uses on each tested Umbraco version.
- The example frontend folder is now `example-frontend` (was `example-preview-frontend`), as in the other Kraftvaerk packages.
- The backoffice extension is typed against `@umbraco-cms/backoffice` 17 (it also type-checks against 19.0.0-rc4) instead of 18.0.0-rc2.
- The backoffice extension ships as **static web assets** (`App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/`)
  instead of being copied into the site's `wwwroot` on every build. The copy that 1.5 and earlier left in
  `wwwroot/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview.extension/` is removed automatically on the next
  build of the site (it would otherwise register the extension twice).
- `HtmlAgilityPack` is 1.13.1 on `net11.0` (the minimum Umbraco 19 itself requires); 1.12.4 on `net10.0` as before.
- Repository layout: `src/`, `tests/`, `sites/`, shared `Directory.Build.props` (metadata, version, SourceLink),
  `global.json` (.NET 11 SDK). The assembly name and namespaces (`Kraftvaerk.Umbraco.Headless.BlockPreview.Backend`)
  are unchanged.
- Building the package without Node: `-p:SkipExtensionBuild=true` (`-p:BuildExtension=false` still works).
- The backoffice extension authenticates through `UmbAuthContext.getOpenApiConfiguration()` (cookie auth) instead of
  `getLatestToken()`/`getServerUrl()`, which Umbraco 19 removed.

### Removed

- The old `Umbraco/17.4.2` and `Umbraco/18.0.0-rc2` sample sites (their uSync content, views and preview state live
  on in `sites/`), the stale `.nuspec`, `bootstrapper.version`, vendored `.agents` skills and the VS `.esproj`.

## [1.5.1]

- Test suite and a large refactor of the block JSON normalisation ("json massagers").

## [1.5.0]

- **Razor / MVC mode** (`UseMVC: true`): render blocks in-process through your own partial views, with configurable
  view folders, ModelsBuilder models, the correct `BlockGridItem`/`BlockListItem`/`RichTextBlockItem` type, page
  context (`Umbraco.AssignedContentItem`), culture, and link neutralisation.
- **Stylesheet endpoint** (`Stylesheets` + `/api/v1/Kraftvaerk.Umbraco.Headless.Blockpreview/css`) that makes site
  CSS work inside the backoffice shadow DOM.
- **Fix:** an unroutable page (unpublished, no domain, snapshot not yet updated) made the preview endpoint throw
  `UriFormatException` and every block on the page show "Internal Server Error". Domain resolution now tolerates
  "#"/relative URLs, walks up to the nearest routable ancestor, and never fails the preview.
- **Fix:** invalid page or content type ids no longer throw out of the action.
- **Fix:** `blockpreview/state.json` reads and writes are serialised and written atomically ("file is being used by
  another process").
- **Fix:** the preview endpoint now requires backoffice authorization (`[Authorize(Policy = BackOfficeAccess)]`).
- Failures are always logged with context and a correlation id, and the editor sees the actual reason instead of
  "Internal Server Error".
- Frontend timeout is configurable (`TimeoutSeconds`, default raised from 10 to 30) and cancelled when the editor
  moves on.
- The backoffice queues preview requests (`MaxConcurrentPreviews`, default 6), cancels superseded ones, and no
  longer double-fires the first request.
- The preview request now carries `editor`, `contentKey`, `columnSpan` and `rowSpan`.
- **Multilanguage fixes** (#4, #5, #6, by Mark Brunner and Mads Mørch Schou): the culture being edited is applied to
  the variation and thread context before any value is resolved, so nested blocks render in the right language; the
  backend model sent to the frontend carries `culture`; block labels render through UFM (`{umbValue:alias}`) and icon
  values with extra classes resolve correctly.
- Block data normalisation (editor shape -> stored shape) now lives in `BlockValueNormalizer`, a pure class with unit
  tests. Nested block values whose entries lack an `editorAlias` are resolved through their content type, so multi
  node tree pickers inside nested blocks convert correctly.
- New `Kraftvaerk.Umbraco.Headless.BlockPreview.Tests` project (xUnit) with block JSON captured from the sample site.

## [1.4.1]

- Umbraco 17.5 support.

[1.6.1]: https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview/1.6.1
[1.6.0]: https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview/1.6.0
[1.5.1]: https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview/1.5.1
[1.5.0]: https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview/1.5.0
[1.4.1]: https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview/1.4.1
