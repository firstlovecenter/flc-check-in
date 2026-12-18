import { apiOrigin } from './apiOrigin'

let proxyUnavailable = false

export function resetNeo4jProxyAvailability() {
  proxyUnavailable = false
}

export function isNeo4jProxyMarkedUnavailable(): boolean {
  return proxyUnavailable
}

/**
 * Call the server-side `/api/neo4j-members` direct Neo4j read proxy.
 * Returns `null` when unconfigured (501/404/405), unauthenticated, or when
 * the request fails so callers seamlessly fall back to GraphQL / Supabase.
 */
export async function callNeo4jProxy<T = any>(
  action: string,
  params: Record<string, unknown> = {},
  timeoutMs = 8000,
): Promise<T | null> {
  if (proxyUnavailable || typeof window === 'undefined') return null
  const token = window.localStorage?.getItem('accessToken')
  if (!token) return null

  try {
    const res = await fetch(`${apiOrigin()}/api/neo4j-members`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ action, params }),
      signal: AbortSignal.timeout(timeoutMs),
    })

    if (res.status === 501 || res.status === 404 || res.status === 405) {
      proxyUnavailable = true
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
