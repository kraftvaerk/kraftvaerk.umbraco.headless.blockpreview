# Kraftvaerk.Umbraco.Headless.BlockPreview

[![NuGet](https://img.shields.io/nuget/vpre/Kraftvaerk.Umbraco.Headless.BlockPreview?label=NuGet)](https://www.nuget.org/packages/Kraftvaerk.Umbraco.Headless.BlockPreview)
[![Umbraco Marketplace](https://img.shields.io/badge/Umbraco-Marketplace-3544B1)](https://marketplace.umbraco.com/package/kraftvaerk.umbraco.headless.blockpreview)
[![CI](https://github.com/kraftvaerk/kraftvaerk.umbraco.headless.blockpreview/actions/workflows/ci.yml/badge.svg)](https://github.com/kraftvaerk/kraftvaerk.umbraco.headless.blockpreview/actions/workflows/ci.yml)

Live preview of your blocks, right inside the backoffice - powered by your frontend.

Headless.BlockPreview lets content editors preview individual blocks **inline** while editing, using real HTML from
your headless frontend. This is not Umbraco's page preview — it's a live preview of each block right inside the
editing UI.

🧩 **Supports Block List, Block Grid, and blocks inside RTE**  
🧠 **Headless and frontend-agnostic** — bring your own HTML  
🧱 **Or not headless at all** — set `UseMVC: true` and blocks render through your own Razor partial views, no frontend needed  
🌍 **Multi-site and culture-aware** — override settings per domain or language  
💾 **Persists preview state to `blockPreview/state.json`** — commit and deploy like any other config

## Compatibility

| Umbraco                | .NET                | Package version | Tested with    |
|------------------------|---------------------|-----------------|----------------|
| 19 (RC)                | .NET 11 (`net11.0`) | 1.6.0-rc.1 ✔    | 19.0.0-rc4     |
| 18                     | .NET 10 (`net10.0`) | 1.6.0-rc.1 ✔    | 18.3.3         |
| 17 (LTS), 17.5.3+      | .NET 10 (`net10.0`) | 1.6.0-rc.1 ✔    | 17.5.3, 17.8.3 |
| 17.5.0 – 17.5.2        | .NET 10             | 1.5.x           |                |
| 16 and older           | .NET 9 and older    | 1.3.x and older |                |

One package covers Umbraco 17, 18 and 19: the `net10.0` asset depends on `Umbraco.Cms [17.5.3, 19.0.0)`, the `net11.0`
asset on `Umbraco.Cms [19.0.0-rc4, 20.0.0)`. The minimum Umbraco 17 version is 17.5.3, the first release without the
Delivery API advisory [GHSA-wr57-hqmp-fgvh](https://github.com/advisories/GHSA-wr57-hqmp-fgvh). The `-rc` suffix is
there because Umbraco 19 itself is still a release candidate; it goes away when Umbraco 19 is released.

## Installation

```bash
dotnet add package Kraftvaerk.Umbraco.Headless.BlockPreview --prerelease
```

(Drop `--prerelease` once a stable 1.6.0 is out, or to stay on 1.5.x for Umbraco 17/18.)

Nothing to register in `Program.cs` — everything is wired up by a composer. After the first build the package registers
an appsettings schema, so you get IntelliSense for its config.

> Upgrading from 1.5 or earlier: the backoffice extension is now served as a static web asset. The copy older versions
> put in `wwwroot/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview.extension/` is deleted automatically on the next
> build; if you committed that folder, delete it from source control too.

## Quick start

### 1. Configure appsettings.json

```json
"HeadlessBlockPreview": {
  "Host": "http://localhost:3001",
  "Api": "/__blockpreview",
  "ApiKey": "woot",
  "Selector": "#__preview",
  "Template": "<link rel=\"stylesheet\" href=\"/cms.css\" /><style>.__block-preview { background: black; }</style><div class=\"__block-preview\">{{html}}</div>",
  "EnableOutputCaching": false,
  "Debug": false
}
```

### 2. Enable preview for a block

Open the block in the Block List / Block Grid data type configuration, go to the **Block Preview** tab and switch it on
(for List, Grid, RTE and nested use). The choice is saved to `blockpreview/state.json` — see
[Persistent settings](#persistent-settings).

### 3. Point it at a frontend

When enabled:
- Editing a block (in a Block List, Block Grid, or RTE) triggers a `POST` to your frontend.
- The request contains a model with `Content` and `Settings` (as `IApiElement`), just like the Delivery API.
- Your frontend returns rendered HTML for that block.
- That HTML is injected directly into the backoffice UI.

How you render that HTML is entirely up to you — use Vue, React, Razor, or `document.write`.  
✨ *It's your problem*

This repository includes a minimal Node-based preview target in `example-frontend`:

```bash
cd example-frontend
npm install
npm start          # listens on http://localhost:3001 (PORT=... to change), exposes POST /__blockpreview
```

The dev sites in `sites/` are preconfigured to use it (see [Development](#development)).

The package sends a `POST` request with the following payload:

```csharp
public class BlockPreviewBackendModel
{
    public required IApiElement Content { get; set; }
    public IApiElement? Settings { get; set; }
    public Dictionary<string, object?> RawContent { get; set; }
    public Dictionary<string, object?> RawSettings { get; set; }
    public Guid Key { get; set; }        // the document being edited (Guid.Empty when unknown)
    public string? Culture { get; set; } // the culture being edited
}
```

If your frontend uses Umbraco's Content Delivery API types, this should feel familiar — and easy to work with.
A minimal Express server that echoes the request body as HTML:

```js
const express = require('express');
const app = express();
app.use(express.json());

app.post('/__blockpreview', (req, res) => {
  res.send(`<pre>${JSON.stringify(req.body, null, 2)}</pre>`);
});

app.listen(3001, () => {
  console.log('Preview server running on http://localhost:3001');
});
```

This just dumps the raw request. For actual previews, you'll want to render real components using your frontend
framework of choice.

## Configuration

All settings live in the `HeadlessBlockPreview` section
([schema](src/Kraftvaerk.Umbraco.Headless.BlockPreview/appsettings-schema.headlessBlockPreview.json)).

| Key | Default | |
|-----|---------|---|
| `Host` | `""` | Base URL of your frontend app. This is where preview requests are sent. |
| `Api` | `""` | Relative path the preview POST is sent to — combined with `Host`. |
| `ApiKey` | `""` | Shared secret sent in the `kuhb-header` request header. Optional, but useful for securing your preview endpoint. |
| `Selector` | `""` | CSS selector used to extract part of the returned HTML, e.g. `"#app"` or `"#__preview"` when your frontend returns a full document. |
| `Template` | `""` | HTML wrapping the preview. `{{html}}` is replaced with the content extracted by `Selector`. Your chance to include stylesheets, fonts and other dependencies. |
| `EnableOutputCaching` | `false` | Cache preview responses in memory by block content. Identical requests within 24 hours return cached HTML instantly, at the cost of RAM. |
| `TimeoutSeconds` | `30` | How long to wait for your frontend before the preview fails with a clear timeout message. |
| `MaxConcurrentPreviews` | `6` | How many preview requests a backoffice tab keeps in flight at once. A page with 40 blocks no longer fires 40 simultaneous renders; the rest wait in a queue, and a block that is edited again while waiting is skipped. |
| `Debug` | `false` | Log every preview request and response as a warning. Failures are **always** logged (with page, culture, content type, target, elapsed time and a correlation id that is also shown to the editor), regardless of this flag. |
| `UseMVC` | `false` | Render blocks in-process through Razor partial views instead of a frontend. See [Razor / MVC mode](#razor--mvc-mode). |
| `BlockGridViewsPath` | `~/Views/Partials/blockgrid/Components` | MVC mode: Block Grid component views. |
| `BlockListViewsPath` | `~/Views/Partials/blocklist/Components` | MVC mode: Block List component views. |
| `RichTextViewsPath` | `~/Views/Partials/richtext/Components` | MVC mode: RTE block component views. |
| `DisableLinks` | `true` | MVC mode: neutralise `href`s so a click inside the preview never navigates the backoffice away. |
| `Stylesheets` | `[]` | Stylesheets (relative to `wwwroot`) served through `/api/v1/Kraftvaerk.Umbraco.Headless.Blockpreview/css`, rewritten for the backoffice shadow DOM. |

### Razor / MVC mode

Not headless? You don't need a frontend at all. Set `UseMVC` to `true` and the package renders each block
**in-process** through the same partial views your site already uses:

```json
"HeadlessBlockPreview": {
  "UseMVC": true,
  "Stylesheets": [ "/css/site.css" ],
  "Template": "<link rel=\"stylesheet\" href=\"/api/v1/Kraftvaerk.Umbraco.Headless.Blockpreview/css\" /><div class=\"__block-preview\">{{html}}</div>",
  "Debug": false
}
```

`Host`, `Api` and `ApiKey` are ignored in this mode.

How a block is rendered:

- The block data from the editor is turned into an `IPublishedElement`, run through `IPublishedModelFactory` (so you
  get your ModelsBuilder models), and wrapped in the block item type that matches the editor it lives in:
  `BlockGridItem<T>`, `BlockListItem<T>` or `RichTextBlockItem<T>` (with `<TContent, TSettings>` when the block has
  settings).
- The partial view is looked up by content type alias in the folder for that editor (`BlockGridViewsPath`,
  `BlockListViewsPath`, `RichTextViewsPath`; defaults follow Umbraco's own convention).
- The view renders as if it were part of the page being edited: `Umbraco.AssignedContentItem` and
  `UmbracoContext.PublishedRequest` point at that page (draft version), and the variation context is set to the
  culture being edited. For Block Grid, `Model.ColumnSpan` / `Model.RowSpan` reflect the editor layout.
- `ViewBag.BlockPreview` is `true`, `ViewBag.AssignedId` holds the page key, `ViewBag.BlockPreviewEditor` is
  `"grid"`, `"list"` or `"richtext"`, and `ViewBag.BlockPreviewCulture` the culture. Use these when a view needs to
  behave differently in the backoffice (skip a heavy API call, show a placeholder for a spacer, ...).
- With `DisableLinks` (default `true`), every `href` on an `<a>`/`<area>` in the output is neutralised.
- If no view is found or the view throws, the editor sees the reason under the block (and the log has the details).

**Stylesheets.** The backoffice renders previews inside a shadow DOM, where `:root` custom properties and
`html`/`body` rules from your site CSS don't apply. List your stylesheets (relative to `wwwroot`) in `Stylesheets`, and
reference `/api/v1/Kraftvaerk.Umbraco.Headless.Blockpreview/css` from the `Template`: the package serves them with
`:root` variables inlined and `html`, `body` and `:root` selectors rewritten to `.__block-preview`. The result is cached
and refreshed when a file changes. Only `.css` files inside `wwwroot` are served.

`Selector`, `Template`, `EnableOutputCaching`, `Debug` and `IBlockPreviewSettings` work exactly as in headless mode.

### Persistent settings

BlockPreview adds an extra tab to the editing workspace for blocks in the Block List and Block Grid editors, allowing
you to toggle preview mode for each block. Whenever you enable preview for a block (in a Block List, Block Grid, or
RTE), that preference is saved to **`blockPreview/state.json`** in the site's content root. Commit this file to keep
behaviour consistent across environments.

### Font loading

If your previewed blocks rely on custom fonts, you might notice that fonts don't load correctly in the backoffice
preview, even if you have injected your css in the template. The backoffice runs your preview inside a deeply nested
web component, and fonts don't load in that context. The package therefore tries to load
`/wwwroot/App_Plugins/global/global.css` and inject it into the backoffice:

```css
/* Fira Sans - Local fonts */
@font-face {
    font-family: 'Fira Sans';
    font-style: normal;
    font-weight: 300;
    font-display: swap;
    src: url('/assets/fonts/FiraSans-Light.ttf') format('truetype');
}
```

## Extending / API

### Per-site behaviour

For multi-site or multi-lingual setups you might want different preview behaviour depending on the request context —
sending requests to different frontend apps, applying different stylesheets, or customizing the HTML template.
Implement your own `IBlockPreviewSettings`:

```csharp
public class BlockPreviewSettings : IBlockPreviewSettings
{
    private readonly HeadlessBlockPreviewOptions _default;

    public BlockPreviewSettings(IOptions<HeadlessBlockPreviewOptions> options)
    {
        _default = options.Value;
    }

    public HeadlessBlockPreviewOptions Options(Guid? pageId, string? culture, string? resolvedDomain)
    {
        // Customize logic based on page ID, culture, or domain
        return _default;
    }

    public string FinalHtmlManipulation(string html, Guid? pageId, string? culture, string? resolvedDomain) => html;
}
```

Register it in DI like any other Umbraco service (after the package's composer). This gives you full control over:

- 🔀 Host and API URL per site — site-a.com previews from `frontend-a.com`, site-b.com from `frontend-b.com`.
- 🌐 Template injection per language.
- 🎨 Domain-specific styling.
- 🛠️ Anything else you can derive from the page, culture, or domain.

## FAQ

- **Which editors are supported?** Block List, Block Grid, and blocks used in the Rich Text Editor (RTE).
- **Does it work with nested blocks?** Yes — blocks inside blocks are supported.
- **How is the API key used?** A simple shared secret sent in the request header `kuhb-header`. Check it in your
  frontend to control access.
- **Does it support split view and block level variance?** Yes.
- **Do I need to register anything in `Program.cs`?** No. Everything is auto-registered.
- **Where are settings stored?** In `appsettings.json`, and preview-enabled blocks in `blockPreview/state.json`.
- **Can I use this with Razor-based frontends?** Yes. Set `UseMVC: true` — see [Razor / MVC mode](#razor--mvc-mode).
  Rick Butterfield's Razor-only package is another good option for traditional sites:
  https://github.com/rickbutterfield/BlockPreview/
- **What happens if preview fails?** The block falls back to Umbraco's default label with the reason underneath (for
  example "Frontend at https://... did not respond within 30 seconds"), together with a short correlation id. The same
  failure is logged as a warning with page, culture, content type, target and elapsed time; set `Debug` to `true` to
  include full stack traces and successful requests.

## Development

<!-- >>> kraftvaerk-shared:readme-development (edit in kraftvaerk-umbraco/shared/blocks, then run sync-shared.ps1) -->
Requirements: the .NET 11 SDK (see `global.json`; it also builds the `net10.0` target), Node.js 20+ with npm on
`PATH`, and Windows PowerShell 5.1 or PowerShell 7 for `build.ps1`.

```powershell
./build.ps1 verify     # build -> unit tests (17.5.3 floor, 17, 18, 19) -> pack -> e2e on 17/18/19 against the nupkg
```

| Command | What it does |
|---------|--------------|
| `./build.ps1 build` | `npm ci` + build the backoffice extension (if any), `dotnet build -c Release` (net10.0 + net11.0) |
| `./build.ps1 test` | unit tests: net10.0 @ Umbraco 17.5.3 (floor), 17.8.3, 18.3.3 and net11.0 @ 19.0.0-rc4 |
| `./build.ps1 pack` | pack to `artifacts/nupkg` and validate the nupkg (both TFMs, dependency ranges, assets, README, icon) |
| `./build.ps1 run -Umbraco 17\|18\|19 [-Package]` | run a dev site (+ example frontend); `-Package`: against the packed nupkg |
| `./build.ps1 e2e [-Umbraco 17,18,19] [-ProjectReference]` | start each site, run Playwright, stop it; default: all three against the packed nupkg |
| `./build.ps1 verify [-ProjectReference]` | all of the above from a clean database; summary in `artifacts/verify-summary.md` |
| `./build.ps1 clean-sites` | delete the site databases; the next run reinstalls and re-imports uSync |

The dev sites install themselves unattended (SQLite) and import their uSync seed on first boot. Log in with
**admin@example.com / 1234567890**. A site references `src/` by default; built with `-p:UseLocalPackage=true` (what
`run -Package`, `e2e` and `verify` do) it restores the packed nupkg from `artifacts/nupkg` instead.

To run the Playwright tests against a site you started yourself:

```powershell
./build.ps1 run -Umbraco 19                                   # in one terminal
cd tests/e2e; npm ci; npx playwright install chromium         # in another
$env:UMBRACO_URL = 'https://localhost:<https port>'; npx playwright test   # + $env:FRONTEND_URL for headless packages
```
<!-- <<< kraftvaerk-shared:readme-development -->

### Dev sites

| Site | Umbraco | .NET | Backoffice | HTTP | Example frontend |
|------|---------|------|------------|------|------------------|
| `sites/v17` | 17.8.3 | net10.0 | https://localhost:44217/umbraco | http://localhost:54217 | http://localhost:3217 |
| `sites/v18` | 18.3.3 | net10.0 | https://localhost:44218/umbraco | http://localhost:54218 | http://localhost:3218 |
| `sites/v19` | 19.0.0-rc4 | net11.0 | https://localhost:44219/umbraco | http://localhost:54219 | http://localhost:3219 |

The sites share one uSync folder (`sites/uSync`). The "Test" blog post has a Block List and a Block Grid with
preview-enabled `testBlock`s, rendered by the example frontend (`example-frontend/server.js`, port from `PORT`;
`build.ps1 run`/`e2e` start it for you). Unit tests for one version:
`dotnet test tests/Kraftvaerk.Umbraco.Headless.BlockPreview.Tests -f net10.0 -p:UmbracoCmsVersion=18.3.3`.

### Repository layout

```
src/Kraftvaerk.Umbraco.Headless.BlockPreview/            the NuGet package (Razor class library, net10.0 + net11.0)
src/Kraftvaerk.Umbraco.Headless.BlockPreview.Extension/  backoffice extension (Vite + TypeScript + Lit)
tests/Kraftvaerk.Umbraco.Headless.BlockPreview.Tests/    xUnit unit tests (+ the shared tests in tests/Shared)
tests/e2e/                                               Playwright backoffice tests
sites/v17, sites/v18, sites/v19                          Umbraco dev sites (shared uSync content in sites/uSync)
example-frontend/                                        minimal Node frontend that renders previews
```

While working on the extension, `npm run dev` in `src/*.Extension` rebuilds on change (`OUT_DIR` redirects the output).
Build the package without Node with `-p:SkipExtensionBuild=true`. The assembly and namespaces keep their historical
name, `Kraftvaerk.Umbraco.Headless.BlockPreview.Backend`, so existing code that references them keeps compiling.

I develop up against my own headless project, [kasparboelkjeldsen/kjeldsen.dev](https://github.com/kasparboelkjeldsen/kjeldsen.dev);
the test block used here is also implemented there.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

This package is open source and licensed under the [MIT License](LICENSE).

I welcome contributions! If you find a bug, want to improve something, or have an idea for a feature, feel free to
open an issue or submit a pull request.

- Kaspar
