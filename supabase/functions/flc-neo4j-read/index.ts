// flc-neo4j-read — Direct read-only Neo4j Aura HTTP Query API v2 Edge Function.
// Eliminates Vercel proxy hops for Hineni Web, Hineni iOS, and FLC One.
//
// Auth (fast path -> introspection fallback):
//   1. Fast (<1ms, zero network): `x-supabase-token` (or Bearer token if it is
//      a minted Supabase exchange JWT) verified locally with `EXCHANGE_JWT_SECRET`.
//   2. Fallback (5-min SHA-256 cache): `x-flc-token` (or Bearer token) verified
//      against `FLC_GRAPHQL_URL` using Neo4j-GraphQL v6 syntax.
//
// Always sends `accessMode: "READ"` to Neo4j Aura.

import * as jose from 'https://esm.sh/jose@5.9.6'

const VALID_LEVELS = new Map<string, string>([
  ['bacenta', 'Bacenta'],
  ['governorship', 'Governorship'],
  ['council', 'Council'],
  ['stream', 'Stream'],
  ['campus', 'Campus'],
  ['oversight', 'Oversight'],
  ['denomination', 'Denomination'],
])

const LABEL_TO_LEVEL = new Map<string, string>(
  [...VALID_LEVELS.entries()].map(([lvl, label]) => [label, lvl]),
)

const CHILD_LEVEL = new Map<string, string>([
  ['denomination', 'oversight'],
  ['oversight', 'campus'],
  ['campus', 'stream'],
  ['stream', 'council'],
  ['council', 'governorship'],
  ['governorship', 'bacenta'],
])

const ALLOWED_ORIGINS = new Set([
  'https://hineni.firstlovecenter.com',
  'http://localhost:3000',
  'http://127.0.0.1:3000',
  'http://localhost:5173',
  'capacitor://localhost',
  'https://localhost',
])

const TOKEN_CACHE_TTL_MS = 5 * 60_000
const TOKEN_CACHE_MAX = 1000
const tokenCache = new Map<string, number>()

const TREE_SYNC_COOLDOWN_MS = 60_000
let lastTreeSyncAt = 0

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get('origin') ?? ''
  const allow = ALLOWED_ORIGINS.has(origin) ? origin : 'https://hineni.firstlovecenter.com'
  return {
    'Access-Control-Allow-Origin': allow,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-flc-token, x-supabase-token',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}

function jsonResponse(body: Record<string, unknown>, status: number, req: Request): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders(req),
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
    },
  })
}

function normalizeNeo4jHttpUrl(rawUri: string, database = 'neo4j', explicitHttpUrl = ''): string | null {
  const db = encodeURIComponent((database || 'neo4j').trim() || 'neo4j')

  if (explicitHttpUrl && explicitHttpUrl.trim()) {
    try {
      const explicit = new URL(explicitHttpUrl.trim())
      if (!['https:', 'http:'].includes(explicit.protocol)) return null
      if (/\/db\/[^/]+\/query\/v2\/?$/i.test(explicit.pathname)) {
        return explicit.toString().replace(/\/$/, '')
      }
      return `${explicit.origin}/db/${db}/query/v2`
    } catch {
      return null
    }
  }

  if (!rawUri || !rawUri.trim()) return null
  try {
    const schemeFixed = rawUri.trim()
      .replace(/^neo4j\+s:\/\//i, 'https://')
      .replace(/^bolt\+s:\/\//i, 'https://')
      .replace(/^neo4j\+ssc:\/\//i, 'https://')
      .replace(/^bolt\+ssc:\/\//i, 'https://')
      .replace(/^neo4j:\/\//i, 'http://')
      .replace(/^bolt:\/\//i, 'http://')
    const url = new URL(schemeFixed)
    if (!['https:', 'http:'].includes(url.protocol)) return null

    const isAura = url.hostname.toLowerCase().endsWith('.databases.neo4j.io')
    if (isAura) {
      if (url.port === '7687') url.port = ''
    } else if (url.port === '7687') {
      url.port = url.protocol === 'https:' ? '7473' : '7474'
    }
    return `${url.origin}/db/${db}/query/v2`
  } catch {
    return null
  }
}

function mapNeo4jQueryV2Rows(payload: any): Array<Record<string, any>> {
  const fields = payload?.data?.fields
  const values = payload?.data?.values
  if (!Array.isArray(fields) || !Array.isArray(values)) return []
  return values.map((row: any[]) => {
    const obj: Record<string, any> = {}
    for (let i = 0; i < fields.length; i++) {
      obj[fields[i]] = row[i]
    }
    return obj
  })
}

async function sha256Hex(input: string): Promise<string> {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input))
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

function levelFromLabels(labels: unknown): string | null {
  if (!Array.isArray(labels)) return null
  for (const lbl of labels) {
    const mapped = LABEL_TO_LEVEL.get(String(lbl))
    if (mapped) return mapped
  }
  return null
}

const GOV_CHAIN_FIELDS = `
  id: g.id, name: g.name,
  council: head([(g)<-[:HAS]-(co:Council) | {
    id: co.id, name: co.name,
    stream: head([(co)<-[:HAS]-(st:Stream) | {
      id: st.id, name: st.name,
      campus: head([(st)<-[:HAS]-(ca:Campus) | {
        id: ca.id, name: ca.name,
        oversight: head([(ca)<-[:HAS]-(ov:Oversight) | {
          id: ov.id, name: ov.name,
          denomination: head([(ov)<-[:HAS]-(dn:Denomination) | { id: dn.id, name: dn.name }])
        }])
      }])
    }])
  }])
`

const COUNCIL_CHAIN_FIELDS = `
  id: c.id, name: c.name,
  stream: head([(c)<-[:HAS]-(st:Stream) | {
    id: st.id, name: st.name,
    campus: head([(st)<-[:HAS]-(ca:Campus) | {
      id: ca.id, name: ca.name,
      oversight: head([(ca)<-[:HAS]-(ov:Oversight) | {
        id: ov.id, name: ov.name,
        denomination: head([(ov)<-[:HAS]-(dn:Denomination) | { id: dn.id, name: dn.name }])
      }])
    }])
  }])
`

const STREAM_CHAIN_FIELDS = `
  id: c.id, name: c.name,
  campus: head([(c)<-[:HAS]-(ca:Campus) | {
    id: ca.id, name: ca.name,
    oversight: head([(ca)<-[:HAS]-(ov:Oversight) | {
      id: ov.id, name: ov.name,
      denomination: head([(ov)<-[:HAS]-(dn:Denomination) | { id: dn.id, name: dn.name }])
    }])
  }])
`

const CAMPUS_CHAIN_FIELDS = `
  id: c.id, name: c.name,
  oversight: head([(c)<-[:HAS]-(ov:Oversight) | {
    id: ov.id, name: ov.name,
    denomination: head([(ov)<-[:HAS]-(dn:Denomination) | { id: dn.id, name: dn.name }])
  }])
`

const OVERSIGHT_CHAIN_FIELDS = `
  id: c.id, name: c.name,
  denomination: head([(c)<-[:HAS]-(dn:Denomination) | { id: dn.id, name: dn.name }])
`

const MEMBER_RETURN_CLAUSE = `
  m {
    .id, .firstName, .middleName, .lastName, .fullName, .email,
    .phoneNumber, .whatsappNumber, .pictureUrl,
    title: head([(m)-[:HAS_TITLE]->(t:Title) | { name: t.name }]),
    bacenta: head([(m)-[:BELONGS_TO]->(b:Bacenta) | { id: b.id, name: b.name }]),
    leadsBacenta: [(m)-[:LEADS|DEPUTY_LEADS]->(c:Bacenta) | {
      id: c.id, name: c.name,
      governorship: head([(c)<-[:HAS]-(g:Governorship) | { ${GOV_CHAIN_FIELDS} }])
    }],
    leadsGovernorship: [(m)-[:LEADS]->(g:Governorship) | { ${GOV_CHAIN_FIELDS} }],
    leadsCouncil: [(m)-[:LEADS]->(c:Council) | { ${COUNCIL_CHAIN_FIELDS} }],
    leadsStream: [(m)-[:LEADS]->(c:Stream) | { ${STREAM_CHAIN_FIELDS} }],
    leadsCampus: [(m)-[:LEADS]->(c:Campus) | { ${CAMPUS_CHAIN_FIELDS} }],
    leadsOversight: [(m)-[:LEADS]->(c:Oversight) | { ${OVERSIGHT_CHAIN_FIELDS} }],
    leadsDenomination: [(m)-[:LEADS]->(c:Denomination) | { id: c.id, name: c.name }],
    isAdminForGovernorship: [(m)-[:IS_ADMIN_FOR]->(g:Governorship) | { ${GOV_CHAIN_FIELDS} }],
    isAdminForCouncil: [(m)-[:IS_ADMIN_FOR]->(c:Council) | { ${COUNCIL_CHAIN_FIELDS} }],
    isAdminForStream: [(m)-[:IS_ADMIN_FOR]->(c:Stream) | { ${STREAM_CHAIN_FIELDS} }],
    isAdminForCampus: [(m)-[:IS_ADMIN_FOR]->(c:Campus) | { ${CAMPUS_CHAIN_FIELDS} }],
    isAdminForOversight: [(m)-[:IS_ADMIN_FOR]->(c:Oversight) | { ${OVERSIGHT_CHAIN_FIELDS} }],
    isAdminForDenomination: [(m)-[:IS_ADMIN_FOR]->(c:Denomination) | { id: c.id, name: c.name }],
    isArrivalsAdminForGovernorship: [(m)-[:DOES_ARRIVALS_FOR]->(g:Governorship) | { ${GOV_CHAIN_FIELDS} }],
    isArrivalsAdminForCouncil: [(m)-[:DOES_ARRIVALS_FOR]->(c:Council) | { ${COUNCIL_CHAIN_FIELDS} }],
    isArrivalsAdminForStream: [(m)-[:DOES_ARRIVALS_FOR]->(c:Stream) | { ${STREAM_CHAIN_FIELDS} }],
    isArrivalsAdminForCampus: [(m)-[:DOES_ARRIVALS_FOR]->(c:Campus) | { ${CAMPUS_CHAIN_FIELDS} }],
    isArrivalsCounterForStream: [(m)-[:COUNTS_ARRIVALS_FOR]->(c:Stream) | { ${STREAM_CHAIN_FIELDS} }],
    isArrivalsPayerForCouncil: [(m)-[:IS_ARRIVALS_PAYER_FOR]->(c:Council) | { ${COUNCIL_CHAIN_FIELDS} }],
    isTellerForStream: [(m)-[:IS_TELLER_FOR]->(c:Stream) | { ${STREAM_CHAIN_FIELDS} }]
  } AS member
`

const ACTIVE_MEMBER_GUARD = 'NOT (m:Inactive OR m:Archived)'

const ACTIVE_SERVANT_PREDICATE = `
  (
    EXISTS { MATCH (m)-[:LEADS|DEPUTY_LEADS]->(ch:Bacenta) }
    OR EXISTS {
      MATCH (m)-[:LEADS|IS_ADMIN_FOR]->(ch)
      WHERE ch:Governorship OR ch:Council OR ch:Stream OR ch:Campus OR ch:Oversight OR ch:Denomination
    }
  )
`

async function verifyLocalExchangeJwt(token: string): Promise<boolean> {
  const secret = (Deno.env.get('EXCHANGE_JWT_SECRET') || '').trim()
  if (!secret || !token) return false
  try {
    const key = new TextEncoder().encode(secret)
    await jose.jwtVerify(token, key)
    return true
  } catch {
    return false
  }
}

async function verifyFlcTokenViaGraphql(token: string): Promise<boolean> {
  const graphqlUrl = (Deno.env.get('FLC_GRAPHQL_URL') || 'https://api-synago.firstlovecenter.com/graphql').trim()
  if (!graphqlUrl || !token) return false
  try {
    const resp = await fetch(graphqlUrl, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ query: 'query VerifyToken { members(where: { id: { eq: "__ping__" } }) { id } }' }),
      signal: AbortSignal.timeout(6000),
    })
    if (!resp.ok) return false
    const json = await resp.json().catch(() => null)
    return Boolean(json && !(Array.isArray(json.errors) && json.errors.length > 0))
  } catch {
    return false
  }
}

async function authorizeRequest(req: Request): Promise<boolean> {
  const sbToken = (req.headers.get('x-supabase-token') || '').trim()
  if (sbToken && await verifyLocalExchangeJwt(sbToken)) {
    return true
  }

  const authHeader = req.headers.get('authorization') || ''
  const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : ''
  const apikey = (req.headers.get('apikey') || '').trim()
  const flcToken = (req.headers.get('x-flc-token') || '').trim() || (bearer && bearer !== apikey ? bearer : '')

  if (!flcToken) return false

  // Fast path: bearer might itself be a minted exchange JWT
  if (await verifyLocalExchangeJwt(flcToken)) {
    return true
  }

  const cacheKey = await sha256Hex(flcToken)
  const exp = tokenCache.get(cacheKey)
  if (exp && Date.now() < exp) return true

  const ok = await verifyFlcTokenViaGraphql(flcToken)
  if (!ok) return false

  if (tokenCache.size >= TOKEN_CACHE_MAX) tokenCache.clear()
  tokenCache.set(cacheKey, Date.now() + TOKEN_CACHE_TTL_MS)
  return true
}

async function runCypher(
  config: { queryUrl: string; user: string; password: string },
  statement: string,
  parameters: Record<string, unknown>,
): Promise<Array<Record<string, any>>> {
  const auth = btoa(`${config.user}:${config.password}`)
  const resp = await fetch(config.queryUrl, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Basic ${auth}`,
    },
    body: JSON.stringify({ statement, parameters, accessMode: 'READ' }),
    signal: AbortSignal.timeout(15_000),
  })
  const payload = await resp.json().catch(() => ({}))
  if (!resp.ok) {
    throw new Error(payload?.errors?.[0]?.message || `Neo4j HTTP ${resp.status}`)
  }
  if (Array.isArray(payload?.errors) && payload.errors.length > 0) {
    throw new Error(payload.errors[0].message || 'Neo4j query error')
  }
  return mapNeo4jQueryV2Rows(payload)
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: corsHeaders(req) })
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405, req)
  }

  const queryUrl = normalizeNeo4jHttpUrl(
    Deno.env.get('NEO4J_URI') || '',
    Deno.env.get('NEO4J_DATABASE') || 'neo4j',
    Deno.env.get('NEO4J_HTTP_URL') || '',
  )
  const user = Deno.env.get('NEO4J_USER') || ''
  const password = Deno.env.get('NEO4J_PASSWORD') || ''
  if (!queryUrl || !user || !password) {
    return jsonResponse({ configured: false, error: 'Neo4j secrets not configured' }, 501, req)
  }

  const authorized = await authorizeRequest(req).catch(() => false)
  if (!authorized) {
    return jsonResponse({ error: 'Unauthorized' }, 401, req)
  }

  const body = await req.json().catch(() => ({}))
  const action = String(body?.action || '')
  const params = (body?.params && typeof body.params === 'object') ? body.params : {}
  const config = { queryUrl, user, password }

  try {
    switch (action) {
      case 'resolveCurrentMember': {
        const userId = String(params.userId || '')
        const email = String(params.email || '').toLowerCase().trim()
        if (!userId && !email) {
          return jsonResponse({ error: 'userId or email required' }, 400, req)
        }
        const rows = await runCypher(
          config,
          `
          MATCH (m:Member)
          WHERE ${ACTIVE_MEMBER_GUARD}
            AND (($userId <> '' AND m.id = $userId)
              OR ($email <> '' AND toLower(coalesce(m.email, '')) = $email))
          RETURN ${MEMBER_RETURN_CLAUSE}
          ORDER BY CASE WHEN m.id = $userId THEN 0 ELSE 1 END
          LIMIT 1
          `,
          { userId, email },
        )
        return jsonResponse({ member: rows[0]?.member || null }, 200, req)
      }

      case 'getMembersInScope': {
        const level = String(params.level || '')
        const churchId = String(params.churchId || '')
        const label = VALID_LEVELS.get(level)
        if (!label || !churchId) {
          return jsonResponse({ error: 'Valid level and churchId required' }, 400, req)
        }
        const rows = await runCypher(
          config,
          `
          MATCH (root:${label} { id: $churchId })
          OPTIONAL MATCH (root)-[:HAS*0..6]->(sub)
          WHERE sub:Denomination OR sub:Oversight OR sub:Campus OR sub:Stream OR sub:Council OR sub:Governorship OR sub:Bacenta
          WITH collect(DISTINCT sub) AS churches
          UNWIND churches AS ch
          MATCH (m:Member)-[r:LEADS|DEPUTY_LEADS|IS_ADMIN_FOR]->(ch)
          WHERE ${ACTIVE_MEMBER_GUARD}
            AND NOT (type(r) = 'IS_ADMIN_FOR' AND ch:Bacenta)
            AND NOT (type(r) = 'DEPUTY_LEADS' AND NOT ch:Bacenta)
          WITH DISTINCT m
          RETURN ${MEMBER_RETURN_CLAUSE}
          `,
          { churchId },
        )
        return jsonResponse({ members: rows.map((r) => r.member).filter(Boolean) }, 200, req)
      }

      case 'searchChurches': {
        const q = String(params.query || '').trim().toLowerCase()
        const limit = Math.min(50, Math.max(1, Number(params.limit) || 12))
        if (q.length < 2) return jsonResponse({ churches: [] }, 200, req)
        const rows = await runCypher(
          config,
          `
          MATCH (c)
          WHERE (c:Denomination OR c:Oversight OR c:Campus OR c:Stream OR c:Council OR c:Governorship)
            AND toLower(coalesce(c.name, '')) CONTAINS $q
          WITH c, [lbl IN labels(c) WHERE lbl IN ['Denomination','Oversight','Campus','Stream','Council','Governorship']][0] AS lbl
          RETURN c.id AS id, c.name AS name, toLower(lbl) AS level
          ORDER BY c.name ASC
          LIMIT $limit
          `,
          { q, limit },
        )
        return jsonResponse({ churches: rows }, 200, req)
      }

      case 'searchMembers': {
        const q = String(params.query || '').trim().toLowerCase()
        const limit = Math.min(50, Math.max(1, Number(params.limit) || 25))
        if (q.length < 2) return jsonResponse({ members: [] }, 200, req)
        const rows = await runCypher(
          config,
          `
          MATCH (m:Member)
          WHERE ${ACTIVE_MEMBER_GUARD}
            AND (
              toLower(coalesce(m.firstName, '')) CONTAINS $q
              OR toLower(coalesce(m.lastName, '')) CONTAINS $q
              OR toLower(coalesce(m.email, '')) CONTAINS $q
              OR toLower(coalesce(m.firstName, '') + ' ' + coalesce(m.lastName, '')) CONTAINS $q
            )
            AND ${ACTIVE_SERVANT_PREDICATE}
          RETURN ${MEMBER_RETURN_CLAUSE}
          LIMIT $limit
          `,
          { q, limit },
        )
        return jsonResponse({ members: rows.map((r) => r.member).filter(Boolean) }, 200, req)
      }

      case 'getChildChurches': {
        const level = String(params.level || '')
        const id = String(params.id || '')
        const parentLabel = VALID_LEVELS.get(level)
        const childLvl = CHILD_LEVEL.get(level)
        const childLabel = childLvl ? VALID_LEVELS.get(childLvl) : null
        if (!parentLabel || !childLabel || !id) {
          return jsonResponse({ churches: [] }, 200, req)
        }
        const rows = await runCypher(
          config,
          `
          MATCH (:${parentLabel} { id: $id })-[:HAS]->(c:${childLabel})
          RETURN c.id AS id, c.name AS name, $childLvl AS level
          ORDER BY c.name ASC
          `,
          { id, childLvl },
        )
        return jsonResponse({ churches: rows }, 200, req)
      }

      case 'getChildScopeLeaders':
      case 'getChildLeaders': {
        const level = String(params.level || '')
        const id = String(params.id || '')
        const parentLabel = VALID_LEVELS.get(level)
        const childLvl = CHILD_LEVEL.get(level)
        const childLabel = childLvl ? VALID_LEVELS.get(childLvl) : null
        if (!parentLabel || !childLabel || !id) {
          return jsonResponse({ leaders: [] }, 200, req)
        }
        const rows = await runCypher(
          config,
          `
          MATCH (:${parentLabel} { id: $id })-[:HAS]->(c:${childLabel})<-[:LEADS]-(m:Member)
          WHERE ${ACTIVE_MEMBER_GUARD}
          RETURN c.id AS churchId,
                 m.id AS id,
                 trim(coalesce(m.firstName, '') + ' ' + coalesce(m.lastName, '')) AS name,
                 m.pictureUrl AS pictureUrl
          ORDER BY c.name ASC
          `,
          { id },
        )
        return jsonResponse({ leaders: rows }, 200, req)
      }

      case 'getChurchAncestors': {
        const level = String(params.level || '')
        const id = String(params.id || '')
        const startLabel = VALID_LEVELS.get(level)
        if (!startLabel || !id) {
          return jsonResponse({ error: 'Valid level and id required' }, 400, req)
        }
        const rows = await runCypher(
          config,
          `
          MATCH (target:${startLabel} { id: $id })
          OPTIONAL MATCH p = (d:Denomination)-[:HAS*0..6]->(target)
          WITH target, nodes(p) AS ns
          RETURN CASE WHEN ns IS NULL
            THEN [{ id: target.id, name: target.name, labels: labels(target) }]
            ELSE [n IN ns | { id: n.id, name: n.name, labels: labels(n) }]
          END AS chain
          LIMIT 1
          `,
          { id },
        )
        const rawChain = Array.isArray(rows[0]?.chain) ? rows[0].chain : []
        const ancestors = rawChain
          .map((n: any) => ({
            level: levelFromLabels(n.labels) || level,
            id: n.id,
            name: n.name ?? null,
          }))
          .filter((n: any) => Boolean(n.id))
        return jsonResponse({ ancestors }, 200, req)
      }

      case 'syncTreeNow': {
        const force = Boolean(params.force)
        const now = Date.now()
        if (!force && lastTreeSyncAt > 0 && now - lastTreeSyncAt < TREE_SYNC_COOLDOWN_MS) {
          return jsonResponse({ ok: true, skipped: 'cooldown', lastSyncedAt: lastTreeSyncAt }, 200, req)
        }
        const supabaseUrl = (Deno.env.get('SUPABASE_URL') || '').trim().replace(/\/$/, '')
        const anonKey = (Deno.env.get('SUPABASE_ANON_KEY') || '').trim()
        const flcToken = (req.headers.get('x-flc-token') || '').trim()
        if (!supabaseUrl || !anonKey) {
          return jsonResponse({ ok: false, skipped: 'supabase_env_missing' }, 200, req)
        }
        const syncKey = (Deno.env.get('TREE_SYNC_KEY') || '').trim()
        const headers: Record<string, string> = {
          'Content-Type': 'application/json',
          apikey: anonKey,
          Authorization: `Bearer ${anonKey}`,
        }
        if (syncKey) headers['x-tree-sync-key'] = syncKey
        const syncResp = await fetch(`${supabaseUrl}/functions/v1/flc-tree-sync`, {
          method: 'POST',
          headers,
          body: JSON.stringify(flcToken ? { token: flcToken } : {}),
          signal: AbortSignal.timeout(25_000),
        })
        const syncData = await syncResp.json().catch(() => ({ ok: syncResp.ok }))
        if (syncResp.ok) lastTreeSyncAt = Date.now()
        return jsonResponse(syncData, syncResp.status, req)
      }

      default:
        return jsonResponse({ error: 'Unknown action' }, 400, req)
    }
  } catch (err) {
    return jsonResponse({ error: (err as Error)?.message || 'Neo4j query failed' }, 502, req)
  }
})
