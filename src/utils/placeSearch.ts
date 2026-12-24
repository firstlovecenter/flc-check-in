// Venue lookup on OpenStreetMap data. Photon handles typing and typos and ranks
// by distance, so it is safe to call as the user types; Nominatim, which
// forbids that, is only the fallback. The iOS and FLC One apps do the same.

export type Place = { name: string; address: string; lat: number; lng: number }

export const MIN_PLACE_QUERY = 3
const LIMIT = 8

const inGhana = (lat: number, lng: number) => lat >= 4.5 && lat <= 11.2 && lng >= -3.3 && lng <= 1.3

const PAIR = /^\(?\s*(-?\d{1,2}(?:\.\d+)?)°?\s*[,\s]\s*(-?\d{1,3}(?:\.\d+)?)°?\s*\)?$/
const LINKS = [
  /!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)/,
  /[?&](?:q|query|ll|daddr|destination)=(?:loc:)?(-?\d+\.\d+)(?:,|%2C)\+?(-?\d+\.\d+)/i,
  /@(-?\d+\.\d+),(-?\d+\.\d+)/,
]

/** "5.6037, -0.1870", or a full Google/Apple Maps link that carries coordinates. */
export function parseCoordinates(text: string): { lat: number; lng: number } | null {
  const q = text.trim()
  const match = /^http/i.test(q)
    ? LINKS.reduce<RegExpExecArray | null>((found, re) => found ?? re.exec(q), null)
    : PAIR.exec(q)
  if (!match) return null
  const lat = Number(match[1])
  const lng = Number(match[2])
  return Math.abs(lat) <= 90 && Math.abs(lng) <= 180 ? { lat, lng } : null
}

/** OpenStreetMap often lists one place several times: as a building, an area and a point. */
function withoutDuplicates(places: Place[]): Place[] {
  return places.filter((p, i) => !places.slice(0, i).some((q) =>
    q.name.toLowerCase() === p.name.toLowerCase()
    && Math.abs(q.lat - p.lat) < 0.003 && Math.abs(q.lng - p.lng) < 0.003))
}

export function parsePhoton(body: any): Place[] {
  if (!Array.isArray(body?.features)) throw new Error('Unexpected response')
  return withoutDuplicates(body.features.flatMap((f: any) => {
    const p = f?.properties ?? {}
    const [lng, lat] = f?.geometry?.coordinates ?? []
    const street = [p.housenumber, p.street].filter(Boolean).join(' ')
    const name = p.name || street
    if (!name || typeof lat !== 'number' || typeof lng !== 'number') return []
    const address = [...new Set([street, p.district, p.city, p.state, p.country])]
      .filter((part) => part && part !== name).join(', ')
    return [{ name, address, lat, lng }]
  }))
}

export function parseNominatim(body: any): Place[] {
  if (!Array.isArray(body)) throw new Error('Unexpected response')
  return withoutDuplicates(body.map((r: any) => {
    const [first, ...rest] = String(r.display_name ?? '').split(',').map((s) => s.trim())
    return { name: r.name || first, address: rest.join(', '), lat: Number(r.lat), lng: Number(r.lon) }
  }).filter((p) => p.name && Number.isFinite(p.lat) && Number.isFinite(p.lng)))
}

async function getJson(url: string, signal?: AbortSignal) {
  const res = await fetch(url, { signal })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  return res.json()
}

/** Places matching the query, nearest to `near` first. Rejects when no service answered. */
export async function searchPlaces(query: string, near: { lat: number; lng: number }, signal?: AbortSignal): Promise<Place[]> {
  const q = query.trim()
  const photon = (ghanaOnly: boolean) => `https://photon.komoot.io/api/?${new URLSearchParams({
    q, limit: String(LIMIT), lang: 'en',
    // Two decimals (about 1 km) is enough to rank by distance.
    lat: near.lat.toFixed(2), lon: near.lng.toFixed(2),
    ...(ghanaOnly ? { bbox: '-3.3,4.5,1.3,11.2' } : {}),
  })}`
  const nominatim = `https://nominatim.openstreetmap.org/search?${new URLSearchParams({
    q, format: 'jsonv2', 'accept-language': 'en', limit: String(LIMIT),
  })}`
  const attempts: Array<() => Promise<Place[]>> = [
    ...(inGhana(near.lat, near.lng) ? [async () => parsePhoton(await getJson(photon(true), signal))] : []),
    async () => parsePhoton(await getJson(photon(false), signal)),
    async () => parseNominatim(await getJson(nominatim, signal)),
  ]
  let answered = false
  for (const attempt of attempts) {
    try {
      const places = await attempt()
      if (places.length > 0) return places
      answered = true
    } catch (err) {
      if (signal?.aborted) throw err
    }
  }
  if (!answered) throw new Error('Place search unavailable')
  return []
}
