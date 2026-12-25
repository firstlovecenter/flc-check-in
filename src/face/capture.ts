// The camera view. Plain DOM, so the website and the page inside the native apps share it.

import { loadFaceEngine } from './load'
import { FaceScan, type Prompt, type ScanMode } from './scan'

export type FaceText = Record<Prompt | 'loading' | 'checking' | 'switchCamera' | 'cameraBlocked' | 'cameraMissing' | 'loadFailed' | 'retry', string>
export type ScanReply = { ok: boolean; message: string }
export type FaceCaptureOptions = {
  mode: ScanMode
  text: FaceText
  /** Keep going after each person (entrance tablet). */
  repeat?: boolean
  /** Return null when the caller takes over the screen. */
  onScan(templates: number[][]): Promise<ScanReply | null>
}

const FRAME_WIDTH = 480
const REPLY_MS = 1800
const RING = 2 * Math.PI * 47

export function mountFaceCapture(host: HTMLElement, options: FaceCaptureOptions): () => void {
  const { text } = options
  host.innerHTML = `
    <style>
      .face{display:flex;flex-direction:column;align-items:center;gap:16px;width:100%}
      .face-view{position:relative;width:min(100%,340px,60vh);aspect-ratio:1}
      .face-view video{position:absolute;inset:6%;width:88%;height:88%;object-fit:cover;border-radius:50%;background:#111;}
      .face[data-camera=user] video{transform:scaleX(-1)}
      .face-view svg{position:absolute;inset:0;transform:rotate(-90deg)}
      .face-view circle{fill:none;stroke-width:3;stroke:currentColor;opacity:.18}
      .face-view circle+circle{opacity:1;stroke:#FF4266;stroke-linecap:round;stroke-dasharray:${RING};stroke-dashoffset:${RING};transition:stroke-dashoffset .25s,stroke .25s}
      .face[data-state=ok] circle+circle{stroke:#16a34a}
      .face[data-state=error] circle+circle{stroke:#dc2626}
      .face p{margin:0;min-height:3em;font-size:18px;font-weight:600;line-height:1.5;text-align:center}
      .face-view .switch{position:absolute;right:4%;bottom:4%;width:48px;height:48px;padding:12px;background:#16181d;color:#fff}
      .face-view .switch svg{position:static;display:block;width:24px;height:24px;transform:none;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
      .face button{border:0;border-radius:999px;padding:12px 28px;font:inherit;font-weight:600;color:#fff;background:#FF4266}
      @media (prefers-reduced-motion:reduce){.face-view circle{transition:none!important}}
    </style>
    <div class="face"><div class="face-view"><video muted playsinline></video>
      <svg viewBox="0 0 100 100" aria-hidden="true"><circle cx="50" cy="50" r="47"/><circle cx="50" cy="50" r="47"/></svg>
      <button type="button" class="switch" hidden><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 11a8 8 0 0 0-14.9-3M4 4v4h4M4 13a8 8 0 0 0 14.9 3M20 20v-4h-4"/></svg></button></div>
      <p role="status" aria-live="polite"></p><button type="button" class="retry" hidden></button></div>`
  const root = host.querySelector<HTMLElement>('.face')!
  const video = host.querySelector('video')!
  const ring = host.querySelectorAll<SVGCircleElement>('.face-view > svg circle')[1]
  const message = host.querySelector('p')!
  const retry = host.querySelector<HTMLButtonElement>('.retry')!
  const flip = host.querySelector<HTMLButtonElement>('.switch')!
  retry.textContent = text.retry
  retry.onclick = () => { void start() }
  flip.setAttribute('aria-label', text.switchCamera)
  flip.onclick = () => {
    camera = camera === 'user' ? 'environment' : 'user'
    void start()
  }

  let camera: 'user' | 'environment' = 'user'
  /** Goes up when the camera restarts or the view closes, which ends the loop that was running. */
  let run = 0
  let stream: MediaStream | null = null

  const show = (words: string, progress = 0, state = '') => {
    if (message.textContent !== words) message.textContent = words
    ring.style.strokeDashoffset = String(RING * (1 - progress))
    root.dataset.state = state
  }
  const release = () => {
    stream?.getTracks().forEach((track) => track.stop())
    stream = null
  }

  async function start() {
    const mine = ++run
    const stopped = () => run !== mine
    retry.hidden = true
    release()
    show(text.loading)
    root.dataset.camera = camera
    flip.hidden = true
    let engine
    try {
      const loading = loadFaceEngine()
      loading.catch(() => {}) // Reported below, once the camera has answered.
      // The camera shows straight away. Loading the first time can take a few seconds.
      try {
        const opened = await openCamera(camera)
        if (stopped()) return opened.getTracks().forEach((track) => track.stop())
        stream = opened
        video.srcObject = opened
        await video.play()
      } catch (err) {
        if (stopped()) return
        const blocked = ['NotAllowedError', 'SecurityError'].includes((err as Error)?.name)
        fail(blocked ? text.cameraBlocked : text.cameraMissing)
        // The other camera may still work.
        flip.hidden = blocked || camera === 'user'
        return
      }
      const cameras = await navigator.mediaDevices.enumerateDevices().catch(() => [])
      if (stopped()) return
      flip.hidden = cameras.filter((d) => d.kind === 'videoinput').length < 2
      engine = await loading
      if (stopped()) return
    } catch (err) {
      console.error('[face]', err)
      return stopped() ? undefined : fail(text.loadFailed)
    }

    const canvas = document.createElement('canvas')
    const context = canvas.getContext('2d', { willReadFrequently: true })!
    let scan = new FaceScan(engine, options.mode)
    while (!stopped()) {
      // Lets the screen redraw; also slows down while the app is in the background.
      await new Promise(requestAnimationFrame)
      if (stopped()) return
      if (!stream?.active || stream.getVideoTracks()[0]?.readyState === 'ended') return fail(text.cameraMissing)
      if (video.readyState < 2 || !video.videoWidth) continue
      canvas.width = Math.min(FRAME_WIDTH, video.videoWidth)
      canvas.height = Math.round(canvas.width * video.videoHeight / video.videoWidth)
      context.drawImage(video, 0, 0, canvas.width, canvas.height)
      let step
      try {
        step = await scan.next(context.getImageData(0, 0, canvas.width, canvas.height))
      } catch (err) {
        console.error('[face]', err)
        return stopped() ? undefined : fail(text.loadFailed)
      }
      if (stopped()) return
      if (!step.templates) {
        show(text[step.prompt], step.progress)
        continue
      }
      show(text.checking, 1)
      flip.disabled = true // Switching now would lose the answer.
      const reply = await options.onScan(step.templates).catch(() => null)
      flip.disabled = false
      if (stopped()) return
      if (!reply) {
        flip.hidden = true
        return release()
      }
      show(reply.message, 1, reply.ok ? 'ok' : 'error')
      if (!options.repeat) {
        release()
        flip.hidden = true
        if (!reply.ok) retry.hidden = false
        return
      }
      await new Promise((resolve) => setTimeout(resolve, REPLY_MS))
      if (stopped()) return
      scan = new FaceScan(engine, options.mode, reply.ok ? new Float32Array(step.templates[0]) : null)
    }
  }

  function fail(words: string) {
    release()
    show(words, 0, 'error')
    retry.hidden = false
  }

  void start()
  return () => {
    run++
    release()
    host.replaceChildren()
  }
}

function openCamera(facingMode: 'user' | 'environment'): Promise<MediaStream> {
  if (!navigator.mediaDevices?.getUserMedia) return Promise.reject(new Error('No camera support'))
  return navigator.mediaDevices.getUserMedia({
    audio: false, video: { facingMode, width: { ideal: 640 }, height: { ideal: 480 } },
  })
}
