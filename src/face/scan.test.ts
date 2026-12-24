import { describe, expect, it } from 'vitest'
import type { FaceEngine } from './engine'
import { alignFace, headTurn, normalise, type Face, type Pixels } from './geometry'
import { FaceScan } from './scan'

const image = (level = 150): Pixels => ({ width: 400, height: 400, data: new Uint8ClampedArray(400 * 400 * 4).fill(level) })
/** turn: 0 straight, positive to the person's own left. */
const face = (turn = 0, width = 160): Face => ({
  x: 120, y: 120, width, height: 180, score: 0.9,
  landmarks: [{ x: 160, y: 180 }, { x: 240, y: 180 }, { x: 200 + turn * 40, y: 210 }, { x: 170, y: 250 }, { x: 230, y: 250 }],
})
const person = (n: number) => normalise(Array.from({ length: 128 }, (_, i) => Math.sin(i * n + n)))

function camera() {
  const now = { faces: [face()], who: person(1), realness: 0.95, level: 150 }
  const engine = {
    detect: async () => now.faces, describe: async () => now.who, realness: async () => now.realness,
  } as unknown as FaceEngine
  return { now, engine }
}
const run = async (scan: FaceScan, times: number, level = 150) => {
  let step = await scan.next(image(level))
  for (let i = 1; i < times; i++) step = await scan.next(image(level))
  return step
}

describe('FaceScan', () => {
  it('check-in finishes after straight frames and the turn it asked for', async () => {
    const { now, engine } = camera()
    const scan = new FaceScan(engine, 'check', () => 0.9)
    expect((await run(scan, 3)).prompt).toBe('right')
    now.faces = [face(0.5)]
    expect((await scan.next(image())).templates).toBeUndefined()
    now.faces = [face(-0.5)]
    const done = await scan.next(image())
    expect(done.templates).toHaveLength(1)
    expect(done.templates![0]).toHaveLength(128)
  })

  it('setup returns straight, left and right', async () => {
    const { now, engine } = camera()
    const scan = new FaceScan(engine, 'enrol')
    expect((await run(scan, 3)).prompt).toBe('left')
    now.faces = [face(0.5)]
    expect((await scan.next(image())).prompt).toBe('right')
    now.faces = [face(-0.5)]
    expect((await scan.next(image())).templates).toHaveLength(3)
  })

  it('a photo or screen never gets to the head turn', async () => {
    const { now, engine } = camera()
    now.realness = 0.2
    expect((await run(new FaceScan(engine, 'check'), 3)).prompt).toBe('photo')
  })

  it('someone else stepping in for the turn does not finish the scan', async () => {
    const { now, engine } = camera()
    const scan = new FaceScan(engine, 'check', () => 0)
    await run(scan, 3)
    now.who = person(2)
    now.faces = [face(0.5)]
    expect((await scan.next(image())).templates).toBeUndefined()
  })

  it('starts over when a second person appears or the face leaves', async () => {
    const { now, engine } = camera()
    const scan = new FaceScan(engine, 'check', () => 0)
    await run(scan, 3)
    now.faces = [face(), face()]
    expect(await scan.next(image())).toEqual({ prompt: 'one_person', progress: 0 })
    now.faces = []
    expect((await scan.next(image())).prompt).toBe('look')
  })

  it('asks for more light or a closer face', async () => {
    const { now, engine } = camera()
    expect((await run(new FaceScan(engine, 'check'), 1, 10)).prompt).toBe('light')
    now.faces = [face(0, 60)]
    expect((await run(new FaceScan(engine, 'check'), 1)).prompt).toBe('closer')
  })
})

describe('geometry', () => {
  it('reads a turn to the left as positive', () => {
    expect(headTurn(face(0.5))).toBeCloseTo(0.5)
    expect(headTurn(face(-0.5))).toBeCloseTo(-0.5)
  })
  it('gives the describer red, green, blue planes', () => {
    const red = image(0)
    for (let i = 0; i < red.data.length; i += 4) red.data[i] = 200
    const out = alignFace(red, face().landmarks)
    const middle = 56 * 112 + 56
    expect([out[middle], out[112 * 112 + middle], out[2 * 112 * 112 + middle]].map(Math.round)).toEqual([200, 0, 0])
  })
})
