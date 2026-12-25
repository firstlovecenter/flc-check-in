import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import handler from '../../api/device-id.js'
import { getDeviceFingerprint } from './deviceFingerprint'

const A = 'a'.repeat(64)
const B = 'b'.repeat(64)

function call(id: unknown, cookie?: string) {
  const res: any = { headers: {}, setHeader(k: string, v: string) { this.headers[k] = v }, status(c: number) { this.code = c; return this }, json(b: any) { this.body = b; return this } }
  handler({ method: 'POST', headers: { cookie }, body: { id } }, res)
  return res
}

describe('device-id endpoint', () => {
  it('keeps the first id a browser sent', () => {
    expect(call(A).body).toEqual({ id: A })
    expect(call(A).headers['Set-Cookie']).toContain(`flc_device=${A}; HttpOnly`)
    expect(call(B, `x=1; flc_device=${A}`).body).toEqual({ id: A })
  })
  it('refuses anything that is not an id', () => {
    for (const bad of [undefined, '', 'x', `${A}; Path=/`, `app:${A}`, { a: 1 }]) expect(call(bad).code).toBe(400)
    expect(call(B, `flc_device=${A}zz`).body).toEqual({ id: B })
  })
})

describe('getDeviceFingerprint on the website', () => {
  const store = () => {
    const m = new Map<string, string>()
    return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => { m.set(k, v) } }
  }
  beforeEach(() => { vi.stubGlobal('localStorage', store()); vi.stubGlobal('sessionStorage', store()) })
  afterEach(() => { vi.unstubAllGlobals() })
  it('takes back the id from the cookie after storage was wiped', async () => {
    localStorage.setItem('flc.checkin.fp.local', B)
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ id: A }))))
    expect(await getDeviceFingerprint()).toBe(A)
    expect(localStorage.getItem('flc.checkin.fp.local')).toBe(A)
  })
  it('uses the stored id offline, and asks again next time', async () => {
    localStorage.setItem('flc.checkin.fp.local', B)
    const fetch = vi.fn(async () => { throw new TypeError('offline') })
    vi.stubGlobal('fetch', fetch)
    expect(await getDeviceFingerprint()).toBe(B)
    expect(await getDeviceFingerprint()).toBe(B)
    expect(fetch).toHaveBeenCalledTimes(2)
  })
})
