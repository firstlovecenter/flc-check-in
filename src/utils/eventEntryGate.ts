// Where should this viewer land when they open an event?
//
// The answer used to be derived from viewerOversightLevelIndex(): the MAXIMUM
// church level across every role the user held, anywhere in the graph. That
// made a Bacenta leader who also held a stream admin edge "management" for
// every event at or below stream — including bacenta events they were
// personally supposed to check in to. They got a dashboard instead of a
// scanner, and no way to tell the app it was wrong.
//
// Now the question is local: wearing THIS hat, am I here to be counted or to
// supervise? Capability comes from capsFor() (a pure function), containment
// from the server (migration 036), and routing falls out of both.

import type { AppUser } from '../types/app'
import { SCOPE_LEVELS } from '../types/app'
import type { RoleScope } from './roleScopes'
import { capsFor, routeForCaps, type ScopeRelation, type ViewerCaps } from './eventCaps'
import { getChurchAncestorIds, getEventEntryState, getEventScopes } from './supabaseCheckins'

export type { EventEntryRoute } from './eventCaps'

export interface EventEntryState {
  found: boolean
  eventStatus: string | null
  scopeLevel: string | null
  scopeChurchId: string | null
  scopeChurchName: string | null
  allowedRoles: string[]
  checkinOpen: boolean
  snapshotMemberId: string | null
  inSnapshot: boolean
  roleEligible: boolean
  eligibleForCheckin: boolean
  alreadyCheckedIn: boolean
  /** Where the requested hat sits relative to this event (migration 036). */
  scopeRelation: ScopeRelation
  /** False when containment could not be proven from the hierarchy cache. */
  scopeRelationVerified: boolean
}

const VALID_RELATIONS: ScopeRelation[] = ['exact', 'ancestor', 'descendant', 'unrelated']

function normalizeRelation(raw: any): ScopeRelation {
  return VALID_RELATIONS.includes(raw) ? raw : 'unrelated'
}

export function normalizeEventEntryState(raw: any): EventEntryState {
  return {
    found: !!raw?.found,
    eventStatus: raw?.event_status ?? null,
    scopeLevel: raw?.scope_level ?? null,
    scopeChurchId: raw?.scope_church_id ?? null,
    scopeChurchName: raw?.scope_church_name ?? null,
    allowedRoles: Array.isArray(raw?.allowed_roles) ? raw.allowed_roles : [],
    checkinOpen: !!raw?.checkin_open,
    snapshotMemberId: raw?.snapshot_member_id ?? null,
    inSnapshot: !!raw?.in_snapshot,
    roleEligible: !!raw?.role_eligible,
    eligibleForCheckin: !!raw?.eligible_for_checkin,
    alreadyCheckedIn: !!raw?.already_checked_in,
    scopeRelation: normalizeRelation(raw?.scope_relation),
    // Absent on responses from a pre-036 database: treat as proven so an older
    // backend behaves exactly as before rather than silently demoting admins.
    scopeRelationVerified: raw?.scope_relation_verified !== false,
  }
}

/** Capabilities for a viewer wearing `hat` on the event described by `entry`. */
export function capsForEntry(
  user: AppUser,
  hat: RoleScope | null,
  entry: EventEntryState,
): ViewerCaps {
  return capsFor({
    hat,
    event: {
      scope_level: entry.scopeLevel ?? '',
      scope_church_id: entry.scopeChurchId ?? '',
      scope_church_name: entry.scopeChurchName ?? undefined,
    },
    relation: entry.scopeRelation,
    relationVerified: entry.scopeRelationVerified,
    eligibleForCheckin: entry.eligibleForCheckin,
    isSuperAdmin: !!user.isSuperAdmin,
    isSuperViewer: !!user.isSuperViewer,
  })
}

export interface EventEntryRouteOptions {
  /**
   * ScopeBreakdown drills into `/events/:id?scopeLevel=&scopeChurchId=`.
   * That is an explicit dashboard view — never redirect those to check-in.
   */
  hasScopeDrilldown?: boolean
}

export function resolveEventEntryRoute(
  user: AppUser,
  hat: RoleScope | null,
  entry: EventEntryState,
  opts: EventEntryRouteOptions = {},
) {
  if (!entry.found) return 'dashboard' as const
  return routeForCaps({
    caps: capsForEntry(user, hat, entry),
    eventStatus: entry.eventStatus,
    checkinOpen: entry.checkinOpen,
    alreadyCheckedIn: entry.alreadyCheckedIn,
    hasScopeDrilldown: opts.hasScopeDrilldown,
  })
}

export function candidateMemberIds(user: AppUser): string[] {
  return [
    user.graphMemberId,
    user.userId,
  ].filter((id, idx, arr): id is string =>
    typeof id === 'string' && id.length > 0 && arr.indexOf(id) === idx,
  )
}

export async function loadEventEntryState(
  eventId: string,
  user: AppUser,
  hat?: RoleScope | null,
): Promise<EventEntryState> {
  const data = await getEventEntryState({
    eventId,
    memberIds: candidateMemberIds(user),
    email: user.email,
    hatLevel: hat?.level ?? null,
    hatId: hat?.id ?? null,
  })
  return normalizeEventEntryState(data)
}

/** One of the viewer's roles, and what the server says about it on one event. */
export interface EventRole {
  hat: RoleScope | null
  entry: EventEntryState
  /** The role's church is proven to sit inside one of the event's churches.
   *  Only looked up when it could change the choice. */
  inside?: boolean
}

/**
 * The role a viewer acts under on one event unless they pick another there.
 *
 * Seeing the whole event comes first, so someone who leads a bacenta and also
 * oversees the stream always gets the full report. Between roles that see the
 * same amount: one that can manage the event, then the highest church, then
 * admin before leader.
 *
 * `inside` matters because the server calls every role 'descendant' for a
 * person who is on the roster themselves. Without it, a council role in another
 * stream would outrank their bacenta here and show an empty report.
 *
 * Special groups have no place in the church tree, so every role sees the same
 * thing and the role in focus is kept.
 */
export function pickEventRole<T extends EventRole>(
  user: AppUser,
  options: T[],
  focusedKey?: string | null,
): T | undefined {
  const current = options.find((o) => o.hat && o.hat.key === focusedKey) ?? options[0]
  if (!current || current.entry.scopeLevel === 'special_group') return current

  const rank = (o: T): number[] | null => {
    const caps = capsForEntry(user, o.hat, o.entry)
    if (!caps.canView || !o.hat) return null
    return [
      Number(caps.canViewFullEvent),
      Number(caps.canManage),
      Number(o.entry.scopeRelationVerified),
      Number(!!o.inside),
      SCOPE_LEVELS.indexOf(o.hat.level),
      Number(o.hat.source === 'admin'),
    ]
  }

  let best = current
  let bestRank = rank(current)
  for (const option of options) {
    const r = rank(option)
    if (!r) continue
    const diff = bestRank ? r.map((v, i) => v - bestRank![i]).find((d) => d !== 0) ?? 0 : 1
    if (diff > 0) { best = option; bestRank = r }
  }
  return best
}

/** Resolves the role for an event: the one picked on that event, else the best. */
export async function loadEventRole(
  eventId: string,
  user: AppUser,
  roles: { hats: RoleScope[]; focusedHat: RoleScope | null; chosenKey?: string | null },
): Promise<EventRole> {
  const { hats, focusedHat, chosenKey } = roles
  const chosen = hats.find((h) => h.key === chosenKey)
  const only = chosen ?? (hats.length === 1 ? hats[0] : null)
  if (only || !hats.length || user.isSuperAdmin || user.isSuperViewer) {
    const hat = only ?? focusedHat ?? hats[hats.length - 1] ?? null
    return { hat, entry: await loadEventEntryState(eventId, user, hat) }
  }

  // Leading and administering the same church is one question to the server.
  const byChurch = new Map<string, Promise<EventEntryState>>()
  const options = await Promise.all(hats.map(async (hat): Promise<EventRole> => {
    const church = `${hat.level}:${hat.id}`
    if (!byChurch.has(church)) byChurch.set(church, loadEventEntryState(eventId, user, hat))
    return { hat, entry: await byChurch.get(church)! }
  }))

  const seesAll = options.some((o) => capsForEntry(user, o.hat, o.entry).canViewFullEvent)
  const partial = options.filter((o) => o.entry.scopeRelation === 'descendant')
  if (!seesAll && partial.length > 1) await markInside(eventId, partial)

  return pickEventRole(user, options, focusedHat?.key)!
}

/** Best effort: without an answer the highest role still wins. */
async function markInside(eventId: string, options: EventRole[]) {
  try {
    const scopes = await getEventScopes(eventId)
    const eventChurches = new Set([options[0].entry.scopeChurchId, ...scopes.map((s) => s.id)])
    await Promise.all(options.map(async (o) => {
      const above = await getChurchAncestorIds(o.hat!.level, o.hat!.id)
      o.inside = above.some((id) => eventChurches.has(id))
    }))
  } catch { /* see above */ }
}
