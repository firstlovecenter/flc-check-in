// Server-side Neo4j read proxy for direct, unpaginated directory & hierarchy
// queries without exposing Neo4j credentials to clients.
//
// Reads:
//   NEO4J_URI       — neo4j+s://..., bolt+s://..., or https://...
//   NEO4J_HTTP_URL  — optional explicit HTTP(S) base or query/v2 URL override
//   NEO4J_USER      — Neo4j username
//   NEO4J_PASSWORD  — Neo4j password
//   NEO4J_DATABASE  — database name (default: "neo4j")
//
// Always sends `accessMode: "READ"` to Neo4j Query API v2 and filters strictly
// to active 7-level hierarchy nodes and active members. When unconfigured,
// responds with 501 { configured: false } so clients fall back cleanly.

import crypto from 'node:crypto'
import { applyCors } from './_cors.js'

const VALID_LEVELS = new Map([
  ['bacenta', 'Bacenta'],
  ['governorship', 'Governorship'],
  ['council', 'Council'],
  ['stream', 'Stream'],
  ['campus', 'Campus'],
  ['oversight', 'Oversight'],
  ['denomination', 'Denomination'],
])

const LABEL_TO_LEVEL = new Map(
  [...VALID_LEVELS.entries()].map(([level, label]) => [label, level]),
)

const CHILD_LEVEL = new Map([
  ['denomination', 'oversight'],
  ['oversight', 'campus'],
  ['campus', 'stream'],
  ['stream', 'council'],
  ['council', 'governorship'],
  ['governorship', 'bacenta'],
])

const TOKEN_CACHE_TTL_MS = 5 * 60_000
const TOKEN_CACHE_MAX = 1000
const tokenCache = new Map()

const TREE_SYNC_COOLDOWN_MS = 60_000
let lastTreeSyncAt = 0
let inflightTreeSync = null

export function resetTreeSyncCooldown() {
  lastTreeSyncAt = 0
  inflightTreeSync = null
}

export function isAllowedLevel(level) {
  return typeof level === 'string' && VALID_LEVELS.has(level)
}

export function normalizeNeo4jHttpUrl(rawUri, database = 'neo4j', explicitHttpUrl = '') {
  const db = encodeURIComponent((database || 'neo4j').trim() || 'neo4j')

  if (explicitHttpUrl && typeof explicitHttpUrl === 'string' && explicitHttpUrl.trim()) {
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

  if (!rawUri || typeof rawUri !== 'string') return null
  const trimmed = rawUri.trim()
  if (!trimmed) return null

  try {
    const schemeFixed = trimmed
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
      // Bolt TLS port -> Neo4j HTTPS/HTTP Query API v2 port
      url.port = url.protocol === 'https:' ? '7473' : '7474'
    }

    return `${url.origin}/db/${db}/query/v2`
  } catch {
    return null
  }
}

export function mapNeo4jQueryV2Rows(payload) {
  const fields = payload?.data?.fields
  const values = payload?.data?.values
  if (!Array.isArray(fields) || !Array.isArray(values)) return []
  return values.map((row) => {
    const obj = {}
    for (let i = 0; i < fields.length; i++) {
      obj[fields[i]] = row[i]
    }
    return obj
  })
}

// Nested ancestor chains match GraphQL MemberFields so web buildScopeChains(m)
// and iOS parseGraphMember(raw) resolve every multi-hierarchy chain coherently
// in a single Cypher query without cross-splicing hierarchies.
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
    isAdminForDenomination: [(m)-[:IS_ADMIN_FOR]->(c:Denomination) | { id: c.id, name: c.name }]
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

async function verifyViaSupabaseTokenExchange(token, supabaseUrl, supabaseKey, fetchImpl) {
  if (!supabaseUrl || !supabaseKey) return false
  const resp = await fetchImpl(`${supabaseUrl.replace(/\/$/, '')}/functions/v1/flc-token-exchange`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      apikey: supabaseKey,
      Authorization: `Bearer ${supabaseKey}`,
    },
    body: JSON.stringify({ token }),
    signal: AbortSignal.timeout(6000),
  })
  if (!resp.ok) return false
  const json = await resp.json().catch(() => null)
  return Boolean(json?.access_token)
}

async function verifyViaGraphql(token, graphqlUrl, fetchImpl) {
  if (!graphqlUrl) return false
  const resp = await fetchImpl(graphqlUrl, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${token}`,
    },
    body: JSON.stringify({ query: 'query VerifyToken { members(limit: 1) { id } }' }),
    signal: AbortSignal.timeout(8000),
  })
  if (!resp.ok) return false
  const json = await resp.json().catch(() => null)
  return Boolean(json && !(Array.isArray(json.errors) && json.errors.length > 0))
}

async function verifyBearerToken(authHeader, env, fetchImpl) {
  if (!authHeader || !authHeader.startsWith('Bearer ')) return false
  const token = authHeader.slice(7).trim()
  if (!token) return false

  const key = crypto.createHash('sha256').update(token).digest('hex')
  const cachedExp = tokenCache.get(key)
  if (cachedExp && Date.now() < cachedExp) return true

  const supabaseUrl = (env.SUPABASE_URL || env.VITE_SUPABASE_URL || '').trim()
  const supabaseKey = (env.SUPABASE_PUBLISHABLE_KEY || env.VITE_SUPABASE_PUBLISHABLE_KEY || env.SUPABASE_ANON_KEY || '').trim()
  const graphqlUrl = (env.VITE_MEMBER_GRAPHQL_URL || env.MEMBER_GRAPHQL_URL || '').trim()

  let verified = false
  if (supabaseUrl && supabaseKey) {
    verified = await verifyViaSupabaseTokenExchange(token, supabaseUrl, supabaseKey, fetchImpl).catch(() => false)
  }
  if (!verified && graphqlUrl) {
    verified = await verifyViaGraphql(token, graphqlUrl, fetchImpl).catch(() => false)
  }
  if (!verified) return false

  if (tokenCache.size >= TOKEN_CACHE_MAX) tokenCache.clear()
  tokenCache.set(key, Date.now() + TOKEN_CACHE_TTL_MS)
  return true
}

async function runCypher(config, statement, parameters, fetchImpl) {
  const auth = Buffer.from(`${config.user}:${config.password}`).toString('base64')
  const resp = await fetchImpl(config.queryUrl, {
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

function levelFromLabels(labels) {
  if (!Array.isArray(labels)) return null
  for (const lbl of labels) {
    const mapped = LABEL_TO_LEVEL.get(lbl)
    if (mapped) return mapped
  }
  return null
}

export function createNeo4jHandler({ env = process.env, fetchImpl = fetch } = {}) {
  return async function handler(req, res) {
    if (applyCors(req, res)) return
    res.setHeader('Cache-Control', 'no-store')

    if (req.method !== 'POST') {
      return res.status(405).json({ error: 'Method not allowed' })
    }

    const queryUrl = normalizeNeo4jHttpUrl(
      env.NEO4J_URI,
      env.NEO4J_DATABASE || 'neo4j',
      env.NEO4J_HTTP_URL || '',
    )
    const user = env.NEO4J_USER
    const password = env.NEO4J_PASSWORD
    if (!queryUrl || !user || !password) {
      return res.status(501).json({
        configured: false,
        error: 'Neo4j proxy is not configured',
      })
    }

    const authorized = await verifyBearerToken(req.headers?.authorization, env, fetchImpl).catch(() => false)
    if (!authorized) {
      return res.status(401).json({ error: 'Unauthorized' })
    }

    const { action, params = {} } = req.body || {}
    const config = { queryUrl, user, password }

    try {
      switch (action) {
        case 'resolveCurrentMember': {
          const userId = String(params.userId || '')
          const email = String(params.email || '').toLowerCase().trim()
          if (!userId && !email) return res.status(400).json({ error: 'userId or email required' })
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
            fetchImpl,
          )
          return res.status(200).json({ member: rows[0]?.member || null })
        }

        case 'getMembersInScope': {
          const level = String(params.level || '')
          const churchId = String(params.churchId || '')
          const label = VALID_LEVELS.get(level)
          if (!label || !churchId) {
            return res.status(400).json({ error: 'Valid level and churchId required' })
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
            fetchImpl,
          )
          return res.status(200).json({ members: rows.map((r) => r.member).filter(Boolean) })
        }

        case 'searchChurches': {
          const q = String(params.query || '').trim().toLowerCase()
          const limit = Math.min(50, Math.max(1, Number(params.limit) || 12))
          if (q.length < 2) return res.status(200).json({ churches: [] })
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
            fetchImpl,
          )
          return res.status(200).json({ churches: rows })
        }

        case 'searchMembers': {
          const q = String(params.query || '').trim().toLowerCase()
          const limit = Math.min(50, Math.max(1, Number(params.limit) || 25))
          if (q.length < 2) return res.status(200).json({ members: [] })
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
            fetchImpl,
          )
          return res.status(200).json({ members: rows.map((r) => r.member).filter(Boolean) })
        }

        case 'getChildChurches': {
          const level = String(params.level || '')
          const id = String(params.id || '')
          const parentLabel = VALID_LEVELS.get(level)
          const childLvl = CHILD_LEVEL.get(level)
          const childLabel = childLvl ? VALID_LEVELS.get(childLvl) : null
          if (!parentLabel || !childLabel || !id) {
            return res.status(200).json({ churches: [] })
          }
          const rows = await runCypher(
            config,
            `
            MATCH (:${parentLabel} { id: $id })-[:HAS]->(c:${childLabel})
            RETURN c.id AS id, c.name AS name, $childLvl AS level
            ORDER BY c.name ASC
            `,
            { id, childLvl },
            fetchImpl,
          )
          return res.status(200).json({ churches: rows })
        }

        case 'getChildScopeLeaders': {
          const level = String(params.level || '')
          const id = String(params.id || '')
          const parentLabel = VALID_LEVELS.get(level)
          const childLvl = CHILD_LEVEL.get(level)
          const childLabel = childLvl ? VALID_LEVELS.get(childLvl) : null
          if (!parentLabel || !childLabel || !id) {
            return res.status(200).json({ leaders: [] })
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
            fetchImpl,
          )
          return res.status(200).json({ leaders: rows })
        }

        case 'getChurchAncestors': {
          const level = String(params.level || '')
          const id = String(params.id || '')
          const startLabel = VALID_LEVELS.get(level)
          if (!startLabel || !id) return res.status(400).json({ error: 'Valid level and id required' })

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
            fetchImpl,
          )
          const rawChain = Array.isArray(rows[0]?.chain) ? rows[0].chain : []
          const ancestors = rawChain
            .map((n) => ({
              level: levelFromLabels(n.labels) || level,
              id: n.id,
              name: n.name ?? null,
            }))
            .filter((n) => Boolean(n.id))
          return res.status(200).json({ ancestors })
        }

        case 'syncTreeNow': {
          const force = Boolean(params.force)
          const serviceKey = (env.SUPABASE_SERVICE_ROLE_KEY || '').trim()
          if (!serviceKey) {
            return res.status(200).json({ ok: false, skipped: 'service_role_not_configured' })
          }
          if (inflightTreeSync) {
            const joined = await inflightTreeSync
            return res.status(joined.status).json(joined.body)
          }
          const now = Date.now()
          if (!force && lastTreeSyncAt > 0 && now - lastTreeSyncAt < TREE_SYNC_COOLDOWN_MS) {
            return res.status(200).json({ ok: true, skipped: 'cooldown', lastSyncedAt: lastTreeSyncAt })
          }
          const { syncNeo4jTreeToSupabase } = await import('./cron/sync-neo4j-tree.js')
          inflightTreeSync = syncNeo4jTreeToSupabase({
            env,
            fetchImpl,
            triggeredBy: 'event:neo4j',
          })
          try {
            const synced = await inflightTreeSync
            if (synced.status === 200) {
              lastTreeSyncAt = Date.now()
            }
            return res.status(synced.status).json(synced.body)
          } finally {
            inflightTreeSync = null
          }
        }

        default:
          return res.status(400).json({ error: 'Unknown action' })
      }
    } catch (err) {
      return res.status(502).json({ error: err?.message || 'Neo4j query failed' })
    }
  }
}

export default createNeo4jHandler()
