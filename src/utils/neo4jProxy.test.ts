import { describe, it, expect, vi } from 'vitest'
import {
  createNeo4jHandler,
  isAllowedLevel,
  mapNeo4jQueryV2Rows,
  normalizeNeo4jHttpUrl,
  resetTreeSyncCooldown,
} from '../../api/neo4j-members.js'
import { createTreeSyncCronHandler } from '../../api/cron/sync-neo4j-tree.js'

function mockRes() {
  const headers: Record<string, string> = {}
  const res = {
    statusCode: 200,
    body: null as any,
    setHeader(k: string, v: string) {
      headers[k.toLowerCase()] = v
    },
    status(code: number) {
      res.statusCode = code
      return res
    },
    json(data: any) {
      res.body = data
      return res
    },
    end() {
      return res
    },
    headers,
  }
  return res
}

describe('neo4j-members proxy', () => {
  it('normalizes neo4j+s, bolt+s, and explicit HTTP URLs to Query API v2 endpoints', () => {
    expect(normalizeNeo4jHttpUrl('neo4j+s://abc123.databases.neo4j.io:7687', 'neo4j'))
      .toBe('https://abc123.databases.neo4j.io/db/neo4j/query/v2')
    expect(normalizeNeo4jHttpUrl('bolt+s://db.example.com:7687', 'flc'))
      .toBe('https://db.example.com:7473/db/flc/query/v2')
    expect(normalizeNeo4jHttpUrl('neo4j://localhost:7687', 'neo4j'))
      .toBe('http://localhost:7474/db/neo4j/query/v2')
    expect(normalizeNeo4jHttpUrl('bolt+s://db.example.com:7687', 'neo4j', 'https://custom.example.com:8443'))
      .toBe('https://custom.example.com:8443/db/neo4j/query/v2')
    expect(normalizeNeo4jHttpUrl('')).toBeNull()
  })

  it('validates church levels strictly against the allowlist', () => {
    expect(isAllowedLevel('stream')).toBe(true)
    expect(isAllowedLevel('bacenta')).toBe(true)
    expect(isAllowedLevel('special_group')).toBe(false)
    expect(isAllowedLevel('Bacenta) MATCH (n) DELETE n //')).toBe(false)
  })

  it('maps Neo4j HTTP Query API v2 fields/values rows', () => {
    const rows = mapNeo4jQueryV2Rows({
      data: {
        fields: ['id', 'name', 'level'],
        values: [['c1', 'Colossians', 'stream']],
      },
    })
    expect(rows).toEqual([{ id: 'c1', name: 'Colossians', level: 'stream' }])
  })

  it('returns 501 { configured: false } when NEO4J_* env vars are absent', async () => {
    const handler = createNeo4jHandler({ env: {} })
    const res = mockRes()
    await handler({ method: 'POST', headers: {}, body: { action: 'searchChurches' } }, res)
    expect(res.statusCode).toBe(501)
    expect(res.body).toEqual({ configured: false, error: 'Neo4j proxy is not configured' })
  })

  it('returns 401 when Authorization Bearer token is missing', async () => {
    const handler = createNeo4jHandler({
      env: {
        NEO4J_URI: 'neo4j+s://example.databases.neo4j.io',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        VITE_MEMBER_GRAPHQL_URL: 'https://api.example.com/graphql',
      },
    })
    const res = mockRes()
    await handler({ method: 'POST', headers: {}, body: { action: 'searchChurches' } }, res)
    expect(res.statusCode).toBe(401)
  })

  it('executes read-only parameterized Cypher when token verifies via GraphQL or Supabase exchange', async () => {
    const fetchMock = vi.fn()
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ data: { members: [{ id: 'm1' }] } }),
      })
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['id', 'name', 'level'],
            values: [['s1', 'Colossians', 'stream']],
          },
        }),
      })

    const handler = createNeo4jHandler({
      env: {
        NEO4J_URI: 'neo4j+s://example.databases.neo4j.io',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        VITE_MEMBER_GRAPHQL_URL: 'https://api.example.com/graphql',
      },
      fetchImpl: fetchMock as any,
    })

    const res = mockRes()
    await handler(
      {
        method: 'POST',
        headers: { authorization: 'Bearer valid-jwt-token' },
        body: { action: 'searchChurches', params: { query: 'colo', limit: 5 } },
      },
      res,
    )

    expect(res.statusCode).toBe(200)
    expect(res.body).toEqual({ churches: [{ id: 's1', name: 'Colossians', level: 'stream' }] })
    expect(fetchMock).toHaveBeenCalledTimes(2)
    const cypherBody = JSON.parse(fetchMock.mock.calls[1][1].body)
    expect(cypherBody.accessMode).toBe('READ')
  })

  it('verifies token via flc-token-exchange and resolves getChurchAncestors in one Cypher query', async () => {
    const fetchMock = vi.fn()
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ access_token: 'minted-sb-token', expires_at: 9999999999 }),
      })
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['chain'],
            values: [[
              [
                { id: 'd1', name: 'FLC', labels: ['Denomination'] },
                { id: 's1', name: 'Colossians', labels: ['Stream'] },
              ],
            ]],
          },
        }),
      })

    const handler = createNeo4jHandler({
      env: {
        NEO4J_URI: 'neo4j+s://db.example.com:7687',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        VITE_SUPABASE_URL: 'https://proj.supabase.co',
        VITE_SUPABASE_PUBLISHABLE_KEY: 'sb-key',
      },
      fetchImpl: fetchMock as any,
    })

    const res = mockRes()
    await handler(
      {
        method: 'POST',
        headers: { authorization: 'Bearer exchange-only-token' },
        body: { action: 'getChurchAncestors', params: { level: 'stream', id: 's1' } },
      },
      res,
    )

    expect(res.statusCode).toBe(200)
    expect(res.body).toEqual({
      ancestors: [
        { level: 'denomination', id: 'd1', name: 'FLC' },
        { level: 'stream', id: 's1', name: 'Colossians' },
      ],
    })
    expect(fetchMock.mock.calls[1][0]).toBe('https://db.example.com:7473/db/neo4j/query/v2')
  })

  it('rejects unauthorized requests and syncs full Neo4j tree autonomously when cron secret matches', async () => {
    const unauthHandler = createTreeSyncCronHandler({
      env: {
        CRON_SECRET: 'cron-secret-123',
        NEO4J_URI: 'neo4j+s://db.example.com:7687',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        SUPABASE_URL: 'https://proj.supabase.co',
        SUPABASE_SERVICE_ROLE_KEY: 'srv-key',
      },
    })
    const unauthRes = mockRes()
    await unauthHandler({ method: 'GET', headers: {} }, unauthRes)
    expect(unauthRes.statusCode).toBe(401)

    const fetchMock = vi.fn()
      // 1. Church tree query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['id', 'name', 'labels', 'parent_id'],
            values: [['d1', 'FLC', ['Denomination'], null], ['b1', 'Grace', ['Bacenta'], 'g1']],
          },
        }),
      })
      // 2. Servant edges query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['member_id', 'edge_type', 'church_id', 'church_labels'],
            values: [['m1', 'LEADS', 'b1', ['Bacenta']]],
          },
        }),
      })
      // 3. Members query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['id', 'email', 'title', 'first_name', 'last_name', 'phone', 'picture_url'],
            values: [['m1', 'm1@example.com', 'Pastor', 'Sam', 'Doe', '123', null]],
          },
        }),
      })
      // 4. apply_graph_snapshot RPC
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ ok: true, churches: 2, members: 1, edges: 1 }),
      })
      // 5. refresh_member_profiles_from_graph RPC
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ ok: true, upserted: 1 }),
      })

    const handler = createTreeSyncCronHandler({
      env: {
        CRON_SECRET: 'cron-secret-123',
        NEO4J_URI: 'neo4j+s://db.example.com:7687',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        SUPABASE_URL: 'https://proj.supabase.co',
        SUPABASE_SERVICE_ROLE_KEY: 'srv-key',
      },
      fetchImpl: fetchMock as any,
    })

    const res = mockRes()
    await handler(
      { method: 'GET', headers: { authorization: 'Bearer cron-secret-123' } },
      res,
    )

    expect(res.statusCode).toBe(200)
    expect(res.body.ok).toBe(true)
    expect(res.body.source).toBe('neo4j')
    expect(res.body.churches).toBe(2)
    expect(res.body.members).toBe(1)
    expect(res.body.edges).toBe(1)
    expect(fetchMock).toHaveBeenCalledTimes(5)

    for (let i = 0; i < 3; i++) {
      expect(fetchMock.mock.calls[i][0]).toBe('https://db.example.com:7473/db/neo4j/query/v2')
      expect(JSON.parse(fetchMock.mock.calls[i][1].body).accessMode).toBe('READ')
    }
    const applyBody = JSON.parse(fetchMock.mock.calls[3][1].body)
    expect(applyBody.p_triggered_by).toBe('cron:neo4j')
  })

  it('handles syncTreeNow instantaneously on event creation and skips duplicate runs within 60s cooldown', async () => {
    resetTreeSyncCooldown()
    const fetchMock = vi.fn()
      // 1. Auth token verify via GraphQL
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ data: { members: [{ id: 'm1' }] } }),
      })
      // 2. Church tree query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['id', 'name', 'labels', 'parent_id'],
            values: [['d1', 'FLC', ['Denomination'], null]],
          },
        }),
      })
      // 3. Servant edges query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['member_id', 'edge_type', 'church_id', 'church_labels'],
            values: [['m1', 'LEADS', 'd1', ['Denomination']]],
          },
        }),
      })
      // 4. Members query
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          data: {
            fields: ['id', 'email', 'title', 'first_name', 'last_name', 'phone', 'picture_url'],
            values: [['m1', 'm1@example.com', 'Bishop', 'Sam', 'Doe', '123', null]],
          },
        }),
      })
      // 5. apply_graph_snapshot RPC
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ ok: true, churches: 1, members: 1, edges: 1 }),
      })
      // 6. refresh_member_profiles_from_graph RPC
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({ ok: true, upserted: 1 }),
      })

    const handler = createNeo4jHandler({
      env: {
        NEO4J_URI: 'neo4j+s://db.example.com:7687',
        NEO4J_USER: 'neo4j',
        NEO4J_PASSWORD: 'secret',
        VITE_MEMBER_GRAPHQL_URL: 'https://api.example.com/graphql',
        SUPABASE_URL: 'https://proj.supabase.co',
        SUPABASE_SERVICE_ROLE_KEY: 'srv-key',
      },
      fetchImpl: fetchMock as any,
    })

    const res1 = mockRes()
    await handler(
      {
        method: 'POST',
        headers: { authorization: 'Bearer valid-sync-jwt-token' },
        body: { action: 'syncTreeNow', params: { reason: 'event_snapshot' } },
      },
      res1,
    )
    expect(res1.statusCode).toBe(200)
    expect(res1.body.ok).toBe(true)
    expect(res1.body.source).toBe('neo4j')
    const applyBody = JSON.parse(fetchMock.mock.calls[4][1].body)
    expect(applyBody.p_triggered_by).toBe('event:neo4j')
    expect(fetchMock).toHaveBeenCalledTimes(6)

    // Second immediate call hits cooldown with zero extra Neo4j or Supabase RPC calls
    const res2 = mockRes()
    await handler(
      {
        method: 'POST',
        headers: { authorization: 'Bearer valid-sync-jwt-token' },
        body: { action: 'syncTreeNow', params: { reason: 'event_snapshot' } },
      },
      res2,
    )
    expect(res2.statusCode).toBe(200)
    expect(res2.body.ok).toBe(true)
    expect(res2.body.skipped).toBe('cooldown')
    expect(fetchMock).toHaveBeenCalledTimes(6)
  })
})
