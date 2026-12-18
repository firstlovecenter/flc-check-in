import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { cn } from '../../lib/utils'
import { MapContainer, TileLayer, LayersControl, Circle, Polygon, Marker, useMap, useMapEvents } from 'react-leaflet'
import L from 'leaflet'
import 'leaflet/dist/leaflet.css'
import { loadGoogleMaps } from '../../utils/googleMaps'

// Google Places is optional and paid. Once it refuses (billing off, key
// restricted, API disabled) or fails to load, stop asking for the rest of the
// session — every venue search goes straight to the free OSM search instead of
// waiting on a request that will be refused again.
type SearchResult = { placeId?: string; primary: string; secondary?: string; lat?: string; lon?: string }

let googlePlacesDisabled = false
const GOOGLE_HARD_FAIL = new Set(['REQUEST_DENIED', 'INVALID_REQUEST', 'OVER_QUERY_LIMIT', 'UNKNOWN_ERROR'])

function googlePlacesUsable(): boolean {
  return !googlePlacesDisabled && !!(import.meta as any).env?.VITE_GOOGLE_MAPS_API_KEY
}

/** Google predictions, [] for a genuine "no match", or null when Google is
 *  unusable and the caller should fall back to OSM. */
async function searchGooglePlaces(q: string, sessionRef: { current: any }): Promise<SearchResult[] | null> {
  try {
    const g = await loadGoogleMaps()
    if (!sessionRef.current) sessionRef.current = new g.maps.places.AutocompleteSessionToken()
    const service = new g.maps.places.AutocompleteService()
    const { preds, status } = await new Promise<{ preds: any[] | null; status: string }>((resolve) => {
      service.getPlacePredictions(
        { input: q, sessionToken: sessionRef.current, language: 'en', region: 'gh' },
        (p: any[] | null, s: string) => resolve({ preds: p, status: s }),
      )
    })
    if (GOOGLE_HARD_FAIL.has(status)) {
      googlePlacesDisabled = true
      console.warn(`[GeoFencePicker] Google Places unavailable (${status}); using OpenStreetMap search.`)
      return null
    }
    if (status !== 'OK' || !preds) return null // ZERO_RESULTS etc. → let OSM try too
    return preds.slice(0, 8).map((p) => ({
      placeId: p.place_id,
      primary: p.structured_formatting?.main_text || p.description,
      secondary: p.structured_formatting?.secondary_text || '',
    }))
  } catch (err) {
    googlePlacesDisabled = true
    console.warn('[GeoFencePicker] Google Places failed to load; using OpenStreetMap search.', err)
    return null
  }
}
import {
  PRESET_VENUES,
  deleteCustomVenue,
  getAllSavedVenues,
  loadCustomVenues,
  loadFavoriteVenueIds,
  saveCustomVenue,
  toggleFavoriteVenueId,
  venueCentroid,
  type SavedVenue,
} from '../../data/venues'
import LocationPreWarmer from '../LocationPreWarmer'
import { LiquidHeartButton, SearchExpandField, TabPillGlide } from '../ui/MicroInteractions'
import type { GeofenceInput } from '../../types/app'

function useThemeMode() {
  const isDark = () => document.documentElement.getAttribute('data-theme') === 'dark'
  const [dark, setDark] = useState(isDark)
  useEffect(() => {
    const obs = new MutationObserver(() => setDark(isDark()))
    obs.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] })
    return () => obs.disconnect()
  }, [])
  return dark
}

// Fix default marker icons (Leaflet expects them at the same path as the CSS).
delete (L.Icon.Default.prototype as any)._getIconUrl
L.Icon.Default.mergeOptions({
  iconRetinaUrl: 'https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon-2x.png',
  iconUrl:       'https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon.png',
  shadowUrl:     'https://unpkg.com/leaflet@1.9.4/dist/images/marker-shadow.png',
})

type LatLngTuple = [number, number]
const DEFAULT_CENTER: LatLngTuple = [5.6037, -0.1870] // Accra
const DEFAULT_ZOOM = 16
const FENCE_BLUE = '#4F7FFF'
const ACCURACY_TEAL = '#3DBB9A'

interface Props {
  value: GeofenceInput | null | undefined
  onChange?: (next: GeofenceInput) => void
  onVenueNameSelect?: (venueName: string) => void
  currentVenueName?: string
}

function geofencesEqual(a: GeofenceInput | null | undefined, b: GeofenceInput): boolean {
  if (!a || a.type !== b.type) return false
  if (a.type === 'circle' && b.type === 'circle') {
    return (
      Math.abs(a.centerLat - b.centerLat) < 1e-6 &&
      Math.abs(a.centerLng - b.centerLng) < 1e-6 &&
      Math.round(a.radiusM) === Math.round(b.radiusM)
    )
  }
  if (a.type === 'polygon' && b.type === 'polygon') {
    const ap = a.polygon || []
    const bp = b.polygon || []
    return ap.length === bp.length && ap.every(([la, lo], i) => Math.abs(la - bp[i][0]) < 1e-6 && Math.abs(lo - bp[i][1]) < 1e-6)
  }
  return false
}

/** Output: { type: 'circle', centerLat, centerLng, radiusM }
 *       OR { type: 'polygon', polygon: [[lat,lng], ...] } */
export default function GeoFencePicker({ value, onChange, onVenueNameSelect, currentVenueName }: Props) {
  const { t } = useTranslation()
  const isDark = useThemeMode()
  const [mode, setMode] = useState<'circle' | 'polygon'>(value?.type || 'circle')
  const [center, setCenter] = useState<LatLngTuple>(
    value?.type === 'circle' ? [value.centerLat, value.centerLng] : DEFAULT_CENTER,
  )
  const [radius, setRadius] = useState<number>(value?.type === 'circle' ? (value.radiusM ?? 50) : 50)
  const [polygon, setPolygon] = useState<LatLngTuple[]>(
    value?.type === 'polygon' ? value.polygon : [],
  )
  const [searchQuery, setSearchQuery] = useState('')
  const [searchResults, setSearchResults] = useState<SearchResult[]>([])
  const [searching, setSearching] = useState(false)
  const [favoriteIds, setFavoriteIds] = useState<string[]>(() => loadFavoriteVenueIds())
  const [customVenues, setCustomVenues] = useState<SavedVenue[]>(() => loadCustomVenues())
  const [showSavePrompt, setShowSavePrompt] = useState(false)
  const [saveVenueTitle, setSaveVenueTitle] = useState('')
  const savedVenues = getAllSavedVenues(favoriteIds, customVenues)

  // Google Places billing session token — pairs Autocomplete + Place Details
  // calls into one billing session (~$0.017) rather than two separate charges.
  const placesSessionRef = useRef<any>(null)
  const [selectedVenueId, setSelectedVenueId] = useState<string | null>(
    (() => {
      if (!value) return null
      if (value.type === 'circle') {
        return getAllSavedVenues().find(
          (v) => v.type === 'circle' && Math.abs(v.lat - value.centerLat) < 1e-6 && Math.abs(v.lng - value.centerLng) < 1e-6,
        )?.id ?? null
      }
      if (value.type === 'polygon') {
        const samePolygon = (a: [number, number][], b: [number, number][]) =>
          a.length === b.length && a.every(([la, lo], i) => la === b[i][0] && lo === b[i][1])
        return getAllSavedVenues().find(
          (v) => v.type === 'polygon' && samePolygon(v.polygon, value.polygon),
        )?.id ?? null
      }
      return null
    })(),
  )

  // Sync outward edits (for example, choosing a Saved Location on Step 0 of CreateEventForm).
  useEffect(() => {
    if (!value) return
    const currentSnapshot: GeofenceInput =
      mode === 'circle'
        ? { type: 'circle', centerLat: center[0], centerLng: center[1], radiusM: Math.round(radius) }
        : { type: 'polygon', polygon }
    if (geofencesEqual(value, currentSnapshot)) return
    if (value.type === 'circle') {
      setMode('circle')
      setCenter([value.centerLat, value.centerLng])
      setRadius(value.radiusM ?? 50)
    } else if (value.type === 'polygon' && value.polygon.length > 0) {
      setMode('polygon')
      setPolygon(value.polygon)
      const sum = value.polygon.reduce<[number, number]>(([a, b], [la, lo]) => [a + la, b + lo], [0, 0])
      setCenter([sum[0] / value.polygon.length, sum[1] / value.polygon.length])
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [value])

  // Push value upward whenever any input changes.
  useEffect(() => {
    if (mode === 'circle') {
      onChange?.({ type: 'circle', centerLat: center[0], centerLng: center[1], radiusM: Math.round(radius) })
    } else {
      onChange?.({ type: 'polygon', polygon })
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mode, center[0], center[1], radius, polygon])

  // Debounced place search.
  //   - Google Places Autocomplete when VITE_GOOGLE_MAPS_API_KEY is set
  //     (best Ghana coverage — indexes churches, businesses, fuzzy matching).
  //   - Nominatim (free OSM) when there is no key, OR when Google refuses or
  //     fails. Google is a paid API: with billing off it answers REQUEST_DENIED
  //     (BillingNotEnabledMapError), and search used to silently return nothing
  //     instead of falling back — venue search simply looked broken.
  useEffect(() => {
    const q = searchQuery.trim()
    if (q.length < 3) { setSearchResults([]); return }
    const timer = setTimeout(async () => {
      setSearching(true)
      try {
        const googleResults = googlePlacesUsable() ? await searchGooglePlaces(q, placesSessionRef) : null
        if (googleResults) {
          setSearchResults(googleResults)
        } else {
          const res = await fetch(
            `https://nominatim.openstreetmap.org/search?q=${encodeURIComponent(q)}&format=json&limit=8&addressdetails=1&countrycodes=gh`,
            { headers: { 'Accept-Language': 'en' } },
          )
          const data = await res.json()
          const list = Array.isArray(data) && data.length > 0
            ? data
            : await fetch(
                `https://nominatim.openstreetmap.org/search?q=${encodeURIComponent(q)}&format=json&limit=8&addressdetails=1`,
                { headers: { 'Accept-Language': 'en' } },
              ).then((r) => r.json())
          setSearchResults(
            (Array.isArray(list) ? list : []).map((r: any) => {
              const parts = (r.display_name || '').split(',').map((s: string) => s.trim())
              return {
                primary: parts[0] || r.display_name,
                secondary: parts.slice(1, 4).join(', '),
                lat: String(r.lat),
                lon: String(r.lon),
              }
            }),
          )
        }
      } catch (err) {
        console.error('[GeoFencePicker] search error:', err)
        setSearchResults([])
      } finally {
        setSearching(false)
      }
    }, 400)
    return () => clearTimeout(timer)
  }, [searchQuery])

  const [gpsBusy, setGpsBusy] = useState(false)
  const [gpsError, setGpsError] = useState<string | null>(null)
  const [gpsFix, setGpsFix] = useState<{ lat: number; lng: number; accuracy: number } | null>(null)

  async function snapToMyLocation() {
    setGpsError(null); setGpsBusy(true)
    try {
      const pos = await new Promise<{ lat: number; lng: number; accuracy: number }>((resolve, reject) => {
        if (!('geolocation' in navigator)) { reject(new Error(t('geofencePicker.error.notSupported'))); return }
        const timer = setTimeout(() => reject(new Error(t('geofencePicker.error.timeout'))), 25000)
        const onError = (e: GeolocationPositionError) => {
          clearTimeout(timer)
          const reason =
            e.code === 1 ? t('geofencePicker.error.permissionDenied') :
            e.code === 2 ? t('geofencePicker.error.unavailable') :
            e.code === 3 ? t('geofencePicker.error.timeout') :
            (e.message || t('geofencePicker.error.couldNotGet'))
          reject(new Error(reason))
        }
        const onSuccess = (p: GeolocationPosition) => {
          clearTimeout(timer)
          resolve({ lat: p.coords.latitude, lng: p.coords.longitude, accuracy: p.coords.accuracy ?? 0 })
        }
        navigator.geolocation.getCurrentPosition(
          onSuccess,
          (e) => {
            if (e.code === 3 || e.code === 2) {
              navigator.geolocation.getCurrentPosition(onSuccess, onError, { enableHighAccuracy: false, maximumAge: 0, timeout: 15000 })
            } else { onError(e) }
          },
          { enableHighAccuracy: true, maximumAge: 0, timeout: 20000 },
        )
      })
      setCenter([pos.lat, pos.lng]); setGpsFix(pos); setSelectedVenueId(null)
    } catch (err: any) {
      console.error('[GeoFencePicker] location error:', err)
      setGpsError(err.message || t('geofencePicker.error.couldNotGet'))
    } finally { setGpsBusy(false) }
  }

  async function selectResult(r: SearchResult) {
    setSearchResults([]); setSearchQuery(''); setSelectedVenueId(null); setGpsFix(null)
    if (r.lat && r.lon) { setCenter([parseFloat(r.lat), parseFloat(r.lon)]); return }
    if (!r.placeId) return
    try {
      const g = await loadGoogleMaps()
      // PlacesService needs an attached DOM node — invisible div is fine.
      const host = document.createElement('div')
      const service = new g.maps.places.PlacesService(host)
      service.getDetails(
        { placeId: r.placeId, fields: ['geometry'], sessionToken: placesSessionRef.current },
        (place: any, status: string) => {
          if (status === 'OK' && place?.geometry?.location) {
            setCenter([place.geometry.location.lat(), place.geometry.location.lng()])
          }
          // Reset the session — next search starts a new billing session.
          placesSessionRef.current = null
        },
      )
    } catch (err) {
      console.error('[GeoFencePicker] place details error:', err)
    }
  }

  function applySavedVenue(v: SavedVenue) {
    setGpsFix(null)
    setSelectedVenueId(v.id)
    onVenueNameSelect?.(v.name)
    if (v.type === 'circle') {
      setMode('circle')
      setCenter([v.lat, v.lng])
      setRadius(v.defaultRadiusM)
    } else {
      setMode('polygon')
      setPolygon(v.polygon)
      setCenter(venueCentroid(v))
    }
  }

  function handleSaveCurrentVenue() {
    const cleanName = saveVenueTitle.trim()
    if (!cleanName) return
    if (mode === 'polygon' && polygon.length < 3) return
    const id = `custom-${Date.now()}`
    const newVenue: SavedVenue = mode === 'circle'
      ? {
          id,
          name: cleanName,
          type: 'circle',
          lat: center[0],
          lng: center[1],
          defaultRadiusM: Math.round(radius),
          isCustom: true,
        }
      : {
          id,
          name: cleanName,
          type: 'polygon',
          polygon,
          isCustom: true,
        }
    setCustomVenues(saveCustomVenue(newVenue))
    setSelectedVenueId(id)
    onVenueNameSelect?.(cleanName)
    setSaveVenueTitle('')
    setShowSavePrompt(false)
  }

  return (
    <div className='flex flex-col gap-3'>
      {/* Warm GPS — admin will likely click "Use my location" momentarily.
          Scoped to the picker so it only fires on event create/edit, not on
          every authed page. */}
      <LocationPreWarmer />
      <div className='relative'>
        <SearchExpandField
          value={searchQuery}
          onChange={setSearchQuery}
          defaultExpanded={true}
          placeholder={searching ? t('geofencePicker.searching') : t('geofencePicker.searchPlaceholder')}
          collapsedLabel={t('geofencePicker.searchPlaceholder', 'Search place')}
          ariaLabel={t('geofencePicker.searchPlaceholder', 'Search venue location')}
        />
        {searchResults.length > 0 && (
          <div className='search-dropdown z-[1000] max-h-80'>
            {searchResults.map((r, i) => (
              <button
                key={r.placeId || `${r.lat},${r.lon}` || i}
                type='button'
                onClick={() => selectResult(r)}
                className='search-dropdown-item block w-full'
              >
                <div className='min-w-0'>
                  <div className='text-sm font-semibold truncate'>{r.primary}</div>
                  {r.secondary && (
                    <div className='text-xs truncate mt-0.5 text-muted-foreground'>{r.secondary}</div>
                  )}
                </div>
              </button>
            ))}
          </div>
        )}
      </div>

      <div className='flex items-center gap-2 flex-wrap'>
        <TabPillGlide<'circle' | 'polygon'>
          size='sm'
          ariaLabel='Geofence shape'
          value={mode}
          onChange={setMode}
          options={[
            { value: 'circle', label: t('geofencePicker.mode.circle') },
            { value: 'polygon', label: t('geofencePicker.mode.polygon') },
          ]}
        />
        <button
          type='button'
          onClick={snapToMyLocation}
          disabled={gpsBusy}
          className='chip ml-auto cursor-pointer px-3 py-1.5 text-xs normal-case tracking-normal disabled:opacity-50'
          title={t('geofencePicker.useLocationTitle')}
        >{gpsBusy ? t('geofencePicker.locating') : t('geofencePicker.useMyLocation')}</button>
      </div>
      {gpsError && (
        <p className='m-0 text-xs text-destructive'>{gpsError}</p>
      )}

      <div className='rounded-xl border border-border/80 bg-secondary/45 p-2.5'>
        <div className='mb-2 flex items-center justify-between gap-2'>
          <span className='text-xs font-semibold text-muted-foreground'>
            {t('geofencePicker.quickVenues', 'Saved locations')}
          </span>
          <button
            type='button'
            onClick={() => {
              setSaveVenueTitle((prev) => prev || currentVenueName?.trim() || '')
              setShowSavePrompt((v) => !v)
            }}
            className='cursor-pointer rounded-full border border-primary/35 bg-primary/10 px-2.5 py-1 text-[11px] font-semibold text-primary transition-colors hover:bg-primary/15'
          >
            {showSavePrompt ? t('common.cancel', 'Cancel') : '+ Save current'}
          </button>
        </div>

        {showSavePrompt && (
          <div className='mb-2 flex flex-wrap items-center gap-2 rounded-lg border border-border bg-card p-2'>
            <input
              type='text'
              value={saveVenueTitle}
              onChange={(e) => setSaveVenueTitle(e.target.value)}
              placeholder='Location name (e.g. East Legon Hall)'
              className='input-field min-h-9 flex-1 py-1.5 text-xs'
            />
            <button
              type='button'
              disabled={!saveVenueTitle.trim() || (mode === 'polygon' && polygon.length < 3)}
              onClick={handleSaveCurrentVenue}
              className='btn-pill btn-primary min-h-9 px-3 py-1 text-xs disabled:opacity-45'
            >
              Save
            </button>
          </div>
        )}

        <div className='flex flex-wrap gap-1.5'>
          {savedVenues.map((v) => {
            const isSelected = selectedVenueId === v.id
            const isFav = favoriteIds.includes(v.id)
            return (
              <div
                key={v.id}
                className={cn(
                  'inline-flex items-center gap-0.5 rounded-full border pl-2.5 pr-1 py-0.5 text-xs font-semibold transition-colors',
                  isSelected
                    ? 'border-primary bg-primary text-primary-foreground shadow-xs'
                    : 'border-border bg-card text-foreground hover:border-primary/40',
                )}
              >
                <button
                  type='button'
                  onClick={() => applySavedVenue(v)}
                  className='flex cursor-pointer items-center gap-1 border-0 bg-transparent py-1 pr-1 text-left text-xs font-semibold text-current'
                  title={v.type === 'polygon' ? t('geofencePicker.polygonBoundary') : t('geofencePicker.circleRadius')}
                >
                  <span className='opacity-75'>{v.type === 'polygon' ? '⬡' : '●'}</span>
                  <span>{v.name}</span>
                </button>
                <LiquidHeartButton
                  size='sm'
                  active={isFav}
                  ariaLabel={`Favorite ${v.name}`}
                  className={isSelected ? 'text-white hover:text-white/90' : undefined}
                  onToggle={() => setFavoriteIds(toggleFavoriteVenueId(v.id))}
                />
                {v.isCustom && (
                  <button
                    type='button'
                    onClick={() => {
                      setCustomVenues(deleteCustomVenue(v.id))
                      if (selectedVenueId === v.id) setSelectedVenueId(null)
                    }}
                    aria-label={`Remove ${v.name}`}
                    className={cn(
                      'flex size-5 cursor-pointer items-center justify-center rounded-full border-0 bg-transparent text-xs leading-none opacity-75 hover:opacity-100',
                      isSelected ? 'text-white' : 'text-muted-foreground',
                    )}
                  >
                    ×
                  </button>
                )}
              </div>
            )
          })}
        </div>
      </div>

      <div
        className='h-80 overflow-hidden rounded-lg border border-border'
      >
        <MapContainer center={center} zoom={DEFAULT_ZOOM} scrollWheelZoom={true} className='h-full w-full'>
          <LayersControl position='topright'>
            <LayersControl.BaseLayer checked name={t('geofencePicker.map.street')}>
              <TileLayer
                attribution='&copy; <a href="https://carto.com/attributions">CARTO</a> &copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
                url={isDark
                  ? 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png'
                  : 'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}{r}.png'}
                subdomains='abcd'
                maxZoom={19}
              />
            </LayersControl.BaseLayer>
            <LayersControl.BaseLayer name={t('geofencePicker.map.satellite')}>
              <TileLayer
                attribution='Tiles &copy; Esri &mdash; Source: Esri, Maxar, Earthstar Geographics, and the GIS User Community'
                url='https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                maxZoom={19}
              />
            </LayersControl.BaseLayer>
            <LayersControl.BaseLayer name={t('geofencePicker.map.hybrid')}>
              <TileLayer
                attribution='Tiles &copy; Esri &mdash; Source: Esri, Maxar, Earthstar Geographics, and the GIS User Community'
                url='https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                maxZoom={19}
              />
              <TileLayer
                attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
                url='https://{s}.basemaps.cartocdn.com/rastertiles/voyager_only_labels/{z}/{x}/{y}{r}.png'
                subdomains='abcd'
                maxZoom={19}
              />
            </LayersControl.BaseLayer>
          </LayersControl>
          <RecenterOnChange center={center} />
          {gpsFix && gpsFix.accuracy > 0 && (
            <Circle
              center={[gpsFix.lat, gpsFix.lng]}
              radius={gpsFix.accuracy}
              pathOptions={{ color: ACCURACY_TEAL, weight: 1, fillColor: ACCURACY_TEAL, fillOpacity: 0.08, dashArray: '4 4' }}
            />
          )}
          {mode === 'circle' && (
            <CircleEditor
              center={center}
              radius={radius}
              onMove={(ll) => { setCenter(ll); setSelectedVenueId(null); setGpsFix(null) }}
            />
          )}
          {mode === 'polygon' && (
            <PolygonEditor polygon={polygon} onPolygonChange={setPolygon} />
          )}
        </MapContainer>
      </div>

      {gpsFix && (
        <p className='m-0 text-xs text-muted-foreground'>
          {t('geofencePicker.gpsAccuracy', { meters: Math.round(gpsFix.accuracy) })}
          {gpsFix.accuracy > 100 && t('geofencePicker.gpsRefine')}
        </p>
      )}

      {mode === 'circle' && (
        <div className='flex items-center gap-3'>
          <label className='text-xs text-muted-foreground'>{t('geofencePicker.radiusLabel')}</label>
          <input
            type='range' min={10} max={500} step={5}
            value={radius} onChange={(e) => { setRadius(Number(e.target.value)); setSelectedVenueId(null) }}
            className='flex-1'
          />
          <span className='min-w-[50px] text-right text-xs font-mono text-foreground'>{radius} m</span>
        </div>
      )}

      {mode === 'polygon' && (
        <div className='flex items-center justify-between'>
          <p className='text-xs text-muted-foreground'>
            {t('geofencePicker.polygonHint', { count: polygon.length })}
          </p>
          {polygon.length > 0 && (
            <button
              type='button'
              onClick={() => setPolygon([])}
              className='text-xs underline text-destructive'
            >{t('geofencePicker.clear')}</button>
          )}
        </div>
      )}
    </div>
  )
}

function RecenterOnChange({ center }: { center: LatLngTuple }) {
  const map = useMap()
  useEffect(() => {
    map.setView(center, map.getZoom())
  }, [center[0], center[1]]) // eslint-disable-line
  return null
}

function CircleEditor({ center, radius, onMove }: {
  center: LatLngTuple
  radius: number
  onMove: (next: LatLngTuple) => void
}) {
  const markerRef = useRef<any>(null)
  return (
    <>
      <Circle
        center={center}
        radius={radius}
        pathOptions={{ color: FENCE_BLUE, fillColor: FENCE_BLUE, fillOpacity: 0.15 }}
      />
      <Marker
        position={center}
        draggable={true}
        ref={markerRef}
        eventHandlers={{
          dragend: () => {
            const m = markerRef.current
            if (m) {
              const ll = m.getLatLng()
              onMove([ll.lat, ll.lng])
            }
          },
        }}
      />
    </>
  )
}

function PolygonEditor({ polygon, onPolygonChange }: {
  polygon: LatLngTuple[]
  onPolygonChange: (next: LatLngTuple[]) => void
}) {
  useMapEvents({
    click(e) {
      onPolygonChange([...polygon, [e.latlng.lat, e.latlng.lng]])
    },
  })
  if (polygon.length === 0) return null
  return (
    <Polygon
      positions={polygon}
      pathOptions={{ color: FENCE_BLUE, fillColor: FENCE_BLUE, fillOpacity: 0.15 }}
    />
  )
}
