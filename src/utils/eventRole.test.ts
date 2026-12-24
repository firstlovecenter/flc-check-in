// The role used on an event when the viewer holds several.

import { beforeEach, describe, expect, it, vi } from 'vitest'

const server = vi.hoisted(() => ({
  relations: {} as Record<string, string>,
  unproven: [] as string[],
  ancestors: {} as Record<string, string[]>,
  entry: {} as Record<string, unknown>,
  calls: [] as string[],
}))

vi.mock('./supabaseCheckins', () => ({
  getEventEntryState: async ({ hatLevel, hatId }: any) => {
    server.calls.push(`${hatLevel}:${hatId}`)
    return {
      found: true, event_status: 'ACTIVE', scope_level: 'stream', scope_church_id: 's-1',
      checkin_open: true, eligible_for_checkin: true,
      scope_relation: server.relations[hatId] ?? 'unrelated',
      scope_relation_verified: !server.unproven.includes(hatId),
      ...server.entry,
    }
  },
  getEventScopes: async () => [{ level: 'stream', id: 's-1' }],
  getChurchAncestorIds: async (_level: string, id: string) => server.ancestors[id] ?? [],
}))

import { capsForEntry, loadEventRole } from './eventEntryGate'
import type { RoleScope } from './roleScopes'
import type { AppUser } from '../types/app'

const user = { userId: 'u-1', roles: [], isAdmin: false } as unknown as AppUser
const hat = (source: 'leader' | 'admin', level: string, id: string) => ({
  key: `${source}:${level}:${id}`, source, level, id, name: id, roleLabel: '', displayName: '',
}) as RoleScope

const bacenta = hat('leader', 'bacenta', 'b-1')
const pick = (hats: RoleScope[], chosenKey?: string, who = user) =>
  loadEventRole('e-1', who, { hats, focusedHat: hats[0], chosenKey })

beforeEach(() => {
  server.relations = { 'b-1': 'descendant' }
  server.ancestors = { 'b-1': ['s-1', 'c-1', 'b-1'] }
  server.entry = {}
  server.unproven = []
  server.calls = []
})

describe('loadEventRole', () => {
  it('opens the full report for a bacenta leader who also administers the stream', async () => {
    server.relations['s-1'] = 'exact'
    const role = await pick([bacenta, hat('leader', 'stream', 's-1'), hat('admin', 'stream', 's-1')])
    expect(role.hat?.key).toBe('admin:stream:s-1')
    expect(capsForEntry(user, role.hat, role.entry)).toMatchObject({ canViewFullEvent: true, canManage: true, canCheckIn: true })
    // Leader and admin of one church share a single question to the server.
    expect(server.calls).toHaveLength(2)
  })

  it('ignores a higher role that has nothing to do with the event', async () => {
    const role = await pick([bacenta, hat('admin', 'campus', 'x-1')])
    expect(role.hat?.key).toBe(bacenta.key)
  })

  it('does not let a role in another stream win because the person is on the roster', async () => {
    server.relations['c-9'] = 'descendant'
    server.ancestors['c-9'] = ['s-9', 'c-9']
    const role = await pick([bacenta, hat('admin', 'council', 'c-9')])
    expect(role.hat?.key).toBe(bacenta.key)
  })

  it('uses the highest role inside the event when none sees all of it', async () => {
    server.relations['c-1'] = 'descendant'
    server.ancestors['c-1'] = ['s-1', 'c-1']
    const role = await pick([bacenta, hat('leader', 'council', 'c-1')])
    expect(role.hat?.key).toBe('leader:council:c-1')
  })

  it('takes the higher of two full-event roles, unless its place is unproven', async () => {
    server.relations['s-1'] = 'exact'
    server.relations['o-1'] = 'ancestor'
    const hats = [hat('leader', 'stream', 's-1'), hat('leader', 'oversight', 'o-1')]
    expect((await pick(hats)).hat?.key).toBe('leader:oversight:o-1')
    server.unproven = ['o-1']
    expect((await pick(hats)).hat?.key).toBe('leader:stream:s-1')
  })

  it('keeps the role picked on the event, and falls back once it is no longer held', async () => {
    server.relations['s-1'] = 'exact'
    const hats = [bacenta, hat('admin', 'stream', 's-1')]
    expect((await pick(hats, bacenta.key)).hat?.key).toBe(bacenta.key)
    expect((await pick(hats, 'leader:council:gone')).hat?.key).toBe('admin:stream:s-1')
  })

  it('keeps the role in focus for special groups', async () => {
    server.entry = { scope_level: 'special_group', scope_relation: 'exact' }
    const role = await pick([bacenta, hat('admin', 'stream', 's-1')])
    expect(role.hat?.key).toBe(bacenta.key)
  })

  it('asks once for a superadmin, whose access does not depend on a role', async () => {
    await pick([bacenta, hat('admin', 'stream', 's-1')], undefined, { ...user, isSuperAdmin: true } as AppUser)
    expect(server.calls).toHaveLength(1)
  })
})
