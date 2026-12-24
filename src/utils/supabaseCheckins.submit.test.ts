import { beforeEach, describe, expect, it, vi } from 'vitest'

const rpcMock = vi.fn()

const insertMock = vi.fn()
const renewMock = vi.fn()

vi.mock('./supabase', () => ({
  supabase: {
    rpc: (...args: unknown[]) => rpcMock(...args),
    from: () => ({ insert: (row: unknown) => ({ select: () => ({ single: () => insertMock(row) }) }) }),
  },
}))
vi.mock('./supabaseTokenExchange', () => ({ renewSupabaseIdentity: () => renewMock() }))
vi.mock('./membersApi', () => ({
  childScopeLevel: () => null,
  getChildChurches: async () => [],
  getChurchAncestors: async () => [],
}))

import { getEventDisplayCodes, submitCheckIn, submitManualCheckIn, upsertMemberProfile } from './supabaseCheckins'

const input = {
  eventId: 'evt-1',
  member: { id: 'm-1', name: 'Ama', role: 'bacenta', unitName: 'B1' },
  method: 'PIN',
  lat: 5.6, lng: -0.2,
  fingerprint: 'fp',
  pin: '123456',
}

beforeEach(() => {
  rpcMock.mockReset()
  insertMock.mockReset()
  renewMock.mockReset().mockResolvedValue(null)
  vi.spyOn(Math, 'random').mockReturnValue(0)
})

describe('submitCheckIn', () => {
  it('retries once when the request never got an answer', async () => {
    rpcMock
      .mockResolvedValueOnce({ data: null, error: { message: 'TypeError: Failed to fetch' } })
      .mockResolvedValueOnce({ data: { ok: true, record: { id: 'r1' } }, error: null })

    await expect(submitCheckIn(input)).resolves.toEqual({ ok: true, record: { id: 'r1' } })
    expect(rpcMock).toHaveBeenCalledTimes(2)
    expect(rpcMock.mock.calls[0]).toEqual(rpcMock.mock.calls[1]) // identical, idempotent retry
  })

  it('does not retry a real server answer', async () => {
    rpcMock.mockResolvedValueOnce({ data: null, error: { message: 'permission denied for function submit_checkin' } })

    const result = await submitCheckIn(input)
    expect(result).toMatchObject({ ok: false, reason: 'rpc_error' })
    expect(rpcMock).toHaveBeenCalledTimes(1)
  })

  it('does not retry a rejected check-in (wrong PIN is an answer, not a failure)', async () => {
    rpcMock.mockResolvedValueOnce({ data: { ok: false, reason: 'wrong_pin' }, error: null })

    await expect(submitCheckIn(input)).resolves.toEqual({ ok: false, reason: 'wrong_pin' })
    expect(rpcMock).toHaveBeenCalledTimes(1)
  })

  it('retries when the server is too busy to answer', async () => {
    rpcMock
      .mockResolvedValueOnce({ data: null, status: 504, error: { message: 'Timed out acquiring connection from connection pool.' } })
      .mockResolvedValueOnce({ data: { ok: true }, status: 200, error: null })

    await expect(submitCheckIn(input)).resolves.toEqual({ ok: true })
    expect(rpcMock).toHaveBeenCalledTimes(2)
  })

  it('gives up after two retries', async () => {
    rpcMock.mockResolvedValue({ data: null, error: { message: 'Failed to fetch' } })

    const result = await submitCheckIn(input)
    expect(result).toMatchObject({ ok: false, reason: 'rpc_error' })
    expect(rpcMock).toHaveBeenCalledTimes(3)
  })

  it('renews the identity token and retries once when the server asks who is calling', async () => {
    renewMock.mockResolvedValue('minted')
    rpcMock
      .mockResolvedValueOnce({ data: { ok: false, reason: 'identity_required' }, error: null })
      .mockResolvedValueOnce({ data: { ok: true, record: { id: 'r1' } }, error: null })

    await expect(submitCheckIn(input)).resolves.toMatchObject({ ok: true })
    expect(rpcMock).toHaveBeenCalledTimes(2)
  })

  it('reports identity_required without retrying when no token can be obtained', async () => {
    rpcMock.mockResolvedValueOnce({ data: { ok: false, reason: 'identity_required' }, error: null })

    await expect(submitCheckIn(input)).resolves.toMatchObject({ reason: 'identity_required' })
    expect(rpcMock).toHaveBeenCalledTimes(1)
  })

  it('does not retry an identity mismatch', async () => {
    rpcMock.mockResolvedValueOnce({ data: { ok: false, reason: 'identity_mismatch' }, error: null })

    await expect(submitCheckIn(input)).resolves.toMatchObject({ reason: 'identity_mismatch' })
    expect(renewMock).not.toHaveBeenCalled()
  })
})

describe('submitManualCheckIn', () => {
  const manual = { eventId: 'evt-1', admin: { id: 'adm' }, member: { id: 'm-1' }, lat: 5.6, lng: -0.2 }
  const missingRpc = { data: null, error: { code: 'PGRST202', message: 'Could not find the function' } }

  it('uses the RPC and never writes the table directly when it answers', async () => {
    rpcMock.mockResolvedValueOnce({ data: { ok: true, record: { id: 'r1' } }, error: null })

    await expect(submitManualCheckIn(manual)).resolves.toMatchObject({ ok: true })
    expect(rpcMock.mock.calls[0][0]).toBe('submit_manual_checkin')
    expect(insertMock).not.toHaveBeenCalled()
  })

  it.each(['forbidden', 'admin_outside_fence', 'not_eligible'])('does not bypass a %s rejection', async (reason) => {
    rpcMock.mockResolvedValueOnce({ data: { ok: false, reason }, error: null })

    await expect(submitManualCheckIn(manual)).resolves.toMatchObject({ ok: false, reason })
    expect(insertMock).not.toHaveBeenCalled()
  })

  it('does not fall back on a network failure, which may already have been recorded', async () => {
    rpcMock.mockResolvedValueOnce({ data: null, error: { message: 'Failed to fetch' } })

    await expect(submitManualCheckIn(manual)).resolves.toMatchObject({ ok: false, reason: 'db_error' })
    expect(insertMock).not.toHaveBeenCalled()
  })

  it('falls back to the direct insert before migration 048 is applied', async () => {
    rpcMock.mockResolvedValueOnce(missingRpc)
    insertMock.mockResolvedValueOnce({ data: { id: 'r1' }, error: null })

    await expect(submitManualCheckIn(manual)).resolves.toMatchObject({ ok: true, record: { id: 'r1' } })
  })

  it('reports identity_required once migration 049 has revoked the fallback', async () => {
    rpcMock.mockResolvedValueOnce({ data: { ok: false, reason: 'identity_required' }, error: null })
    insertMock.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'permission denied' } })

    await expect(submitManualCheckIn(manual)).resolves.toEqual({ ok: false, reason: 'identity_required' })
  })
})

describe('getEventDisplayCodes', () => {
  it('derives codes on the device while the server function is missing', async () => {
    rpcMock.mockImplementation(async (name: string) => name === 'get_event_display_secret'
      ? { data: '\\x01', error: null }
      : { data: null, error: { code: 'PGRST202', message: 'not found' } })

    const res = await getEventDisplayCodes('evt-1')
    expect(res).toMatchObject({ ok: true, event: null })
    if (res.ok === true) {
      expect(res.qr[0].value).toMatch(/^evt-1:\d+:[0-9a-f]{64}$/)
      expect(res.pin).toHaveLength(8)
      expect(res.pin[0].value).toMatch(/^\d{6}$/)
    }
  })

  it('passes on a refusal and never asks for the secret', async () => {
    rpcMock.mockResolvedValue({ data: { ok: false, reason: 'forbidden' }, error: null })
    await expect(getEventDisplayCodes('evt-1')).resolves.toEqual({ ok: false, reason: 'forbidden' })
    expect(rpcMock).toHaveBeenCalledTimes(1)
  })
})

describe('upsertMemberProfile', () => {
  it('sends only display fields, never roles or churches', async () => {
    rpcMock.mockResolvedValue({ data: { ok: true }, error: null })
    await upsertMemberProfile({ id: 'm-1', first_name: 'Ama', roles: ['adminDenomination'], stream_id: 's1' })
    expect(rpcMock).toHaveBeenCalledWith('sync_own_profile', {
      p_display: { title: null, first_name: 'Ama', last_name: null, phone: null, picture_url: null },
    })
  })
})
