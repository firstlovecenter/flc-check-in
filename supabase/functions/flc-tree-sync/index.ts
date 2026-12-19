// flc-tree-sync — mirrors the FL Admin Portal church tree and servant edges
// into graph_churches / graph_members / graph_servant_edges (migration 046).
//
// Data sources (in priority order):
//   1. Direct read-only Neo4j Query API v2 (`NEO4J_URI` / `NEO4J_HTTP_URL`,
//      `NEO4J_USER`, `NEO4J_PASSWORD`, `NEO4J_DATABASE`). Pulls the full church
//      spine, active servant edges, and leader profiles in 3 parallel Cypher
//      queries (~1–2 s total) with `accessMode: "READ"`.
//   2. Fallback: FLC GraphQL (`FLC_GRAPHQL_URL`) paginated pull if Neo4j secrets
//      are not configured.
//
// Auth:
//   - Scheduled cron runs authenticate with `x-tree-sync-key` (`TREE_SYNC_KEY`).
//   - Manual admin runs send a caller FLC JWT verified to hold a Denomination
//     role edge (`leadsDenomination` or `isAdminForDenomination`).
//
// Secrets:
//   NEO4J_URI, NEO4J_USER, NEO4J_PASSWORD, NEO4J_DATABASE (optional: NEO4J_HTTP_URL)
//   FLC_GRAPHQL_URL, FLC_SERVICE_TOKEN, TREE_SYNC_KEY
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, SUPABASE_ANON_KEY (for token check)

const ALLOWED_ORIGINS = ['https://hineni.firstlovecenter.com', 'capacitor://localhost', 'https://localhost']

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get('origin') ?? ''
  const allowedOrigin = ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0]
  return {
    'Access-Control-Allow-Origin': allowedOrigin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-tree-sync-key',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}

const PAGE_SIZE = 250
const CONCURRENCY = 3
const GRAPH_TIMEOUT_MS = 25_000
const MAX_PAGES = 400 // 100k rows — a runaway guard, not a real limit

type Level = 'denomination' | 'oversight' | 'campus' | 'stream' | 'council' | 'governorship' | 'bacenta'
type EdgeType = 'LEADS' | 'DEPUTY_LEADS' | 'IS_ADMIN_FOR'

interface ChurchRow { id: string; level: Level; name: string | null; parent_id: string | null; labels: string[] }
interface MemberRow {
  id: string; email: string | null; title: string | null; first_name: string | null
  last_name: string | null; phone: string | null; picture_url: string | null
}
interface EdgeRow { member_id: string; church_id: string; level: Level; edge_type: EdgeType }

interface Neo4jConfig {
  queryUrl: string
  user: string
  password: string
}

const SPINE_LABELS = ['Denomination', 'Oversight', 'Campus', 'Stream', 'Council', 'Governorship', 'Bacenta'] as const
const LABEL_TO_LEVEL: Record<string, Level> = {
  Denomination: 'denomination',
  Oversight: 'oversight',
  Campus: 'campus',
  Stream: 'stream',
  Council: 'council',
  Governorship: 'governorship',
  Bacenta: 'bacenta',
}

// Root list field, and the field naming each level's parent (portal SDL).
const LEVELS: Array<{ level: Level; root: string; parent: string | null; extra?: string }> = [
  { level: 'denomination', root: 'denominations', parent: null },
  { level: 'oversight',    root: 'oversights',    parent: 'denomination' },
  { level: 'campus',       root: 'campuses',      parent: 'oversight' },
  { level: 'stream',       root: 'streams',       parent: 'campus' },
  { level: 'council',      root: 'councils',      parent: 'stream' },
  { level: 'governorship', root: 'governorships', parent: 'council' },
  { level: 'bacenta',      root: 'bacentas',      parent: 'governorship', extra: 'labels deputyLeader { id }' },
]

const MEMBER_EDGES: Array<{ field: string; level: Level; type: EdgeType }> = [
  { field: 'leadsBacenta',           level: 'bacenta',      type: 'LEADS' },
  { field: 'leadsGovernorship',      level: 'governorship', type: 'LEADS' },
  { field: 'leadsCouncil',           level: 'council',      type: 'LEADS' },
  { field: 'leadsStream',            level: 'stream',       type: 'LEADS' },
  { field: 'leadsCampus',            level: 'campus',       type: 'LEADS' },
  { field: 'leadsOversight',         level: 'oversight',    type: 'LEADS' },
  { field: 'leadsDenomination',      level: 'denomination', type: 'LEADS' },
  { field: 'isAdminForGovernorship', level: 'governorship', type: 'IS_ADMIN_FOR' },
  { field: 'isAdminForCouncil',      level: 'council',      type: 'IS_ADMIN_FOR' },
  { field: 'isAdminForStream',       level: 'stream',       type: 'IS_ADMIN_FOR' },
  { field: 'isAdminForCampus',       level: 'campus',       type: 'IS_ADMIN_FOR' },
  { field: 'isAdminForOversight',    level: 'oversight',    type: 'IS_ADMIN_FOR' },
  { field: 'isAdminForDenomination', level: 'denomination', type: 'IS_ADMIN_FOR' },
]

const MEMBERS_PAGE_QUERY = `
  query TreeSyncMembers($limit: Int!, $offset: Int!) {
    members(limit: $limit, offset: $offset, sort: [{ id: ASC }]) {
      id email firstName lastName phoneNumber whatsappNumber pictureUrl
      title { name }
      ${MEMBER_EDGES.map((e) => `${e.field} { id }`).join('\n      ')}
    }
  }
`

const CALLER_QUERY = `
  query TreeSyncCaller($id: ID!, $email: String!) {
    byId: members(where: { id_EQ: $id }, limit: 1) { id leadsDenomination { id } isAdminForDenomination { id } }
    byEmail: members(where: { email_EQ: $email }, limit: 1) { id leadsDenomination { id } isAdminForDenomination { id } }
  }
`

class GraphError extends Error {
  constructor(message: string, readonly authRejected = false) { super(message) }
}

function json(body: Record<string, unknown>, status = 200, req?: Request): Response {
  const ch = req ? corsHeaders(req) : { 'Access-Control-Allow-Origin': ALLOWED_ORIGINS[0], 'Vary': 'Origin' }
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...ch, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  })
}

function normalizeNeo4jHttpUrl(rawUri?: string | null, database = 'neo4j', explicitHttpUrl?: string | null): string | null {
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

function getNeo4jConfig(): Neo4jConfig | null {
  const queryUrl = normalizeNeo4jHttpUrl(
    Deno.env.get('NEO4J_URI'),
    Deno.env.get('NEO4J_DATABASE') || 'neo4j',
    Deno.env.get('NEO4J_HTTP_URL'),
  )
  const user = Deno.env.get('NEO4J_USER')?.trim()
  const password = Deno.env.get('NEO4J_PASSWORD')?.trim()
  if (!queryUrl || !user || !password) return null
  return { queryUrl, user, password }
}

async function runNeo4jQuery<T = Record<string, unknown>>(
  cfg: Neo4jConfig,
  statement: string,
  parameters: Record<string, unknown> = {},
): Promise<T[]> {
  const auth = btoa(`${cfg.user}:${cfg.password}`)
  const res = await fetch(cfg.queryUrl, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Basic ${auth}` },
    body: JSON.stringify({ statement, parameters, accessMode: 'READ' }),
    signal: AbortSignal.timeout(GRAPH_TIMEOUT_MS),
  })
  const payload = await res.json().catch(() => ({}))
  if (!res.ok) {
    throw new GraphError(payload?.errors?.[0]?.message || `neo4j HTTP ${res.status}`)
  }
  if (Array.isArray(payload?.errors) && payload.errors.length > 0) {
    throw new GraphError(String(payload.errors[0]?.message ?? 'neo4j query error'))
  }
  const fields: string[] = payload?.data?.fields ?? []
  const values: unknown[][] = payload?.data?.values ?? []
  return values.map((row) => {
    const obj: Record<string, unknown> = {}
    for (let i = 0; i < fields.length; i++) obj[fields[i]] = row[i]
    return obj as T
  })
}

async function pullSnapshotFromNeo4j(cfg: Neo4jConfig) {
  const churchCypher = `
    MATCH (c)
    WHERE c:Denomination OR c:Oversight OR c:Campus OR c:Stream OR c:Council OR c:Governorship OR c:Bacenta
    CALL {
      WITH c
      OPTIONAL MATCH (p)-[path:HAS*1..7]->(c)
      WHERE (p:Denomination AND c:Oversight)
         OR (p:Oversight AND c:Campus)
         OR (p:Campus AND c:Stream)
         OR (p:Stream AND c:Council)
         OR (p:Council AND c:Governorship)
         OR (p:Governorship AND c:Bacenta)
      WITH p, path ORDER BY size(path), p.id
      RETURN collect(p)[0] AS parent
    }
    RETURN c.id AS id, c.name AS name, labels(c) AS labels, parent.id AS parent_id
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
    runNeo4jQuery<{ id: string; name: string | null; labels: string[]; parent_id: string | null }>(cfg, churchCypher),
    runNeo4jQuery<{ member_id: string; edge_type: EdgeType; church_id: string; church_labels: string[] }>(cfg, edgeCypher),
    runNeo4jQuery<MemberRow>(cfg, memberCypher),
  ])

  const detectLevel = (labels: string[] | undefined): Level | null => {
    if (!Array.isArray(labels)) return null
    for (const lbl of SPINE_LABELS) {
      if (labels.includes(lbl)) return LABEL_TO_LEVEL[lbl]
    }
    return null
  }

  const churches: ChurchRow[] = []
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

  const edges: EdgeRow[] = []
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

  const members: MemberRow[] = rawMembers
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

  return { churches, members, edges, scanned: members.length }
}

async function gql<T>(url: string, token: string, query: string, variables: Record<string, unknown>): Promise<T> {
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
    body: JSON.stringify({ query, variables }),
    signal: AbortSignal.timeout(GRAPH_TIMEOUT_MS),
  })
  if (!res.ok) throw new GraphError(`graph HTTP ${res.status}`)
  const body = await res.json()
  if (body.errors?.length) {
    const msg = String(body.errors[0]?.message ?? 'graph error')
    throw new GraphError(msg, /unauthenticated|forbidden/i.test(msg))
  }
  return body.data as T
}

async function fetchAllPages<T>(fetchPage: (offset: number) => Promise<T[]>): Promise<T[]> {
  const out: T[] = []
  for (let page = 0; page < MAX_PAGES; page += CONCURRENCY) {
    const batch = await Promise.all(
      Array.from({ length: CONCURRENCY }, (_, i) => fetchPage((page + i) * PAGE_SIZE)),
    )
    for (const rows of batch) out.push(...rows)
    if (batch.some((rows) => rows.length < PAGE_SIZE)) return out
  }
  throw new GraphError('pagination did not terminate')
}

async function pullSnapshotFromGraphql(url: string, token: string) {
  const churches: ChurchRow[] = []
  const edges: EdgeRow[] = []
  const deputyIds = new Set<string>()

  for (const lvl of LEVELS) {
    const parentSel = lvl.parent ? `${lvl.parent} { id }` : ''
    const query = `
      query TreeSync_${lvl.level}($limit: Int!, $offset: Int!) {
        ${lvl.root}(limit: $limit, offset: $offset, sort: [{ id: ASC }]) { id name ${parentSel} ${lvl.extra ?? ''} }
      }`
    const rows = await fetchAllPages(async (offset) =>
      (await gql<Record<string, any[]>>(url, token, query, { limit: PAGE_SIZE, offset }))[lvl.root] ?? [])
    for (const r of rows) {
      if (!r?.id) continue
      churches.push({
        id: r.id,
        level: lvl.level,
        name: r.name ?? null,
        parent_id: lvl.parent ? (r[lvl.parent]?.id ?? null) : null,
        labels: Array.isArray(r.labels) ? r.labels : [],
      })
      if (r.deputyLeader?.id) {
        edges.push({ member_id: r.deputyLeader.id, church_id: r.id, level: 'bacenta', edge_type: 'DEPUTY_LEADS' })
        deputyIds.add(r.deputyLeader.id)
      }
    }
  }

  const rawMembers = await fetchAllPages(async (offset) =>
    (await gql<{ members: any[] }>(url, token, MEMBERS_PAGE_QUERY, { limit: PAGE_SIZE, offset })).members ?? [])

  const members: MemberRow[] = []
  let scanned = 0
  for (const m of rawMembers) {
    if (!m?.id) continue
    scanned++
    let servant = deputyIds.has(m.id)
    for (const e of MEMBER_EDGES) {
      for (const ref of Array.isArray(m[e.field]) ? m[e.field] : []) {
        if (!ref?.id) continue
        edges.push({ member_id: m.id, church_id: ref.id, level: e.level, edge_type: e.type })
        servant = true
      }
    }
    if (!servant) continue
    members.push({
      id: m.id,
      email: typeof m.email === 'string' ? m.email : null,
      title: (Array.isArray(m.title) ? m.title[0]?.name : m.title?.name) ?? null,
      first_name: m.firstName ?? null,
      last_name: m.lastName ?? null,
      phone: m.phoneNumber || m.whatsappNumber || null,
      picture_url: m.pictureUrl ?? null,
    })
  }
  return { churches, members, edges, scanned }
}

async function verifyCallerJwt(token: string, supabaseUrl: string, graphUrl?: string): Promise<boolean> {
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (anonKey) {
    const resp = await fetch(`${supabaseUrl}/functions/v1/flc-token-exchange`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: anonKey, Authorization: `Bearer ${anonKey}` },
      body: JSON.stringify({ token }),
      signal: AbortSignal.timeout(6000),
    }).catch(() => null)
    if (resp?.ok) {
      const body = await resp.json().catch(() => null)
      if (body?.access_token) return true
    }
  }
  if (graphUrl) {
    const ok = await gql<{ members: any[] }>(graphUrl, token, 'query Verify { members(limit: 1) { id } }', {})
      .then(() => true)
      .catch(() => false)
    if (ok) return true
  }
  return false
}

async function resolveCaller(
  req: Request,
  supabaseUrl: string,
  neo4jCfg: Neo4jConfig | null,
  graphUrl?: string,
): Promise<{ token: string | null; by: string } | Response> {
  let body: any = null
  try { body = await req.json() } catch { /* empty */ }
  const token = typeof body?.token === 'string' ? body.token : null

  const syncKey = Deno.env.get('TREE_SYNC_KEY')
  const service = Deno.env.get('FLC_SERVICE_TOKEN')
  const authHeader = req.headers.get('authorization') ?? ''
  const bearer = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : ''
  const headerSyncKey = req.headers.get('x-tree-sync-key') ?? ''

  if (!token && syncKey && (headerSyncKey === syncKey || bearer === syncKey) && (neo4jCfg || service)) {
    return { token: service ?? null, by: 'cron:key' }
  }
  // Scheduled calls must prove possession of TREE_SYNC_KEY. Without this
  // guard, verify_jwt=false would let anyone trigger a privileged full-tree
  // snapshot simply by POSTing to the public function URL.
  if (!token) return json({ ok: false, reason: syncKey ? 'token_required' : 'schedule_key_not_configured' }, 401, req)

  let payload: Record<string, unknown> = {}
  try {
    const part = token.split('.')[1]
    const b64 = part.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(part.length / 4) * 4, '=')
    payload = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))))
  } catch { /* malformed — handled below */ }
  const id = String(payload.userId ?? payload.sub ?? '')
  const email = typeof payload.email === 'string' ? payload.email.toLowerCase().trim() : ''
  if (!id && !email) return json({ ok: false, reason: 'malformed_token' }, 400, req)

  if (neo4jCfg) {
    const tokenOk = await verifyCallerJwt(token, supabaseUrl, graphUrl)
    if (!tokenOk) return json({ ok: false, reason: 'invalid_token' }, 401, req)
    try {
      const rows = await runNeo4jQuery<{ id: string; reach: number }>(
        neo4jCfg,
        `
        MATCH (m:Member)
        WHERE NOT (m:Inactive OR m:Archived)
          AND (($id <> '' AND m.id = $id) OR ($email <> '' AND toLower(coalesce(m.email, '')) = $email))
        RETURN m.id AS id,
               size([(m)-[:LEADS|IS_ADMIN_FOR]->(d:Denomination) | d]) AS reach
        ORDER BY CASE WHEN m.id = $id THEN 0 ELSE 1 END
        LIMIT 1
        `,
        { id, email },
      )
      const me = rows[0]
      if (!me || Number(me.reach ?? 0) === 0) {
        return json({ ok: false, reason: 'denomination_role_required' }, 403, req)
      }
      return { token, by: `member:${me.id}` }
    } catch {
      return json({ ok: false, reason: 'graph_unavailable' }, 503, req)
    }
  }

  if (!graphUrl) return json({ ok: false, reason: 'not_configured' }, 503, req)
  try {
    const data = await gql<{ byId: any[]; byEmail: any[] }>(graphUrl, token, CALLER_QUERY, { id, email })
    const me = data.byId?.[0] ?? data.byEmail?.[0]
    const reach = (me?.leadsDenomination?.length ?? 0) + (me?.isAdminForDenomination?.length ?? 0)
    if (!me || reach === 0) return json({ ok: false, reason: 'denomination_role_required' }, 403, req)
    return { token, by: `member:${me.id}` }
  } catch (err) {
    if (err instanceof GraphError && err.authRejected) return json({ ok: false, reason: 'invalid_token' }, 401, req)
    return json({ ok: false, reason: 'graph_unavailable' }, 503, req)
  }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders(req) })
  if (req.method !== 'POST') return json({ ok: false, reason: 'method_not_allowed' }, 405, req)

  const neo4jCfg = getNeo4jConfig()
  const graphUrl = Deno.env.get('FLC_GRAPHQL_URL')
  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if ((!neo4jCfg && !graphUrl) || !supabaseUrl || !serviceKey) {
    return json({ ok: false, reason: 'not_configured' }, 503, req)
  }

  const started = performance.now()
  const who = await resolveCaller(req, supabaseUrl, neo4jCfg, graphUrl)
  if (who instanceof Response) return who

  let snapshot
  const source = neo4jCfg ? 'neo4j' : 'graphql'
  try {
    if (neo4jCfg) {
      snapshot = await pullSnapshotFromNeo4j(neo4jCfg)
    } else if (graphUrl && who.token) {
      snapshot = await pullSnapshotFromGraphql(graphUrl, who.token)
    } else {
      return json({ ok: false, reason: 'not_configured' }, 503, req)
    }
  } catch (err) {
    console.error('[flc-tree-sync] pull failed:', err instanceof Error ? err.message : err)
    const authRejected = err instanceof GraphError && err.authRejected
    return json({
      ok: false,
      source,
      reason: authRejected ? 'invalid_token' : 'graph_pull_failed',
      detail: err instanceof Error ? err.message : String(err),
    }, authRejected ? 401 : 502, req)
  }
  const pulledMs = Math.round(performance.now() - started)

  const res = await fetch(`${supabaseUrl}/rest/v1/rpc/apply_graph_snapshot`, {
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
      p_triggered_by: who.by,
    }),
  })
  const applied = await res.json().catch(() => null)

  let profiles: unknown = null
  if (res.ok && applied?.ok) {
    const pr = await fetch(`${supabaseUrl}/rest/v1/rpc/refresh_member_profiles_from_graph`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: serviceKey, Authorization: `Bearer ${serviceKey}` },
      body: '{}',
    })
    profiles = await pr.json().catch(() => ({ ok: false, reason: `http_${pr.status}` }))
  }

  const summary = {
    ...(applied && typeof applied === 'object' ? applied : { ok: false, reason: 'apply_failed' }),
    source,
    profiles,
    scanned_members: snapshot.scanned,
    pull_ms: pulledMs,
    total_ms: Math.round(performance.now() - started),
  }
  console.log(JSON.stringify({ fn: 'flc-tree-sync', by: who.by, ...summary }))
  return json(summary, res.ok && applied?.ok ? 200 : res.ok ? 409 : 500, req)
})
