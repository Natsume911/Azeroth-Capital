import { defineConfig } from "vite";

// The window is plain Preact: JSX compiled by esbuild, no plugins.
export default defineConfig({
  base: "./",
  esbuild: { jsx: "automatic", jsxImportSource: "preact" },
  build: { outDir: "dist", target: "es2022", sourcemap: false, chunkSizeWarningLimit: 1500 },
  server: { port: 5173, strictPort: true, proxy: { "/api": "http://127.0.0.1:4173" } },
});
