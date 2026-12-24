import { defineConfig } from 'vite'

export default defineConfig({
  server: { host: '127.0.0.1', port: 8790, strictPort: false, fs: { allow: ['.', '../content/worlds'] } },
  optimizeDeps: { include: ['three', 'three/addons/loaders/GLTFLoader.js'] },
})
