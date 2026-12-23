import { defineConfig } from "vite";

// The window is plain Preact: JSX compiled by esbuild, no plugins.
export default defineConfig({
  base: "./",
  esbuild: { jsx: "automatic", jsxImportSource: "preact" },
  // AZEROTH_CAPITAL_LANG=xx (the pseudo-locale, or a catalogue's code)
  // reaches the window as it reaches the engine (docs/TRANSLATING.md).
  envPrefix: ["VITE_", "AZEROTH_CAPITAL_LANG"],
  // The checks that run outside the window (../scripts/desktop-*-check.ts)
  // draw with the window's own Preact, bundled with them.
  resolve: { dedupe: ["preact"] },
  ssr: { noExternal: ["preact", "lucide-preact"] },
  build: { outDir: "dist", target: "es2022", sourcemap: false, chunkSizeWarningLimit: 1500 },
  // The catalogues live beside the other surfaces' (../i18n/app).
  server: { port: 5173, strictPort: true, proxy: { "/api": "http://127.0.0.1:4173" }, fs: { allow: [".", "../i18n"] } },
});
