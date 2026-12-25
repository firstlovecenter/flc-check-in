// The camera page inside the native apps (npm run build:face). The app does all the networking:
// the page hands it the finished scan and shows the reply. Options come in the address, after #.

import { mountFaceCapture, type FaceText, type ScanReply } from '../src/face/capture'
import { FACE_TEXT_DE, FACE_TEXT_EN, FACE_TEXT_PT } from '../src/face/text'
import es from '../src/locales/es.json'
import fr from '../src/locales/fr.json'

declare global {
  interface Window {
    webkit?: { messageHandlers?: { face?: { postMessage(body: string): void } } }
    FaceHost?: { postMessage(body: string): void }
    faceReply?: (reply: ScanReply | null) => void
  }
}

const TEXT: Record<string, FaceText> = { es: es.face.scan, fr: fr.face.scan, de: FACE_TEXT_DE, pt: FACE_TEXT_PT }

const options = new URLSearchParams(location.hash.slice(1))
document.documentElement.dataset.theme = options.get('theme') ?? 'light'

mountFaceCapture(document.getElementById('face')!, {
  mode: options.get('mode') === 'enrol' ? 'enrol' : 'check',
  repeat: options.get('repeat') === '1',
  text: TEXT[options.get('lang') ?? 'en'] ?? FACE_TEXT_EN,
  onScan: (templates) => new Promise((resolve) => {
    window.faceReply = resolve
    const body = JSON.stringify({ templates })
    if (window.webkit?.messageHandlers?.face) window.webkit.messageHandlers.face.postMessage(body)
    else if (window.FaceHost) window.FaceHost.postMessage(body)
    else resolve({ ok: true, message: `Scan finished (${templates.length})` })
  }),
})
