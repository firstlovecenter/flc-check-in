import { cpSync, rmSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vite'

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url))

// The face scan page bundled inside the native apps: dist-face/, about 36 MB, works offline.
// Hineni iOS gets its copy here. FLC One keeps copies in its own repos: app/src/main/assets/face
// (Android) and Sources/HineniModule/FacePage (iOS).
export default defineConfig({
  root: at('./face-page'),
  base: './',
  publicDir: false,
  build: { outDir: at('./dist-face'), emptyOutDir: true, target: ['safari16.4', 'chrome91'] },
  plugins: [{ name: 'face-models', closeBundle: () => {
    const ios = at('./ios-native/Sources/Hineni/FacePage')
    cpSync(at('./public/face'), at('./dist-face/face'), { recursive: true })
    rmSync(ios, { recursive: true, force: true })
    cpSync(at('./dist-face'), ios, { recursive: true })
  } }],
})
