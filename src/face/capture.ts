// The camera view. Plain DOM, so the website and the page inside the native apps share it.

import { loadFaceEngine } from './load'
import { FaceScan, type Prompt, type ScanMode } from './scan'

export type FaceText = Record<Prompt | 'loading' | 'checking' | 'cameraBlocked' | 'cameraMissing' | 'loadFailed' | 'retry', string>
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
const REPLY_MS = 2500
const RING = 2 * Math.PI * 47

export function mountFaceCapture(host: HTMLElement, options: FaceCaptureOptions): () => void {
  const { text } = options
  host.innerHTML = `
    <style>
      .face{display:flex;flex-direction:column;align-items:center;gap:16px;width:100%}
      .face-view{position:relative;width:min(100%,340px,60vh);aspect-ratio:1}
      .face-view video{position:absolute;inset:6%;width:88%;height:88%;object-fit:cover;border-radius:50%;background:#111;transform:scaleX(-1)}
      .face-view svg{position:absolute;inset:0;transform:rotate(-90deg)}
      .face-view circle{fill:none;stroke-width:3;stroke:currentColor;opacity:.18}
      .face-view circle+circle{opacity:1;stroke:#FF4266;stroke-linecap:round;stroke-dasharray:${RING};stroke-dashoffset:${RING};transition:stroke-dashoffset .25s,stroke .25s}
      .face[data-state=ok] circle+circle{stroke:#16a34a}
      .face[data-state=error] circle+circle{stroke:#dc2626}
      .face p{margin:0;min-height:3em;font-size:18px;font-weight:600;line-height:1.5;text-align:center}
      .face button{border:0;border-radius:999px;padding:12px 28px;font:inherit;font-weight:600;color:#fff;background:#FF4266}
      @media (prefers-reduced-motion:reduce){.face-view circle{transition:none!important}}
    </style>
    <div class="face"><div class="face-view"><video muted playsinline></video>
      <svg viewBox="0 0 100 100" aria-hidden="true"><circle cx="50" cy="50" r="47"/><circle cx="50" cy="50" r="47"/></svg></div>
      <p role="status" aria-live="polite"></p><button type="button" hidden></button></div>`
  const root = host.querySelector<HTMLElement>('.face')!
  const video = host.querySelector('video')!
  const ring = host.querySelectorAll('circle')[1]
  const message = host.querySelector('p')!
  const retry = host.querySelector('button')!
  retry.textContent = text.retry
  retry.onclick = () => { void start() }

  let stopped = false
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
    retry.hidden = true
    release()
    show(text.loading)
    let engine
    try {
      const [opened, loaded] = await Promise.allSettled([openCamera(), loadFaceEngine()])
      if (opened.status === 'fulfilled') stream = opened.value
      if (stopped) return release()
      if (opened.status === 'rejected') {
        const blocked = ['NotAllowedError', 'SecurityError'].includes((opened.reason as Error)?.name)
        return fail(blocked ? text.cameraBlocked : text.cameraMissing)
      }
      if (loaded.status === 'rejected') {
        console.error('[face]', loaded.reason)
        return fail(text.loadFailed)
      }
      engine = loaded.value
      video.srcObject = stream
      await video.play()
    } catch (err) {
      console.error('[face]', err)
      return stopped ? undefined : fail(text.cameraMissing)
    }

    const canvas = document.createElement('canvas')
    const context = canvas.getContext('2d', { willReadFrequently: true })!
    let scan = new FaceScan(engine, options.mode)
    while (!stopped) {
      // Lets the screen redraw; also slows down while the app is in the background.
      await new Promise(requestAnimationFrame)
      if (stopped) return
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
        return fail(text.loadFailed)
      }
      if (stopped) return
      if (!step.templates) {
        show(text[step.prompt], step.progress)
        continue
      }
      show(text.checking, 1)
      const reply = await options.onScan(step.templates).catch(() => null)
      if (stopped || !reply) return release()
      show(reply.message, 1, reply.ok ? 'ok' : 'error')
      if (!options.repeat) {
        release()
        if (!reply.ok) retry.hidden = false
        return
      }
      await new Promise((resolve) => setTimeout(resolve, REPLY_MS))
      scan = new FaceScan(engine, options.mode)
    }
  }

  function fail(words: string) {
    release()
    show(words, 0, 'error')
    retry.hidden = false
  }

  void start()
  return () => {
    stopped = true
    release()
    host.replaceChildren()
  }
}

function openCamera(): Promise<MediaStream> {
  if (!navigator.mediaDevices?.getUserMedia) return Promise.reject(new Error('No camera support'))
  return navigator.mediaDevices.getUserMedia({
    audio: false, video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 } },
  })
}
