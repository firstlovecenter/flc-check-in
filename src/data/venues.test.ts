import { describe, expect, it, beforeEach, vi } from 'vitest'
import {
  PRESET_VENUES,
  CUSTOM_VENUES_STORAGE_KEY,
  FAVORITE_VENUES_STORAGE_KEY,
  venueCentroid,
  loadCustomVenues,
  saveCustomVenue,
  deleteCustomVenue,
  loadFavoriteVenueIds,
  toggleFavoriteVenueId,
  getAllSavedVenues,
} from './venues'

function createMemoryStorage(): Storage {
  const store = new Map<string, string>()
  return {
    get length() { return store.size },
    clear() { store.clear() },
    getItem(key: string) { return store.get(key) ?? null },
    key(index: number) { return [...store.keys()][index] ?? null },
    removeItem(key: string) { store.delete(key) },
    setItem(key: string, value: string) { store.set(key, String(value)) },
  }
}

describe('saved venues store', () => {
  beforeEach(() => {
    vi.stubGlobal('localStorage', createMemoryStorage())
    localStorage.removeItem(CUSTOM_VENUES_STORAGE_KEY)
    localStorage.removeItem(FAVORITE_VENUES_STORAGE_KEY)
  })

  it('includes all 4 FLC preset venues with valid polygon boundaries', () => {
    expect(PRESET_VENUES.map((v) => v.id)).toEqual([
      'flc-accra',
      'the-qodesh',
      'anagkazo-great-hall',
      'anagkazo-congress-hall',
    ])
    for (const v of PRESET_VENUES) {
      expect(v.type).toBe('polygon')
      if (v.type === 'polygon') {
        expect(v.polygon.length).toBeGreaterThanOrEqual(3)
      }
      const [lat, lng] = venueCentroid(v)
      expect(lat).toBeGreaterThan(5.4)
      expect(lat).toBeLessThan(6.1)
      expect(lng).toBeGreaterThan(-0.4)
      expect(lng).toBeLessThan(0)
    }
  })

  it('saves and deletes custom venues cleanly', () => {
    expect(loadCustomVenues()).toEqual([])
    saveCustomVenue({
      id: 'custom-east-legon',
      name: 'East Legon Chapel',
      type: 'circle',
      lat: 5.635,
      lng: -0.155,
      defaultRadiusM: 80,
    })
    const loaded = loadCustomVenues()
    expect(loaded).toHaveLength(1)
    expect(loaded[0].name).toBe('East Legon Chapel')
    expect(loaded[0].isCustom).toBe(true)

    deleteCustomVenue('custom-east-legon')
    expect(loadCustomVenues()).toEqual([])
  })

  it('sorts favorited saved locations ahead of non-favorites', () => {
    toggleFavoriteVenueId('anagkazo-great-hall')
    expect(loadFavoriteVenueIds()).toEqual(['anagkazo-great-hall'])

    const ordered = getAllSavedVenues()
    expect(ordered[0].id).toBe('anagkazo-great-hall')

    toggleFavoriteVenueId('anagkazo-great-hall')
    const restored = getAllSavedVenues()
    expect(restored[0].id).toBe('flc-accra')
  })
})
