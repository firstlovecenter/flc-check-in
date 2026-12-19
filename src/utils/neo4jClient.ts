import { apiOrigin } from './apiOrigin'

let proxyUnavailable = false

export function resetNeo4jProxyAvailability() {
  proxyUnavailable = false
}

export function isNeo4jProxyMarkedUnavailable(): boolean {
  return proxyUnavailable
}

function readCachedSupabaseToken(): string | null {
  try {
    const raw = window.localStorage?.getItem('flc:sbAccessToken')
    if (!raw) return null
    const parsed = JSON.parse(raw)
    if (typeof parsed?.token !== 'string' || typeof parsed?.exp !== 'number') return null
    if (parsed.exp - 30 <= Date.now() / 1000) return null
    return parsed.token
  } catch {
    return null
  }
}

/**
 * Call the direct read-only `flc-neo4j-read` Supabase Edge Function (zero Vercel).
 * Falls back to `/api/neo4j-members` only if `VITE_SUPABASE_URL` is unset (e.g. unit tests).
 */
export async function callNeo4jProxy<T = any>(
  action: string,
  params: Record<string, unknown> = {},
  timeoutMs = 10_000,
): Promise<T | null> {
  if (proxyUnavailable || typeof window === 'undefined') return null
  const token = window.localStorage?.getItem('accessToken')
  if (!token) return null

  const sbUrl = (import.meta.env.VITE_SUPABASE_URL || '').trim().replace(/\/$/, '')
  const sbKey = (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY || '').trim()
  const useEdgeDirect = Boolean(sbUrl && sbKey)
  const endpoint = useEdgeDirect
    ? `${sbUrl}/functions/v1/flc-neo4j-read`
    : `${apiOrigin()}/api/neo4j-members`

  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
  }
  if (useEdgeDirect) {
    headers.apikey = sbKey
    headers.Authorization = `Bearer ${sbKey}`
    headers['x-flc-token'] = token
    const sbToken = readCachedSupabaseToken()
    if (sbToken) headers['x-supabase-token'] = sbToken
  } else {
    headers.Authorization = `Bearer ${token}`
  }

  try {
    const res = await fetch(endpoint, {
      method: 'POST',
      headers,
      body: JSON.stringify({ action, params }),
      signal: AbortSignal.timeout(timeoutMs),
    })

    if (res.status === 501 || res.status === 404 || res.status === 405) {
      if (!useEdgeDirect) proxyUnavailable = true
      return null
    }
    if (!res.ok) return null

    const data = await res.json().catch(() => null)
    if (!data || typeof data !== 'object') return null
    return data as T
  } catch {
    return null
  }
}
