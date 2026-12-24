import { afterEach, describe, expect, it, vi } from 'vitest'
import { parseCoordinates, parsePhoton, searchPlaces } from './placeSearch'

const feature = (name: string, lat: number, lng: number) => ({
  properties: { name, district: 'East Legon', city: 'Accra', country: 'Ghana' }, geometry: { coordinates: [lng, lat] },
})
const accra = { lat: 5.6, lng: -0.18 }
const reply = (body: unknown, ok = true) => ({ ok, status: ok ? 200 : 500, json: async () => body })

afterEach(() => vi.unstubAllGlobals())

describe('parseCoordinates', () => {
  it('reads coordinates and full map links', () => {
    expect(parseCoordinates('5.6037, -0.1870')).toEqual({ lat: 5.6037, lng: -0.187 })
    expect(parseCoordinates('https://www.google.com/maps/place/X/@5.60,-0.20,17z/data=!3m1!3d5.6223!4d-0.1734')).toEqual({ lat: 5.6223, lng: -0.1734 })
    expect(parseCoordinates('https://maps.google.com/?q=5.6223,-0.1734')).toEqual({ lat: 5.6223, lng: -0.1734 })
  })
  it('leaves names alone', () => {
    for (const q of ['Accra Mall', '37 Military Hospital', '95.0, 10.0', 'https://maps.app.goo.gl/abc']) expect(parseCoordinates(q), q).toBeNull()
  })
})

describe('searchPlaces', () => {
  it('drops duplicates', () => {
    expect(parsePhoton({ features: [feature('Accra Mall', 5.6223, -0.1734), feature('Accra Mall', 5.6224, -0.1735)] }))
      .toEqual([{ name: 'Accra Mall', address: 'East Legon, Accra, Ghana', lat: 5.6223, lng: -0.1734 }])
  })
  it('searches Ghana first, then the world', async () => {
    const fetchMock = vi.fn().mockResolvedValueOnce(reply({ features: [] })).mockResolvedValueOnce(reply({ features: [feature('Wembley', 51.5, -0.28)] }))
    vi.stubGlobal('fetch', fetchMock)
    expect((await searchPlaces('Wembley', accra))[0].name).toBe('Wembley')
    expect(fetchMock.mock.calls[0][0]).toContain('bbox=')
    expect(fetchMock.mock.calls[1][0]).not.toContain('bbox=')
  })
  it('falls back to Nominatim, and tells "nothing found" apart from "unavailable"', async () => {
    vi.stubGlobal('fetch', vi.fn(async (url: string) => (url.includes('nominatim') ? reply([]) : reply({}, false))))
    expect(await searchPlaces('zzz', accra)).toEqual([])
    vi.stubGlobal('fetch', vi.fn(async () => reply({}, false)))
    await expect(searchPlaces('zzz', accra)).rejects.toThrow('unavailable')
  })
})
