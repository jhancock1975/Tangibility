import { defineConfig } from 'vite';
import basicSsl from '@vitejs/plugin-basic-ssl';

// `npm run dev:lan` serves over HTTPS on the local network so a phone can open it.
// WebGPU needs a secure context, and a plain http://<lan-ip> page isn't one.
const lan = process.env.TANGIBILITY_LAN === '1';

export default defineConfig({
  plugins: lan ? [basicSsl()] : [],
  build: { target: 'esnext', chunkSizeWarningLimit: 4000 },
  server: { port: 5173, strictPort: false, fs: { allow: ['..'] }, host: lan ? '0.0.0.0' : undefined },
});
