// Decides what to ask for next while someone looks at the camera. No camera or screen code, so it can be tested.

import type { FaceEngine } from './engine'
import { averageTemplate, faceBrightness, headTurn, similarityScore, type Face, type Pixels } from './geometry'

export type ScanMode = 'enrol' | 'check'
export type Prompt = 'look' | 'one_person' | 'closer' | 'light' | 'left' | 'right' | 'hold' | 'photo'
export type Step = { prompt: Prompt; progress: number; templates?: number[][] }

const STRAIGHT = 0.25
const TURNED = 0.34
const TOO_FAR = 0.95
const MIN_FACE = 0.24
const MIN_BRIGHTNESS = 45
const FRONT_FRAMES = 3
/** Average over the straight-ahead frames. */
const MIN_REALNESS = 0.6
/** A turned view of the same person scores lower than a straight one, but a swapped person far lower. */
const SAME_PERSON = 0.42

/**
 * One scan: a few straight-ahead frames, then a head turn, which a printed photo can't do.
 * Setup asks for both turns, in order; check-in asks for one, picked at random.
 */
export class FaceScan {
  private front: Float32Array[] = []
  private realness: number[] = []
  private turned: Float32Array[] = []
  private readonly turns: ('left' | 'right')[]

  constructor(private readonly engine: FaceEngine, private readonly mode: ScanMode, random: () => number = Math.random) {
    this.turns = mode === 'enrol' ? ['left', 'right'] : [random() < 0.5 ? 'left' : 'right']
  }

  async next(image: Pixels): Promise<Step> {
    const faces = (await this.engine.detect(image)).filter((f) => f.width > image.width * 0.1)
    if (faces.length !== 1) {
      this.reset()
      return this.ask(faces.length ? 'one_person' : 'look')
    }
    const face = faces[0]
    if (face.width < image.width * MIN_FACE) return this.ask('closer')
    if (faceBrightness(image, face) < MIN_BRIGHTNESS) return this.ask('light')
    return this.front.length < FRONT_FRAMES ? this.takeFront(image, face) : this.takeTurn(image, face)
  }

  private async takeFront(image: Pixels, face: Face): Promise<Step> {
    if (Math.abs(headTurn(face)) > STRAIGHT) return this.ask('look')
    const template = await this.engine.describe(image, face)
    if (this.front.length && similarityScore(this.front[0], template) < SAME_PERSON) {
      this.reset()
      return this.ask('look')
    }
    this.front.push(template)
    this.realness.push(await this.engine.realness(image, face))
    if (this.front.length < FRONT_FRAMES) return this.ask('hold')
    if (this.realness.reduce((a, b) => a + b, 0) / FRONT_FRAMES < MIN_REALNESS) {
      this.reset()
      return this.ask('photo')
    }
    return this.ask(this.turns[0])
  }

  private async takeTurn(image: Pixels, face: Face): Promise<Step> {
    const wanted = this.turns[this.turned.length]
    const turn = headTurn(face) * (wanted === 'left' ? 1 : -1)
    if (turn < TURNED || turn > TOO_FAR) return this.ask(wanted)
    const template = await this.engine.describe(image, face)
    if (similarityScore(averageTemplate(this.front), template) < SAME_PERSON) return this.ask(wanted)
    this.turned.push(template)
    if (this.turned.length < this.turns.length) return this.ask(this.turns[this.turned.length])
    const front = averageTemplate(this.front)
    const templates = (this.mode === 'enrol' ? [front, ...this.turned] : [front]).map((t) => Array.from(t, (n) => Number(n.toFixed(6))))
    this.reset()
    return { prompt: 'hold', progress: 1, templates }
  }

  private ask(prompt: Prompt): Step {
    return { prompt, progress: (this.front.length + this.turned.length) / (FRONT_FRAMES + this.turns.length) }
  }

  private reset() {
    this.front = []
    this.realness = []
    this.turned = []
  }
}
