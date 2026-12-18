/** Pre-saved and custom venue boundaries for FLC events.
 *  Used in the GeoFencePicker and CreateEventForm to snap the map & venue
 *  name to a known location in one tap.
 *
 *  Two shapes, mirroring GeofenceInput:
 *    - circle:  one centre point + default radius (good for halls, simple sites)
 *    - polygon: an array of [lat, lng] vertices (good for irregular campuses)
 *
 *  Vertices for polygons should be in order (clockwise or counter-clockwise);
 *  the picker will close the ring automatically.
 */
export type PresetVenue =
  | {
      id: string
      name: string
      type: 'circle'
      lat: number
      lng: number
      defaultRadiusM: number
    }
  | {
      id: string
      name: string
      type: 'polygon'
      /** [lat, lng] pairs in vertex order. Min 3 points. */
      polygon: [number, number][]
    }

export type SavedVenue = PresetVenue & {
  isCustom?: boolean
}

export const CUSTOM_VENUES_STORAGE_KEY = 'flc:saved-venues:v1'
export const FAVORITE_VENUES_STORAGE_KEY = 'flc:favorite-venues:v1'

export const PRESET_VENUES: PresetVenue[] = [
  {
    id: 'flc-accra',
    name: 'First Love Center, Accra',
    type: 'polygon',
    polygon: [
      [5.656660396591758,  -0.16837549330903834],
      [5.6558534748061815, -0.1683288860381498],
      [5.655865744980442,  -0.16587496543049524],
      [5.656570198526661,  -0.16607447530024344],
      [5.656375418890231,  -0.16670745436539672],
      [5.656425175853598,  -0.16728840262154124],
      [5.656422427594625,  -0.16729925503485035],
      [5.656847289253330,  -0.16739906617504400],
      [5.656724969899541,  -0.16834600388811530],
    ],
  },
  {
    id: 'the-qodesh',
    name: 'The Qodesh',
    type: 'polygon',
    polygon: [
      [5.588827914018548,  -0.22999578806718726],
      [5.587664031431548,  -0.22936194417713293],
      [5.5865705884730135, -0.22915208737873840],
      [5.586535250347595,  -0.22945991797865725],
      [5.586817725414024,  -0.23043252206750742],
      [5.5883913216585475, -0.23084781088461437],
      [5.588795555387998,  -0.22988484922569974],
    ],
  },
  {
    id: 'anagkazo-great-hall',
    name: 'Anagkazo Great Hall',
    type: 'polygon',
    polygon: [
      [5.9063626265913864, -0.15265185073874982],
      [5.906804006030331,  -0.15229395936502768],
      [5.906003239050045,  -0.15133966902739765],
      [5.905474829709134,  -0.15179290309029272],
      [5.906246750029382,  -0.15265701875469642],
    ],
  },
  {
    id: 'anagkazo-congress-hall',
    name: 'Anagkazo Congress Hall',
    type: 'polygon',
    polygon: [
      [5.905392654140491, -0.14857558075579205],
      [5.904975879173656, -0.14808155867780542],
      [5.904418186725164, -0.14860675857794970],
      [5.904800892372125, -0.14903412950031530],
      [5.905373967097185, -0.14855913411843410],
    ],
  },
]

export function venueCentroid(venue: PresetVenue): [number, number] {
  if (venue.type === 'circle') {
    return [venue.lat, venue.lng]
  }
  if (venue.polygon.length === 0) return [5.6037, -0.1870]
  const sum = venue.polygon.reduce<[number, number]>(
    (acc, [la, lo]) => [acc[0] + la, acc[1] + lo],
    [0, 0],
  )
  return [sum[0] / venue.polygon.length, sum[1] / venue.polygon.length]
}

function safeStorage(): Storage | null {
  try {
    return typeof localStorage !== 'undefined' ? localStorage : null
  } catch {
    return null
  }
}

export function loadCustomVenues(): SavedVenue[] {
  const storage = safeStorage()
  if (!storage) return []
  try {
    const raw = storage.getItem(CUSTOM_VENUES_STORAGE_KEY)
    if (!raw) return []
    const parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed
      .filter((item): item is SavedVenue => Boolean(item && typeof item.id === 'string' && typeof item.name === 'string'))
      .map((item) => ({ ...item, isCustom: true }))
  } catch {
    return []
  }
}

export function saveCustomVenue(venue: SavedVenue): SavedVenue[] {
  const existing = loadCustomVenues().filter((v) => v.id !== venue.id)
  const next: SavedVenue[] = [{ ...venue, isCustom: true }, ...existing]
  const storage = safeStorage()
  try {
    storage?.setItem(CUSTOM_VENUES_STORAGE_KEY, JSON.stringify(next))
  } catch { /* ignore storage quota */ }
  return next
}

export function deleteCustomVenue(id: string): SavedVenue[] {
  const next = loadCustomVenues().filter((v) => v.id !== id)
  const storage = safeStorage()
  try {
    storage?.setItem(CUSTOM_VENUES_STORAGE_KEY, JSON.stringify(next))
  } catch { /* ignore */ }
  return next
}

export function loadFavoriteVenueIds(): string[] {
  const storage = safeStorage()
  if (!storage) return []
  try {
    const raw = storage.getItem(FAVORITE_VENUES_STORAGE_KEY)
    if (!raw) return []
    const parsed = JSON.parse(raw)
    return Array.isArray(parsed) ? parsed.filter((id): id is string => typeof id === 'string') : []
  } catch {
    return []
  }
}

export function toggleFavoriteVenueId(id: string): string[] {
  const current = new Set(loadFavoriteVenueIds())
  if (current.has(id)) current.delete(id)
  else current.add(id)
  const next = [...current]
  const storage = safeStorage()
  try {
    storage?.setItem(FAVORITE_VENUES_STORAGE_KEY, JSON.stringify(next))
  } catch { /* ignore */ }
  return next
}

export function getAllSavedVenues(
  favoriteIds: string[] = loadFavoriteVenueIds(),
  customVenues: SavedVenue[] = loadCustomVenues(),
): SavedVenue[] {
  const favSet = new Set(favoriteIds)
  const builtIns: SavedVenue[] = PRESET_VENUES.map((v) => ({ ...v, isCustom: false }))
  const combined = [...builtIns, ...customVenues.map((v) => ({ ...v, isCustom: true }))]
  return combined.sort((a, b) => {
    const aFav = favSet.has(a.id) ? 0 : 1
    const bFav = favSet.has(b.id) ? 0 : 1
    if (aFav !== bFav) return aFav - bFav
    const aCustom = a.isCustom ? 1 : 0
    const bCustom = b.isCustom ? 1 : 0
    return aCustom - bCustom
  })
}
