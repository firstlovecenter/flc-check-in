import { cpSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vite'

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url))

// The face scan page bundled inside the native apps: dist-face/, about 36 MB, works offline.
export default defineConfig({
  root: at('./face-page'),
  base: './',
  publicDir: false,
  build: { outDir: at('./dist-face'), emptyOutDir: true, target: ['safari16.4', 'chrome91'] },
  plugins: [{ name: 'face-models', closeBundle: () => cpSync(at('./public/face'), at('./dist-face/face'), { recursive: true }) }],
})
