// Pure maths for the face engine. No browser or network code, so it can be tested anywhere.

export type Point = { x: number; y: number }
export type Pixels = { data: Uint8ClampedArray; width: number; height: number }
/** Landmarks: the person's right eye, left eye, nose tip, right and left mouth corners. */
export type Face = { x: number; y: number; width: number; height: number; score: number; landmarks: Point[] }

const STRIDES = [8, 16, 32]
export const TEMPLATE_SIZE = 128
export const ALIGNED_SIZE = 112
/** Where SFace expects the five landmarks in its 112×112 input. */
const ALIGNED_POINTS: Point[] = [
  { x: 38.2946, y: 51.6963 }, { x: 73.5318, y: 51.5014 }, { x: 56.0252, y: 71.7366 },
  { x: 41.5493, y: 92.3655 }, { x: 70.7299, y: 92.2041 },
]

/** Turns YuNet's raw outputs into faces, best first, overlaps removed. */
export function decodeFaces(outputs: Record<string, Float32Array>, size: number, minScore: number): Face[] {
  const found: Face[] = []
  for (const stride of STRIDES) {
    const cells = size / stride
    const cls = outputs[`cls_${stride}`], obj = outputs[`obj_${stride}`]
    const box = outputs[`bbox_${stride}`], points = outputs[`kps_${stride}`]
    for (let i = 0; i < cells * cells; i++) {
      const score = Math.sqrt(clamp01(cls[i]) * clamp01(obj[i]))
      if (score < minScore) continue
      const col = i % cells, row = Math.floor(i / cells)
      const width = Math.exp(box[i * 4 + 2]) * stride, height = Math.exp(box[i * 4 + 3]) * stride
      found.push({
        x: (col + box[i * 4]) * stride - width / 2,
        y: (row + box[i * 4 + 1]) * stride - height / 2,
        width, height, score,
        landmarks: Array.from({ length: 5 }, (_, n) => ({
          x: (points[i * 10 + n * 2] + col) * stride, y: (points[i * 10 + n * 2 + 1] + row) * stride,
        })),
      })
    }
  }
  found.sort((a, b) => b.score - a.score)
  const kept: Face[] = []
  for (const face of found) if (kept.every((k) => overlap(k, face) < 0.3)) kept.push(face)
  return kept
}

/** Straightens and crops the face to SFace's input: planar RGB, 0–255. */
export function alignFace(image: Pixels, landmarks: Point[]): Float32Array {
  const { a, b, tx, ty } = similarity(ALIGNED_POINTS, landmarks)
  return sample(image, ALIGNED_SIZE, 'rgb', (x, y) => ({ x: a * x - b * y + tx, y: b * x + a * y + ty }))
}

/** Square crop around the face with its surroundings, which the photo check needs. Planar BGR, 0–255. */
export function cropAround(image: Pixels, face: Face, scale: number, size: number): Float32Array {
  const fit = Math.min((image.height - 1) / face.height, (image.width - 1) / face.width, scale)
  const width = face.width * fit, height = face.height * fit
  const left = Math.min(Math.max(face.x + face.width / 2 - width / 2, 0), image.width - width)
  const top = Math.min(Math.max(face.y + face.height / 2 - height / 2, 0), image.height - height)
  return sample(image, size, 'bgr', (x, y) => ({ x: left + (x + 0.5) * width / size - 0.5, y: top + (y + 0.5) * height / size - 0.5 }))
}

export function normalise(v: ArrayLike<number>): Float32Array {
  let sum = 0
  for (let i = 0; i < v.length; i++) sum += v[i] * v[i]
  const length = Math.sqrt(sum) || 1
  return Float32Array.from(v, (n) => n / length)
}

export function similarityScore(a: ArrayLike<number>, b: ArrayLike<number>): number {
  let sum = 0
  for (let i = 0; i < a.length; i++) sum += a[i] * b[i]
  return sum
}

export function averageTemplate(templates: Float32Array[]): Float32Array {
  return normalise(templates[0].map((_, i) => templates.reduce((sum, t) => sum + t[i], 0)))
}

/** How far the head is turned: 0 is straight ahead, positive is towards the person's own left. */
export function headTurn({ landmarks: [rightEye, leftEye, nose] }: Face): number {
  const dx = leftEye.x - rightEye.x, dy = leftEye.y - rightEye.y
  const along = ((nose.x - rightEye.x) * dx + (nose.y - rightEye.y) * dy) / (dx * dx + dy * dy || 1)
  return (along - 0.5) * 2
}

/** Average brightness (0–255) of the face itself. */
export function faceBrightness(image: Pixels, face: Face): number {
  let sum = 0, count = 0
  const x1 = Math.min(image.width, face.x + face.width), y1 = Math.min(image.height, face.y + face.height)
  for (let y = Math.max(0, Math.floor(face.y)); y < y1; y += 4) {
    for (let x = Math.max(0, Math.floor(face.x)); x < x1; x += 4) {
      const at = (y * image.width + x) * 4
      sum += 0.299 * image.data[at] + 0.587 * image.data[at + 1] + 0.114 * image.data[at + 2]
      count++
    }
  }
  return count ? sum / count : 0
}

const clamp01 = (n: number) => Math.min(1, Math.max(0, n))

function overlap(a: Face, b: Face): number {
  const w = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x)
  const h = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y)
  if (w <= 0 || h <= 0) return 0
  return (w * h) / (a.width * a.height + b.width * b.height - w * h)
}

/** Best rotation, scale and shift taking `from` onto `to` (least squares). */
function similarity(from: Point[], to: Point[]) {
  const mean = (p: Point[]) => ({ x: p.reduce((s, q) => s + q.x, 0) / p.length, y: p.reduce((s, q) => s + q.y, 0) / p.length })
  const mf = mean(from), mt = mean(to)
  let dot = 0, cross = 0, size = 0
  from.forEach((p, i) => {
    const fx = p.x - mf.x, fy = p.y - mf.y, gx = to[i].x - mt.x, gy = to[i].y - mt.y
    dot += fx * gx + fy * gy
    cross += fx * gy - fy * gx
    size += fx * fx + fy * fy
  })
  const a = dot / size, b = cross / size
  return { a, b, tx: mt.x - a * mf.x + b * mf.y, ty: mt.y - b * mf.x - a * mf.y }
}

function sample(image: Pixels, size: number, order: 'rgb' | 'bgr', source: (x: number, y: number) => Point): Float32Array {
  const { data, width, height } = image
  const out = new Float32Array(3 * size * size)
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const p = source(x, y)
      const x0 = Math.floor(p.x), y0 = Math.floor(p.y), fx = p.x - x0, fy = p.y - y0
      for (let c = 0; c < 3; c++) {
        let value = 0
        for (const [dx, dy, weight] of [[0, 0, (1 - fx) * (1 - fy)], [1, 0, fx * (1 - fy)], [0, 1, (1 - fx) * fy], [1, 1, fx * fy]]) {
          const px = x0 + dx, py = y0 + dy
          if (px >= 0 && py >= 0 && px < width && py < height) value += weight * data[(py * width + px) * 4 + c]
        }
        out[(order === 'rgb' ? c : 2 - c) * size * size + y * size + x] = value
      }
    }
  }
  return out
}
