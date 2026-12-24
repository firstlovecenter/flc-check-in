// src/utils/auth.js
// JWT decode + role→level mapping for the FLC 7-level hierarchy.
// Wire real auth by replacing getCurrentUser() body.

// Always call the same-origin proxy — never the Lambda directly.
// Dev    → Vite proxy rewrites /api/flc-auth → Lambda (vite.config.js).
// Prod   → Vercel serverless function at api/flc-auth/[...path].js forwards it.
// Native → VITE_API_ORIGIN (set by build:mobile) points at the deployed
//          Vercel origin, because capacitor://localhost has no proxy.
import { fetchWithTimeout, isAuthHttpStatus, isNetworkError } from './network'
import { apiOrigin } from './apiOrigin'

function leadChurchesUrl() {
  return `${apiOrigin()}/api/flc-auth/churches`
}

// JWT segments are base64url, not base64: plain atob() throws on '-' / '_'
// (which appear whenever the payload bytes happen to produce them) and
// mangles non-ASCII names. Either failure read as "no session" → logged out.
export function decodeJWT(token) {
  try {
    const part = token.split('.')[1]
    const b64 = part.replace(/-/g, '+').replace(/_/g, '/')
      .padEnd(Math.ceil(part.length / 4) * 4, '=')
    const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
    return JSON.parse(new TextDecoder().decode(bytes))
  } catch {
    return null
  }
}

// Church levels that may carry an { id, name } ref in the JWT payload or
// login API response. We persist these to localStorage so getCurrentUser()
// can fill in IDs that the JWT itself doesn't embed (e.g. denomination for
// top-level leaders whose JWT only carries roles, not church refs).
const CHURCH_LEVELS = [
  'denomination', 'oversight', 'campus',
  'stream', 'council', 'governorship', 'bacenta',
] as const

function loadPersistedChurchContext(): Record<string, { id: string; name: string }> | null {
  try {
    const raw = localStorage.getItem('churchContext')
    return raw ? JSON.parse(raw) : null
  } catch {
    return null
  }
}

const GRAPH_ROLES_STORAGE_KEY = 'flc:graphRoles:v1'

const GRAPH_EDGE_KEYS = [
  'leadsBacenta', 'leadsGovernorship', 'leadsCouncil', 'leadsStream', 'leadsCampus', 'leadsOversight', 'leadsDenomination',
  'isAdminForGovernorship', 'isAdminForCouncil', 'isAdminForStream', 'isAdminForCampus', 'isAdminForOversight', 'isAdminForDenomination',
] as const

interface PersistedGraphRoles {
  memberId?: string
  email?: string
  pictureUrl?: string
  title?: string
  firstName?: string
  lastName?: string
  roles: string[]
  edges: Record<string, Array<{ id: string; name?: string }>>
  updatedAt: number
}

function slimRefs(arr: any): Array<{ id: string; name?: string }> {
  if (!Array.isArray(arr)) return []
  return arr
    .filter((x: any) => typeof x?.id === 'string' && x.id)
    .map((x: any) => ({ id: x.id, ...(x.name ? { name: x.name } : {}) }))
}

function deriveRolesFromMember(member: any): string[] {
  const roles = new Set<string>()
  const add = (key: string, role: string) => {
    if (Array.isArray(member?.[key]) && member[key].length > 0) roles.add(role)
  }
  add('leadsBacenta', 'leaderBacenta')
  add('leadsGovernorship', 'leaderGovernorship')
  add('leadsCouncil', 'leaderCouncil')
  add('leadsStream', 'leaderStream')
  add('leadsCampus', 'leaderCampus')
  add('leadsOversight', 'leaderOversight')
  add('leadsDenomination', 'leaderDenomination')
  add('isAdminForGovernorship', 'adminGovernorship')
  add('isAdminForCouncil', 'adminCouncil')
  add('isAdminForStream', 'adminStream')
  add('isAdminForCampus', 'adminCampus')
  add('isAdminForOversight', 'adminOversight')
  add('isAdminForDenomination', 'adminDenomination')
  return [...roles]
}

export function persistGraphMemberRoles(member: any): boolean {
  if (!member?.id) return false
  const edges: Record<string, Array<{ id: string; name?: string }>> = {}
  for (const k of GRAPH_EDGE_KEYS) {
    const slim = slimRefs(member[k])
    if (slim.length > 0) edges[k] = slim
  }
  const next: PersistedGraphRoles = {
    memberId: member.id,
    email: typeof member.email === 'string' ? member.email.toLowerCase().trim() : undefined,
    pictureUrl: typeof member.pictureUrl === 'string' ? member.pictureUrl : undefined,
    title: typeof member.title === 'object' ? member.title?.name : member.title,
    firstName: typeof member.firstName === 'string' ? member.firstName : undefined,
    lastName: typeof member.lastName === 'string' ? member.lastName : undefined,
    roles: deriveRolesFromMember(member),
    edges,
    updatedAt: Date.now(),
  }
  try {
    const prevRaw = localStorage.getItem(GRAPH_ROLES_STORAGE_KEY)
    const prev = prevRaw ? JSON.parse(prevRaw) : null
    const sigPrev = prev ? JSON.stringify({ roles: prev.roles, edges: prev.edges, memberId: prev.memberId }) : ''
    const sigNext = JSON.stringify({ roles: next.roles, edges: next.edges, memberId: next.memberId })
    localStorage.setItem(GRAPH_ROLES_STORAGE_KEY, JSON.stringify(next))
    if (sigPrev !== sigNext) {
      try { window.dispatchEvent(new Event('flc:privileges-changed')) } catch { /* SSR */ }
      return true
    }
  } catch { /* quota / private mode */ }
  return false
}

function loadPersistedGraphMemberRoles(userId?: string, email?: string): PersistedGraphRoles | null {
  try {
    const raw = localStorage.getItem(GRAPH_ROLES_STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as PersistedGraphRoles
    if (!parsed || typeof parsed !== 'object') return null
    const idMatch = userId && parsed.memberId && parsed.memberId === userId
    const emailMatch = email && parsed.email && parsed.email.toLowerCase() === email.toLowerCase()
    if (!idMatch && !emailMatch) return null
    return parsed
  } catch {
    return null
  }
}

export function clearPersistedGraphMemberRoles() {
  try { localStorage.removeItem(GRAPH_ROLES_STORAGE_KEY) } catch { /* ignore */ }
}

function mergeGraphRolesIntoPayload(payload: any): any {
  const uid = payload?.userId ?? payload?.id ?? payload?.sub
  const email = payload?.email
  const cached = loadPersistedGraphMemberRoles(uid, email)
  if (!cached) return payload
  const merged = { ...payload }
  merged.roles = mergeRoleLists(payload?.roles, cached.roles)
  if (cached.memberId && !merged.graphMemberId) merged.graphMemberId = cached.memberId
  if (cached.pictureUrl && !merged.pictureUrl) merged.pictureUrl = cached.pictureUrl
  if (cached.firstName && !merged.firstName) merged.firstName = cached.firstName
  if (cached.lastName && !merged.lastName) merged.lastName = cached.lastName
  if (cached.title && !merged.title) merged.title = cached.title
  for (const k of GRAPH_EDGE_KEYS) {
    const extra = cached.edges?.[k]
    if (!Array.isArray(extra) || extra.length === 0) continue
    const existing = Array.isArray(merged[k]) ? merged[k] : []
    const seen = new Set(existing.map((x: any) => x?.id).filter(Boolean))
    merged[k] = [...existing, ...extra.filter((x) => !seen.has(x.id))]
  }
  return merged
}

/** Merge church-level IDs that are missing from `payload` with whatever was
 *  persisted from the last login/refresh API response. JWT values always win. */
function mergeChurchContext(payload: any): any {
  const saved = loadPersistedChurchContext()
  const base = !saved ? payload : (() => {
    const merged = { ...payload }
    for (const lvl of CHURCH_LEVELS) {
      if (!merged[lvl]?.id && saved[lvl]?.id) merged[lvl] = saved[lvl]
    }
    return merged
  })()
  return mergeGraphRolesIntoPayload(base)
}

/** Persist church refs from a Supabase member_profiles row to localStorage.
 *  The row uses flat columns (denomination_id / denomination_name etc.) rather
 *  than nested objects. Called from LeaderHomeScreen when the JWT doesn't
 *  carry church IDs (e.g. denomination-level leaders after a stale login). */
export function persistChurchContextFromProfileRow(row: any) {
  if (!row) return
  const ctx: Record<string, { id: string; name: string }> = {}
  for (const lvl of CHURCH_LEVELS) {
    const id   = row[`${lvl}_id`]
    const name = row[`${lvl}_name`]
    if (id) ctx[lvl] = { id, name: name || lvl }
  }
  if (Object.keys(ctx).length) localStorage.setItem('churchContext', JSON.stringify(ctx))
}

/** Persist church refs found inside the JWT's `churchScopes` object
 *  (e.g. leadsCouncilOf, isAdminForDenominationOf) into the flat
 *  localStorage churchContext. This is a fallback for accounts whose
 *  member_profiles row is empty/missing but whose JWT does carry their
 *  own scope under churchScopes.
 *
 *  Non-destructive: existing keys are preserved (member_profiles wins). */
export function persistChurchContextFromJwt(churchScopes: any) {
  if (!churchScopes || typeof churchScopes !== 'object') return
  const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1)
  const existing = loadPersistedChurchContext() || {}
  const ctx: Record<string, { id: string; name: string }> = { ...existing }
  let added = false
  for (const lvl of CHURCH_LEVELS) {
    if (ctx[lvl]?.id) continue
    const ref =
      churchScopes[`isAdminFor${cap(lvl)}Of`] ??
      churchScopes[`leads${cap(lvl)}Of`]
    if (ref?.id) {
      ctx[lvl] = { id: ref.id, name: ref.name || lvl }
      added = true
    }
  }
  if (added) localStorage.setItem('churchContext', JSON.stringify(ctx))
}

/** Extract church refs from an auth API user object and persist to localStorage
 *  so they survive page refreshes (JWT may not embed all IDs). */
function persistChurchContext(userFields: any) {
  if (!userFields) return
  const ctx: Record<string, { id: string; name: string }> = {}
  for (const lvl of CHURCH_LEVELS) {
    if (userFields[lvl]?.id) ctx[lvl] = { id: userFields[lvl].id, name: userFields[lvl].name || lvl }
  }
  if (Object.keys(ctx).length) localStorage.setItem('churchContext', JSON.stringify(ctx))
}

// FLC scope hierarchy — single source of truth lives in types/app.ts.
// Imported into this module AND re-exported so existing imports of
// `{ SCOPE_LEVELS }` from auth keep working.
import { SCOPE_LEVELS } from '../types/app'
export { SCOPE_LEVELS }

export function getLevelFromRoles(roles = []) {
  const r = roles.map((x) => x.toLowerCase())
  const matches = []
  if (r.some((x) => x.includes('denomination'))) matches.push('denomination')
  if (r.some((x) => x.includes('oversight'))) matches.push('oversight')
  if (r.some((x) => x.includes('campus'))) matches.push('campus')
  if (r.some((x) => x.includes('stream'))) matches.push('stream')
  if (r.some((x) => x.includes('council'))) matches.push('council')
  if (r.some((x) => x.includes('governorship'))) matches.push('governorship')
  if (r.some((x) => x.includes('bacenta'))) matches.push('bacenta')
  if (matches.length === 0) return 'bacenta'
  // Pick the highest level the user holds.
  return matches.reduce((highest, lvl) =>
    SCOPE_LEVELS.indexOf(lvl) > SCOPE_LEVELS.indexOf(highest) ? lvl : highest
  )
}

export function isAdmin(roles = []) {
  return roles.some(r => r.startsWith('admin'));
}

function normalizeRoleList(input: unknown): string[] {
  if (!Array.isArray(input)) return []
  return input.filter((r): r is string => typeof r === 'string' && r.length > 0)
}

export function mergeRoleLists(...roleLists: unknown[]): string[] {
  const merged = new Set<string>()
  for (const list of roleLists) {
    for (const role of normalizeRoleList(list)) merged.add(role)
  }
  return [...merged]
}

function uniqueChurchContexts(contexts) {
  const seen = new Set()
  return contexts.filter((ctx) => {
    const key = `${ctx.level}:${ctx.id}`
    if (seen.has(key)) return false
    seen.add(key)
    return true
  })
}

function normalizeChurchContexts(member) {
  const toContext = (item, level, source) => {
    if (!item?.id) return null
    return {
      id: item.id,
      name: item.name || `${source} ${item.id.slice(0, 6)}`,
      level,
      source,
    }
  }

  const contexts = [
    ...(member?.leadsDenomination || []).map((x) => toContext(x, 'denomination', 'Denomination Lead')),
    ...(member?.isAdminForDenomination || []).map((x) => toContext(x, 'denomination', 'Denomination Admin')),
    ...(member?.leadsOversight || []).map((x) => toContext(x, 'oversight', 'Oversight Lead')),
    ...(member?.isAdminForOversight || []).map((x) => toContext(x, 'oversight', 'Oversight Admin')),
    ...(member?.leadsCampus || []).map((x) => toContext(x, 'campus', 'Campus Lead')),
    ...(member?.isAdminForCampus || []).map((x) => toContext(x, 'campus', 'Campus Admin')),
    ...(member?.leadsStream || []).map((x) => toContext(x, 'stream', 'Stream Lead')),
    ...(member?.isAdminForStream || []).map((x) => toContext(x, 'stream', 'Stream Admin')),
    ...(member?.isArrivalsAdminForStream || []).map((x) => toContext(x, 'stream', 'Stream Arrivals Admin')),
    ...(member?.isArrivalsCounterForStream || []).map((x) => toContext(x, 'stream', 'Stream Arrivals Counter')),
    ...(member?.isTellerForStream || []).map((x) => toContext(x, 'stream', 'Stream Teller')),
    ...(member?.leadsCouncil || []).map((x) => toContext(x, 'council', 'Council Lead')),
    ...(member?.isAdminForCouncil || []).map((x) => toContext(x, 'council', 'Council Admin')),
    ...(member?.isArrivalsAdminForCouncil || []).map((x) => toContext(x, 'council', 'Council Arrivals Admin')),
    ...(member?.isArrivalsPayerForCouncil || []).map((x) => toContext(x, 'council', 'Council Arrivals Payer')),
    ...(member?.leadsGovernorship || []).map((x) => toContext(x, 'governorship', 'Governorship Lead')),
    ...(member?.isAdminForGovernorship || []).map((x) => toContext(x, 'governorship', 'Governorship Admin')),
    ...(member?.isArrivalsAdminForGovernorship || []).map((x) => toContext(x, 'governorship', 'Governorship Arrivals Admin')),
    ...(member?.isArrivalsAdminForCampus || []).map((x) => toContext(x, 'campus', 'Campus Arrivals Admin')),
    ...(member?.leadsBacenta || []).map((x) => toContext(x, 'bacenta', 'Bacenta Lead')),
  ].filter(Boolean)

  const fallbackBacentaId = member?.bacenta?.id
  if (fallbackBacentaId) {
    contexts.push({
      id: fallbackBacentaId,
      name: member?.leadsBacenta?.[0]?.name || 'Assigned Bacenta',
      level: 'bacenta',
      source: 'Member Bacenta',
    })
  }

  return uniqueChurchContexts(contexts)
}

function localFallbackChurchContexts(payload) {
  return uniqueChurchContexts([
    payload?.denomination?.id
      ? { id: payload.denomination.id, name: payload.denomination.name || 'Denomination', level: 'denomination', source: 'Local Denomination' }
      : null,
    payload?.oversight?.id
      ? { id: payload.oversight.id, name: payload.oversight.name || 'Oversight', level: 'oversight', source: 'Local Oversight' }
      : null,
    payload?.campus?.id
      ? { id: payload.campus.id, name: payload.campus.name || 'Campus', level: 'campus', source: 'Local Campus' }
      : null,
    payload?.stream?.id
      ? { id: payload.stream.id, name: payload.stream.name || 'Stream', level: 'stream', source: 'Local Stream' }
      : null,
    payload?.council?.id
      ? { id: payload.council.id, name: payload.council.name || 'Council', level: 'council', source: 'Local Council' }
      : null,
    payload?.governorship?.id
      ? { id: payload.governorship.id, name: payload.governorship.name || 'Governorship', level: 'governorship', source: 'Local Governorship' }
      : null,
    payload?.bacenta?.id
      ? { id: payload.bacenta.id, name: payload.bacenta.name || 'Bacenta', level: 'bacenta', source: 'Local Bacenta' }
      : null,
  ].filter(Boolean))
}

function contextRank(level: string | undefined, source: string | undefined): number {
  const idx = SCOPE_LEVELS.indexOf((level as any) ?? 'bacenta')
  const levelScore = idx < 0 ? 0 : idx * 10
  const sourceScore = source === 'admin' ? 3 : source === 'leader' ? 2 : source === 'active' ? 1 : 0
  return levelScore + sourceScore
}

function buildChurchContexts(payload: any) {
  const bySource = localFallbackChurchContexts(payload)

  const roleScoped = uniqueChurchContexts([
    ...(payload?.isAdminForDenomination || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Denomination', level: 'denomination', source: 'admin' })),
    ...(payload?.isAdminForOversight || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Oversight', level: 'oversight', source: 'admin' })),
    ...(payload?.isAdminForCampus || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Campus', level: 'campus', source: 'admin' })),
    ...(payload?.isAdminForStream || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Stream', level: 'stream', source: 'admin' })),
    ...(payload?.isAdminForCouncil || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Council', level: 'council', source: 'admin' })),
    ...(payload?.isAdminForGovernorship || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Governorship', level: 'governorship', source: 'admin' })),
    ...(payload?.leadsDenomination || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Denomination', level: 'denomination', source: 'leader' })),
    ...(payload?.leadsOversight || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Oversight', level: 'oversight', source: 'leader' })),
    ...(payload?.leadsCampus || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Campus', level: 'campus', source: 'leader' })),
    ...(payload?.leadsStream || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Stream', level: 'stream', source: 'leader' })),
    ...(payload?.leadsCouncil || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Council', level: 'council', source: 'leader' })),
    ...(payload?.leadsGovernorship || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Governorship', level: 'governorship', source: 'leader' })),
    ...(payload?.leadsBacenta || []).map((x: any) => ({ id: x?.id, name: x?.name || 'Bacenta', level: 'bacenta', source: 'leader' })),
    payload?.churchScopes?.isAdminForDenominationOf?.id ? { id: payload.churchScopes.isAdminForDenominationOf.id, name: payload.churchScopes.isAdminForDenominationOf.name || 'Denomination', level: 'denomination', source: 'admin' } : null,
    payload?.churchScopes?.isAdminForOversightOf?.id ? { id: payload.churchScopes.isAdminForOversightOf.id, name: payload.churchScopes.isAdminForOversightOf.name || 'Oversight', level: 'oversight', source: 'admin' } : null,
    payload?.churchScopes?.isAdminForCampusOf?.id ? { id: payload.churchScopes.isAdminForCampusOf.id, name: payload.churchScopes.isAdminForCampusOf.name || 'Campus', level: 'campus', source: 'admin' } : null,
    payload?.churchScopes?.isAdminForStreamOf?.id ? { id: payload.churchScopes.isAdminForStreamOf.id, name: payload.churchScopes.isAdminForStreamOf.name || 'Stream', level: 'stream', source: 'admin' } : null,
    payload?.churchScopes?.isAdminForCouncilOf?.id ? { id: payload.churchScopes.isAdminForCouncilOf.id, name: payload.churchScopes.isAdminForCouncilOf.name || 'Council', level: 'council', source: 'admin' } : null,
    payload?.churchScopes?.isAdminForGovernorshipOf?.id ? { id: payload.churchScopes.isAdminForGovernorshipOf.id, name: payload.churchScopes.isAdminForGovernorshipOf.name || 'Governorship', level: 'governorship', source: 'admin' } : null,
    payload?.churchScopes?.leadsDenominationOf?.id ? { id: payload.churchScopes.leadsDenominationOf.id, name: payload.churchScopes.leadsDenominationOf.name || 'Denomination', level: 'denomination', source: 'leader' } : null,
    payload?.churchScopes?.leadsOversightOf?.id ? { id: payload.churchScopes.leadsOversightOf.id, name: payload.churchScopes.leadsOversightOf.name || 'Oversight', level: 'oversight', source: 'leader' } : null,
    payload?.churchScopes?.leadsCampusOf?.id ? { id: payload.churchScopes.leadsCampusOf.id, name: payload.churchScopes.leadsCampusOf.name || 'Campus', level: 'campus', source: 'leader' } : null,
    payload?.churchScopes?.leadsStreamOf?.id ? { id: payload.churchScopes.leadsStreamOf.id, name: payload.churchScopes.leadsStreamOf.name || 'Stream', level: 'stream', source: 'leader' } : null,
    payload?.churchScopes?.leadsCouncilOf?.id ? { id: payload.churchScopes.leadsCouncilOf.id, name: payload.churchScopes.leadsCouncilOf.name || 'Council', level: 'council', source: 'leader' } : null,
    payload?.churchScopes?.leadsGovernorshipOf?.id ? { id: payload.churchScopes.leadsGovernorshipOf.id, name: payload.churchScopes.leadsGovernorshipOf.name || 'Governorship', level: 'governorship', source: 'leader' } : null,
    payload?.churchScopes?.leadsBacentaOf?.id ? { id: payload.churchScopes.leadsBacentaOf.id, name: payload.churchScopes.leadsBacentaOf.name || 'Bacenta', level: 'bacenta', source: 'leader' } : null,
  ].filter((x: any) => !!x?.id))

  const base = roleScoped.length > 0 ? roleScoped : bySource
  return [...base].sort((a: any, b: any) => contextRank(b.level, b.source) - contextRank(a.level, a.source))
}

const TOKEN_SKEW_SEC = 30  // treat token as expired 30s early

export function isTokenExpired(token: string): boolean {
  const payload = decodeJWT(token)
  if (!payload?.exp) return true
  return payload.exp - TOKEN_SKEW_SEC < Date.now() / 1000
}

// Wider lead time for RequireAuth's background poll (see RequireAuth.tsx):
// that check only runs every TOKEN_CHECK_INTERVAL_MS, and a slow/flaky
// connection (packed venue, weak signal) can make a refresh take a while to
// land — so "due for refresh" needs more slack than "currently unusable".
const TOKEN_PROACTIVE_REFRESH_SEC = 5 * 60

export function isTokenNearExpiry(token: string): boolean {
  const payload = decodeJWT(token)
  if (!payload?.exp) return true
  return payload.exp - TOKEN_PROACTIVE_REFRESH_SEC < Date.now() / 1000
}

export function getCurrentUser() {
  const token = localStorage.getItem('accessToken');
  if (token) {
    const payload = decodeJWT(token);
    if (payload && !isTokenExpired(token)) return enrichUser(mergeChurchContext(payload));
  }
  return null;
}

// Attempt a silent token refresh using the httpOnly refresh cookie.
//
// Portal policy we mirror: clear the session only on a real auth rejection
// (401/403). A dropped mobile connection mid-service must NOT look like
// "logged out" — callers use refreshSessionDetailed() to tell the difference.
const REFRESH_TIMEOUT_MS = 10_000

export type SessionRefreshResult =
  | { status: 'ok'; user: ReturnType<typeof enrichUser> }
  | { status: 'unauthorized' }
  | { status: 'unavailable' }

// Concurrent callers (RequireAuth poll + gqlRequest 401 retry + splash) must
// share one POST — otherwise a flaky network multiplies refresh traffic.
let refreshInflight: Promise<SessionRefreshResult> | null = null

export async function refreshSessionDetailed(): Promise<SessionRefreshResult> {
  if (refreshInflight) return refreshInflight
  refreshInflight = doRefreshSession().finally(() => { refreshInflight = null })
  return refreshInflight
}

// Refresh failures that mean "this session can't be renewed — sign in again".
// 404 is included on purpose: when the auth service retired POST /auth/refresh
// (SYN-173) every refresh 404'd, and treating that as a network blip parked
// every returning user on "Can't reach the server" with no way forward.
// Only timeouts, rate limits and 5xx are worth a Retry.
function isDeadSessionStatus(status: number): boolean {
  return isAuthHttpStatus(status) || status === 400 || status === 404
}

async function doRefreshSession(): Promise<SessionRefreshResult> {
  try {
    // The refresh token is an httpOnly cookie set by the auth service at login
    // (SYN-173), relayed first-party by api/flc-auth. JS never sees it, so there
    // is nothing to send in the body — `credentials: 'include'` carries the
    // cookie, including on the cross-origin native shells.
    //
    // A stalled request (dropped mobile connection mid-flight) must not hang
    // forever — RequireAuth's background poll gates on this call settling to
    // release its in-flight guard, so an unbounded hang would silently
    // disable proactive refresh for the rest of the session.
    const res = await fetchWithTimeout(`${authApiUrl()}/refresh-token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      credentials: 'include',
      body: '{}',
    }, { timeoutMs: REFRESH_TIMEOUT_MS })
    if (!res.ok) {
      return isDeadSessionStatus(res.status)
        ? { status: 'unauthorized' }
        : { status: 'unavailable' }
    }
    const data = await res.json().catch(() => null)
    // Flat on the current endpoint; nested on older auth-service versions.
    const accessToken = data?.accessToken || data?.tokens?.accessToken
    if (!accessToken) return { status: 'unauthorized' }
    localStorage.setItem('accessToken', accessToken)
    const payload = decodeJWT(accessToken)
    if (!payload) return { status: 'unauthorized' }
    const { id, ...userFields } = data.user ?? {}
    // Persist church refs from the refresh response so getCurrentUser() can use them.
    persistChurchContext(userFields)
    const mergedRoles = mergeRoleLists(payload?.roles, userFields?.roles)
    const user = enrichUser({ ...mergeChurchContext(payload), ...userFields, roles: mergedRoles, userId: payload.userId ?? id })
    import('./graphProfileSync').then(({ syncGraphProfileForUserBackground }) => {
      syncGraphProfileForUserBackground(user, { force: true })
    })
    return { status: 'ok', user }
  } catch (err) {
    return isNetworkError(err) ? { status: 'unavailable' } : { status: 'unauthorized' }
  }
}

/** Convenience wrapper — null on any failure. Prefer refreshSessionDetailed
 *  when deciding whether to log the user out. */
export async function refreshSession(): Promise<ReturnType<typeof enrichUser> | null> {
  const result = await refreshSessionDetailed()
  return result.status === 'ok' ? result.user : null
}

// NOTE: there is no superadmins allowlist any more.
//
// Superadmin is now derived solely from the graph: holding `adminDenomination`
// grants it (see enrichUser below), which was already the product policy — the
// Supabase `superadmins` table was a third, parallel grant path that could
// disagree with the graph and had to be maintained by hand.
//
// Consequence, recorded deliberately: anyone who was in that table WITHOUT
// adminDenomination lost superadmin when it was dropped. Restore access by
// granting the role in the FL graph, not by reintroducing an allowlist.
//
// superviewers is unaffected and still allowlist-based — it grants read-only
// cross-scope visibility that has no graph equivalent.

// The super flags persist the result of the Supabase allowlist RPCs across
// reloads. They store the email they were granted for, so a flag left behind
// by (or hand-crafted for) a different account is ignored. Legacy value '1'
// (pre-email format) is accepted until verifySuperPrivileges() rewrites it.
function readSuperFlag(key: string, email: string): boolean {
  const v = localStorage.getItem(key)
  if (!v) return false
  return v === '1' || (!!email && v === email)
}

const VERIFY_SUPER_TS_KEY = 'flc:superFlagsVerifiedAt'
const VERIFY_SUPER_INTERVAL = 5 * 60 * 1000

/** Re-check the superadmins / superviewers allowlists and sync the local
 *  flags. Corrects both stale grants (revoked in the table) and tampered
 *  flags (set by hand in devtools). Returns true when either flag changed.
 *  Throttled per session; RPC failures leave the flags untouched. */
export async function verifySuperPrivileges(
  user: { email?: string } | null | undefined,
  opts?: { force?: boolean },
): Promise<boolean> {
  const email = (user?.email || '').toLowerCase().trim()
  if (!email) return false
  try {
    const last = Number(sessionStorage.getItem(VERIFY_SUPER_TS_KEY) || 0)
    if (!opts?.force && Date.now() - last < VERIFY_SUPER_INTERVAL) return false
  } catch { /* private mode */ }

  try { sessionStorage.setItem(VERIFY_SUPER_TS_KEY, String(Date.now())) } catch { /* ignore */ }

  // Both allowlists are gone, so this no longer GRANTS anything — it only
  // revokes. That is exactly why it is retained rather than deleted: a flag
  // written by a previous build would otherwise keep granting privileges the
  // graph does not, for as long as that browser's localStorage survives.
  //
  // Safe to delete once every active session has logged in at least once after
  // this change (login clears both flags unconditionally).
  const hadSA = readSuperFlag('superAdminOverride', email)
  const hadSV = readSuperFlag('superViewerOverride', email)
  if (hadSA) localStorage.removeItem('superAdminOverride')
  if (hadSV) localStorage.removeItem('superViewerOverride')

  const changed = hadSA || hadSV
  if (changed) {
    // Let live providers (ChurchFocusContext etc.) re-read getCurrentUser().
    try { window.dispatchEvent(new Event('flc:privileges-changed')) } catch { /* SSR */ }
  }
  return changed
}

/** Fire-and-forget wrapper for route guards. */
export function verifySuperPrivilegesBackground(user: { email?: string } | null | undefined): void {
  verifySuperPrivileges(user).catch(() => { /* best-effort */ })
}

export function enrichUser(payload) {
  const roles = mergeRoleLists(payload?.roles)
  // Superadmin is derived from the GRAPH, via the roles in the JWT:
  // `adminDenomination` grants it, as does an explicit `superAdmin` role.
  //
  // The Supabase `superadmins` allowlist that used to be a third grant path is
  // gone — it was a hand-maintained list that could disagree with the graph.
  // To grant superadmin now, give the person `adminDenomination` in the graph.
  //
  // `localOverride` is retained only so a flag written by a PREVIOUS build stops
  // mattering the moment verifySuperPrivileges() or a login clears it; nothing
  // sets it any more.
  const email = (payload?.email || '').toLowerCase().trim()
  const denominationAdmin = roles.includes('adminDenomination')
  const superAdmin = roles.includes('superAdmin') || denominationAdmin
  // superViewer is likewise no longer grantable — the superviewers allowlist was
  // its only source and it had no graph equivalent. The flag and every
  // downstream `isSuperViewer` branch are left in place (they simply evaluate
  // false) so the capability can be reinstated from a graph role later without
  // rebuilding the plumbing.
  const superViewer = !superAdmin && readSuperFlag('superViewerOverride', email)
  const level = getLevelFromRoles(roles);
  const unitName =
    payload.bacenta?.name ||
    payload.governorship?.name ||
    payload.council?.name ||
    payload.stream?.name ||
    payload.campus?.name ||
    payload.oversight?.name ||
    payload.denomination?.name || '';
  const churchContexts = buildChurchContexts(payload)
  const activeChurch = churchContexts[0] || null
  const title = localStorage.getItem('memberTitle') || payload.title || undefined
  return {
    ...payload,
    roles,
    title,
    level: activeChurch?.level || level,
    unitName: activeChurch?.name || unitName,
    isAdmin: superAdmin || superViewer || isAdmin(roles),
    isSuperAdmin: superAdmin,
    isSuperViewer: superViewer,
    churchContexts,
    activeChurch,
  }
}

/** Returns "Title FirstName LastName" — any missing parts are omitted. */
export function formatName(user: { title?: string; firstName?: string; lastName?: string } | null | undefined): string {
  return [user?.title, user?.firstName, user?.lastName].filter(Boolean).join(' ')
}

export function canCreateMeetings(user: any): boolean {
  if (!user) return false
  if (user.isSuperViewer) return false
  if (user.isSuperAdmin) return true
  const roles = mergeRoleLists(user.roles)
  return roles.some((role) => /^admin(Governorship|Council|Stream|Campus|Oversight|Denomination)$/.test(role))
    || roles.some((role) => /^leader(Governorship|Council|Stream|Campus|Oversight|Denomination)$/.test(role))
}

export async function fetchLeadChurchesByEmail(email, accessToken) {
  if (!email) throw new Error('Email is required to load church contexts')
  if (!accessToken) throw new Error('Access token is required to load church contexts')

  const response = await fetchWithTimeout(leadChurchesUrl(), {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${accessToken}`,
    },
    body: JSON.stringify({ email }),
  }, { timeoutMs: 10_000, retries: 1, retryUnsafe: true })

  const json = await response.json().catch(() => ({}))
  if (!response.ok) {
    throw new Error(json?.message || 'Failed to fetch lead churches')
  }

  return json
}

export async function resolveChurchContextsForUser(user) {
  try {
    const token = localStorage.getItem('accessToken')
    const leadChurchesPayload = await fetchLeadChurchesByEmail(user.email, token)
    const churchContexts = normalizeChurchContexts(leadChurchesPayload)
    if (churchContexts.length) {
      return {
        member: leadChurchesPayload?.user || null,
        churchContexts,
        activeChurch: churchContexts[0],
      }
    }
  } catch {
    // fall back to local user payload if graphql is unavailable
  }

  const churchContexts = localFallbackChurchContexts(user)
  return {
    member: null,
    churchContexts,
    activeChurch: churchContexts[0] || null,
  }
}

export function withActiveChurch(user, church) {
  const nextChurch = church || user?.activeChurch || null
  if (!nextChurch) return user
  return {
    ...user,
    activeChurch: nextChurch,
    level: nextChurch.level,
    unitName: nextChurch.name,
  }
}

// ── Real login call ───────────────────────────────────────────────────────

// Always use the same-origin /flc-auth path (or VITE_API_ORIGIN on native).
// Dev  → Vite proxy rewrites to the Lambda URL (vite.config.js).
// Prod → Vercel rewrite in vercel.json forwards it server-side.
// Neither exposes the Lambda URL to the browser. Web calls are same-origin
// (no CORS); native (Capacitor) calls are cross-origin and rely on the CORS
// headers the proxy functions set for the native shells (api/_cors.js).
function authApiUrl() {
  const raw = (import.meta.env.VITE_AUTH_API_URL || 'https://auth.firstlovecenter.com').trim()
  return raw.replace(/\/+$/, '').replace(/\/login$/i, '')
}

export async function loginWithCredentials(email, password) {
  const res = await fetchWithTimeout(`${authApiUrl()}/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    // Lets the browser store the httpOnly refresh cookie the auth service sets
    // on success (SYN-173). Same-origin on web; required on native.
    credentials: 'include',
    body: JSON.stringify({ email, password }),
  }, { timeoutMs: 12_000 });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data.error || data.message || 'Login failed'), { status: res.status });

  const accessToken = data.accessToken || data.tokens?.accessToken
  if (!accessToken) throw new Error('Login failed')
  localStorage.setItem('accessToken', accessToken);
  // Refresh tokens now live only in the httpOnly cookie. Clear any value an
  // older build stored (including the literal "undefined" it wrote once the
  // auth service stopped returning one).
  localStorage.removeItem('refreshToken');

  const payload = decodeJWT(accessToken);
  const { id, ...userFields } = data.user ?? {};

  // Persist church refs so getCurrentUser() can fill in IDs not in the JWT.
  persistChurchContext(userFields)

  // Privileges now come from the graph roles carried in the JWT — no allowlist
  // round trip at login. Clear any flags a previous build wrote so a stale
  // grant cannot outlive the allowlists that produced it.
  localStorage.removeItem('superAdminOverride')
  localStorage.removeItem('superViewerOverride')
  clearPersistedGraphMemberRoles()
  // Clear persisted eligibility cache so the new SA/SV status is picked up
  // immediately rather than waiting for the 30-min localStorage TTL to expire.
  try {
    const toRemove: string[] = []
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i)
      if (k && k.startsWith('flc:elig:v2:')) toRemove.push(k)
    }
    toRemove.forEach((k) => localStorage.removeItem(k))
  } catch { /* ignore */ }

  const mergedRoles = mergeRoleLists(payload?.roles, userFields?.roles)
  const user = enrichUser({ ...payload, ...userFields, roles: mergedRoles, userId: payload.userId ?? id });

  // LoginScreen performs the graph-backed eligibility check. Keeping that
  // work in one place avoids a duplicate background graph probe racing the
  // authoritative login gate on every login.
  return user;
}

export function logout() {
  const uid = decodeJWT(localStorage.getItem('accessToken') || '')?.userId
  // Ask the auth service to clear the httpOnly refresh cookie. Best-effort:
  // local logout must not wait on the network, and the cookie expires anyway.
  fetch(`${authApiUrl()}/logout`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    credentials: 'include',
    body: '{}',
  }).catch(() => {})
  localStorage.removeItem('accessToken');
  localStorage.removeItem('refreshToken');
  localStorage.removeItem('pictureUrl');
  localStorage.removeItem('memberTitle');
  localStorage.removeItem('superAdminOverride');
  localStorage.removeItem('superViewerOverride');
  localStorage.removeItem('churchContext');
  localStorage.removeItem('flc:faceSetupSkipped'); // FACE_SETUP_SKIPPED_KEY
  clearPersistedGraphMemberRoles();
  // Minted Supabase token (MINTED_TOKEN_STORAGE_KEY in supabaseTokenExchange.ts).
  localStorage.removeItem('flc:sbAccessToken');
  import('./graphProfileSync').then(({ clearGraphProfileSyncMarker }) => {
    clearGraphProfileSyncMarker(uid)
  })
  import('./membersApi').then(({ clearResolveCurrentMemberCache }) => {
    clearResolveCurrentMemberCache()
  })
}

export async function requestPasswordReset(email: string) {
  const res = await fetchWithTimeout(`${authApiUrl()}/forgot-password`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email }),
  }, { timeoutMs: 12_000 })
  const data = await res.json().catch(() => ({}))
  if (!res.ok) throw new Error(data.error || data.message || 'Request failed')
  return data
}

export async function confirmPasswordReset(token: string, newPassword: string) {
  const res = await fetchWithTimeout(`${authApiUrl()}/reset-password`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token, newPassword }),
  }, { timeoutMs: 12_000 })
  const data = await res.json().catch(() => ({}))
  if (!res.ok) throw new Error(data.error || data.message || 'Reset failed')
  return data
}
