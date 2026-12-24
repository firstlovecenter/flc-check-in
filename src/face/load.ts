import * as ort from 'onnxruntime-web/wasm'
import wasmUrl from 'onnxruntime-web/ort-wasm-simd-threaded.wasm?url'
import { FaceEngine } from './engine'

let loading: Promise<FaceEngine> | null = null

/** Loads the models once (about 25 MB, then cached). A failed load can be tried again. */
export function loadFaceEngine(): Promise<FaceEngine> {
  loading ??= load().catch((err) => { loading = null; throw err })
  return loading
}

async function load(): Promise<FaceEngine> {
  const base = `${import.meta.env.BASE_URL}face/`
  const [wasm, detector, describer, photoCheck] = await Promise.all(
    [wasmUrl, `${base}detect.onnx`, `${base}describe.onnx`, `${base}photo-check.onnx`].map(download))
  ort.env.wasm.numThreads = 1
  ort.env.wasm.wasmBinary = wasm
  ort.env.logLevel = 'error'
  const open = (model: ArrayBuffer) => ort.InferenceSession.create(model, { executionProviders: ['wasm'] })
  // One at a time: the runtime can't start twice at once.
  const models = { detector: await open(detector), describer: await open(describer), photoCheck: await open(photoCheck) }
  return new FaceEngine(ort as any, models as any)
}

async function download(url: string): Promise<ArrayBuffer> {
  const res = await fetch(url)
  if (!res.ok) throw new Error(`Could not load ${url} (${res.status})`)
  return res.arrayBuffer()
}
