// Builds the demo copy into dist-demo (npm run demo:build). Kept apart from the app's own
// vite.config.ts, so no demo code can reach the live app's build.
import path from 'node:path';
import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

const root = import.meta.dirname;
export default defineConfig({
  root,
  // The app's public files (icons, fonts) plus the demo database are copied by demo:build.
  publicDir: path.join(root, 'public'),
  plugins: [react()],
  define: {
    __DEMO_BUILD__: JSON.stringify(String(Date.now())),
    // Fixed here, so no real project address or key can be picked up from the environment.
    'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://demo.invalid'),
    'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY': JSON.stringify('sb_publishable_demo'),
  },
  envDir: false,
  optimizeDeps: { exclude: ['@electric-sql/pglite'] }, // it loads its own .wasm files
  build: { outDir: path.join(root, '../dist-demo'), emptyOutDir: true, sourcemap: false, target: 'es2022' },
});
