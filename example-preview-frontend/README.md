# Example Preview Frontend Target

Minimal Node/Express target for testing `Kraftvaerk.Umbraco.Headless.BlockPreview`.

## Run

```bash
npm install
npm start
```

Listens on `http://localhost:3001` by default (`PORT` overrides it) and exposes:

- `GET /` health message
- `POST /__blockpreview` returns HTML with a `#__preview` wrapper: the block's `text` property as a heading and
  `Content Type: <alias>` underneath (the e2e tests assert on that line).

The dev sites in `../sites` expect it on port `32<version>`:

```powershell
$env:PORT = 3219; npm start   # for sites/v19
```

`../build.ps1 run` and `../build.ps1 e2e` start and stop it for you.
