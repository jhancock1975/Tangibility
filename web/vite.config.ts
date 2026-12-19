import { defineConfig } from 'vite';

export default defineConfig({
  build: { target: 'esnext', chunkSizeWarningLimit: 4000 },
  server: { port: 5173, strictPort: false, fs: { allow: ['..'] } },
});
