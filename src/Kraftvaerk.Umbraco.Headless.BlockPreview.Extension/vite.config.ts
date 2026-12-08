import { defineConfig } from "vite";

// Default: build straight into the package project's wwwroot, which ships as static web assets.
// OUT_DIR lets `npm run dev` write somewhere else (e.g. a site's wwwroot) while iterating.
const outDir =
    process.env.OUT_DIR ??
    "../Kraftvaerk.Umbraco.Headless.BlockPreview/wwwroot/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview";
const devMode = !!process.env.OUT_DIR;

export default defineConfig({
    build: {
        lib: {
            entry: "src/index.ts",
            formats: ["es"],
            fileName: "dist",
        },
        outDir,
        emptyOutDir: !devMode,
        sourcemap: true,
        rollupOptions: {
            external: [/^@umbraco/],
        },
    },
});
