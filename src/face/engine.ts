// Finds a face, checks it isn't a photo and turns it into 128 numbers, all on this device.
// Models: YuNet (MIT) finds, MiniFASNet (Apache 2.0) checks, SFace (Apache 2.0) describes.

import { ALIGNED_SIZE, alignFace, cropAround, decodeFaces, normalise, type Face, type Pixels } from './geometry'

type Tensor = { data: Float32Array }
type Session = { inputNames: readonly string[]; run(feeds: Record<string, unknown>): Promise<Record<string, Tensor>> }
export type Runtime = { Tensor: new (type: 'float32', data: Float32Array, dims: number[]) => unknown }
export type Models = { detector: Session; describer: Session; photoCheck: Session }

const DETECT_SIZE = 320
const PHOTO_CHECK_SIZE = 80
const PHOTO_CHECK_SCALE = 2.7

export class FaceEngine {
  constructor(private readonly ort: Runtime, private readonly models: Models) {}

  async detect(image: Pixels, minScore = 0.7): Promise<Face[]> {
    const scale = Math.min(DETECT_SIZE / image.width, DETECT_SIZE / image.height)
    const input = new Float32Array(3 * DETECT_SIZE * DETECT_SIZE)
    const plane = DETECT_SIZE * DETECT_SIZE
    const w = Math.floor(image.width * scale), h = Math.floor(image.height * scale)
    for (let y = 0; y < h; y++) {
      const row = Math.min(image.height - 1, Math.floor(y / scale)) * image.width
      for (let x = 0; x < w; x++) {
        const from = (row + Math.min(image.width - 1, Math.floor(x / scale))) * 4, to = y * DETECT_SIZE + x
        input[to] = image.data[from + 2]
        input[plane + to] = image.data[from + 1]
        input[2 * plane + to] = image.data[from]
      }
    }
    const raw = await this.run(this.models.detector, input, DETECT_SIZE)
    const outputs = Object.fromEntries(Object.entries(raw).map(([name, t]) => [name, t.data]))
    return decodeFaces(outputs, DETECT_SIZE, minScore).map((f) => ({
      ...f, x: f.x / scale, y: f.y / scale, width: f.width / scale, height: f.height / scale,
      landmarks: f.landmarks.map((p) => ({ x: p.x / scale, y: p.y / scale })),
    }))
  }

  async describe(image: Pixels, face: Face): Promise<Float32Array> {
    const out = await this.run(this.models.describer, alignFace(image, face.landmarks), ALIGNED_SIZE)
    return normalise(Object.values(out)[0].data)
  }

  /** 0–1: how likely this is a real face, not a print or a screen. */
  async realness(image: Pixels, face: Face): Promise<number> {
    const out = await this.run(this.models.photoCheck, cropAround(image, face, PHOTO_CHECK_SCALE, PHOTO_CHECK_SIZE), PHOTO_CHECK_SIZE)
    const scores = Object.values(out)[0].data
    const powers = Array.from(scores, (s) => Math.exp(s - Math.max(...scores)))
    return powers[1] / powers.reduce((a, b) => a + b, 0)
  }

  private run(session: Session, data: Float32Array, size: number) {
    return session.run({ [session.inputNames[0]]: new this.ort.Tensor('float32', data, [1, 3, size, size]) })
  }
}
