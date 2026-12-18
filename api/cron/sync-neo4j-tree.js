// Daily 12:00 AM UTC/GMT cron handler — mirrors the entire FLC church spine,
// active servant edges, and leader profiles directly from Neo4j into Supabase
// (`apply_graph_snapshot` + `refresh_member_profiles_from_graph`) using Neo4j
// credentials only (no admin user token required).
//
// Reads:
//   NEO4J_URI, NEO4J_USER, NEO4J_PASSWORD, NEO4J_DATABASE (optional: NEO4J_HTTP_URL)
//   SUPABASE_URL (or VITE_SUPABASE_URL), SUPABASE_SERVICE_ROLE_KEY
//   CRON_SECRET / TREE_SYNC_KEY (optional auth secret for Vercel Cron or manual runs)

import { mapNeo4jQueryV2Rows, normalizeNeo4jHttpUrl } from '../neo4j-members.js'

const SPINE_LABELS = [
  'Denomination',
  'Oversight',
  'Campus',
  'Stream',
  'Council',
  'Governorship',
  'Bacenta',
]

const LABEL_TO_LEVEL = {
  Denomination: 'denomination',
  Oversight: 'oversight',
  Campus: 'campus',
  Stream: 'stream',
  Council: 'council',
  Governorship: 'governorship',
  Bacenta: 'bacenta',
}

async function runReadCypher(config, statement, parameters = {}, fetchImpl = fetch) {
  const auth = Buffer.from(`${config.user}:${config.password}`).toString('base64')
  const resp = await fetchImpl(config.queryUrl, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Basic ${auth}`,
    },
    body: JSON.stringify({ statement, parameters, accessMode: 'READ' }),
    signal: AbortSignal.timeout(25_000),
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

function detectLevel(labels) {
  if (!Array.isArray(labels)) return null
  for (const lbl of SPINE_LABELS) {
    if (labels.includes(lbl)) return LABEL_TO_LEVEL[lbl]
  }
  return null
}

export async function pullFullTreeFromNeo4j(config, fetchImpl = fetch) {
  const churchCypher = `
    MATCH (c)
    WHERE c:Denomination OR c:Oversight OR c:Campus OR c:Stream OR c:Council OR c:Governorship OR c:Bacenta
    OPTIONAL MATCH (p)-[:HAS]->(c)
    WHERE p:Denomination OR p:Oversight OR p:Campus OR p:Stream OR p:Council OR p:Governorship
    RETURN c.id AS id, c.name AS name, labels(c) AS labels, p.id AS parent_id
  `
  const edgeCypher = `
    MATCH (m:Member)-[r:LEADS|DEPUTY_LEADS|IS_ADMIN_FOR]->(c)
    WHERE NOT (m:Inactive OR m:Archived)
      AND (c:Denomination OR c:Oversight OR c:Campus OR c:Stream OR c:Council OR c:Governorship OR c:Bacenta)
      AND NOT (type(r) = 'IS_ADMIN_FOR' AND c:Bacenta)
      AND NOT (type(r) = 'DEPUTY_LEADS' AND NOT c:Bacenta)
    RETURN m.id AS member_id, type(r) AS edge_type, c.id AS church_id, labels(c) AS church_labels
  `
  const memberCypher = `
    MATCH (m:Member)-[r:LEADS|DEPUTY_LEADS|IS_ADMIN_FOR]->(c)
    WHERE NOT (m:Inactive OR m:Archived)
      AND (c:Denomination OR c:Oversight OR c:Campus OR c:Stream OR c:Council OR c:Governorship OR c:Bacenta)
      AND NOT (type(r) = 'IS_ADMIN_FOR' AND c:Bacenta)
      AND NOT (type(r) = 'DEPUTY_LEADS' AND NOT c:Bacenta)
    WITH DISTINCT m
    OPTIONAL MATCH (m)-[:HAS_TITLE]->(t:Title)
    RETURN m.id AS id,
           m.email AS email,
           head(collect(t.name)) AS title,
           m.firstName AS first_name,
           m.lastName AS last_name,
           coalesce(m.phoneNumber, m.whatsappNumber) AS phone,
           m.pictureUrl AS picture_url
  `

  const [rawChurches, rawEdges, rawMembers] = await Promise.all([
    runReadCypher(config, churchCypher, {}, fetchImpl),
    runReadCypher(config, edgeCypher, {}, fetchImpl),
    runReadCypher(config, memberCypher, {}, fetchImpl),
  ])

  const churches = []
  for (const c of rawChurches) {
    const level = detectLevel(c.labels)
    if (!c.id || !level) continue
    churches.push({
      id: c.id,
      level,
      name: c.name ?? null,
      parent_id: level === 'denomination' ? null : (c.parent_id ?? null),
      labels: Array.isArray(c.labels) ? c.labels : [],
    })
  }

  const edges = []
  for (const e of rawEdges) {
    const level = detectLevel(e.church_labels)
    if (!e.member_id || !e.church_id || !level) continue
    edges.push({
      member_id: e.member_id,
      church_id: e.church_id,
      level,
      edge_type: e.edge_type,
    })
  }

  const members = rawMembers
    .filter((m) => Boolean(m?.id))
    .map((m) => ({
      id: m.id,
      email: typeof m.email === 'string' ? m.email : null,
      title: m.title ?? null,
      first_name: m.first_name ?? null,
      last_name: m.last_name ?? null,
      phone: m.phone ?? null,
      picture_url: m.picture_url ?? null,
    }))

  return { churches, members, edges }
}

function isAuthorizedCron(req, env) {
  const cronSecret = (env.CRON_SECRET || '').trim()
  const syncKey = (env.TREE_SYNC_KEY || '').trim()
  if (!cronSecret && !syncKey) return true

  const authHeader = String(req.headers?.authorization || '').trim()
  const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : ''
  const headerKey = String(req.headers?.['x-tree-sync-key'] || '').trim()

  if (cronSecret && bearer === cronSecret) return true
  if (syncKey && (headerKey === syncKey || bearer === syncKey)) return true
  return false
}

export async function syncNeo4jTreeToSupabase({
  env = process.env,
  fetchImpl = fetch,
  triggeredBy = 'cron:neo4j',
} = {}) {
  const queryUrl = normalizeNeo4jHttpUrl(
    env.NEO4J_URI,
    env.NEO4J_DATABASE || 'neo4j',
    env.NEO4J_HTTP_URL || '',
  )
  const user = (env.NEO4J_USER || '').trim()
  const password = (env.NEO4J_PASSWORD || '').trim()
  const supabaseUrl = (env.SUPABASE_URL || env.VITE_SUPABASE_URL || '').trim().replace(/\/$/, '')
  const serviceKey = (env.SUPABASE_SERVICE_ROLE_KEY || '').trim()

  if (!queryUrl || !user || !password || !supabaseUrl || !serviceKey) {
    return {
      status: 501,
      body: {
        ok: false,
        configured: false,
        error: 'Neo4j or Supabase service role credentials are not configured',
      },
    }
  }

  const started = Date.now()
  let snapshot
  try {
    snapshot = await pullFullTreeFromNeo4j({ queryUrl, user, password }, fetchImpl)
  } catch (err) {
    return {
      status: 502,
      body: {
        ok: false,
        source: 'neo4j',
        reason: 'neo4j_pull_failed',
        detail: err?.message || String(err),
      },
    }
  }
  const pullMs = Date.now() - started

  const applyRes = await fetchImpl(`${supabaseUrl}/rest/v1/rpc/apply_graph_snapshot`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
    },
    body: JSON.stringify({
      p_churches: snapshot.churches,
      p_members: snapshot.members,
      p_edges: snapshot.edges,
      p_triggered_by: triggeredBy,
    }),
    signal: AbortSignal.timeout(25_000),
  })
  const applied = await applyRes.json().catch(() => null)

  let profiles = null
  if (applyRes.ok && applied?.ok) {
    const profRes = await fetchImpl(`${supabaseUrl}/rest/v1/rpc/refresh_member_profiles_from_graph`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
      },
      body: '{}',
      signal: AbortSignal.timeout(25_000),
    })
    profiles = await profRes.json().catch(() => ({ ok: false, reason: `http_${profRes.status}` }))
  }

  const summary = {
    ...(applied && typeof applied === 'object' ? applied : { ok: false, reason: 'apply_failed' }),
    source: 'neo4j',
    churches: snapshot.churches.length,
    members: snapshot.members.length,
    edges: snapshot.edges.length,
    profiles,
    pull_ms: pullMs,
    total_ms: Date.now() - started,
  }

  return {
    status: applyRes.ok && applied?.ok ? 200 : applyRes.ok ? 409 : 500,
    body: summary,
  }
}

export function createTreeSyncCronHandler({ env = process.env, fetchImpl = fetch } = {}) {
  return async function handler(req, res) {
    res.setHeader('Cache-Control', 'no-store')
    if (req.method !== 'GET' && req.method !== 'POST') {
      return res.status(405).json({ error: 'Method not allowed' })
    }

    if (!isAuthorizedCron(req, env)) {
      return res.status(401).json({ ok: false, error: 'Unauthorized' })
    }

    const result = await syncNeo4jTreeToSupabase({ env, fetchImpl, triggeredBy: 'cron:neo4j' })
    return res.status(result.status).json(result.body)
  }
}

export default createTreeSyncCronHandler()
