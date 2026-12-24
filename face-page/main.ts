// The camera page inside the native apps (npm run build:face). The app does all the networking:
// the page hands it the finished scan and shows the reply. Options come in the address, after #.

import { mountFaceCapture, type ScanReply } from '../src/face/capture'
import { FACE_TEXT_EN } from '../src/face/text'

declare global {
  interface Window {
    webkit?: { messageHandlers?: { face?: { postMessage(body: string): void } } }
    FaceHost?: { postMessage(body: string): void }
    faceReply?: (reply: ScanReply | null) => void
  }
}

const options = new URLSearchParams(location.hash.slice(1))
document.documentElement.dataset.theme = options.get('theme') ?? 'light'

mountFaceCapture(document.getElementById('face')!, {
  mode: options.get('mode') === 'enrol' ? 'enrol' : 'check',
  repeat: options.get('repeat') === '1',
  text: FACE_TEXT_EN,
  onScan: (templates) => new Promise((resolve) => {
    window.faceReply = resolve
    const body = JSON.stringify({ templates })
    if (window.webkit?.messageHandlers?.face) window.webkit.messageHandlers.face.postMessage(body)
    else if (window.FaceHost) window.FaceHost.postMessage(body)
    else resolve({ ok: true, message: `Scan finished (${templates.length})` })
  }),
})
