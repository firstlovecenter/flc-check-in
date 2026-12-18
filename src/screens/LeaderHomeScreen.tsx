import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { format } from 'date-fns'
import Spinner from '../components/Spinner'
import NavDrawer from '../components/NavDrawer'
import LanguageSwitcher from '../components/LanguageSwitcher'
import PullToRefreshIndicator from '../components/PullToRefreshIndicator'
import { PageShell, PageMain } from '../components/layout/PageShell'
import { EmptyState } from '../components/layout/EmptyState'
import { Alert } from '../components/ui/alert'
import { Button } from '../components/ui/button'
import { SectionCard, ActionTile, TrailingBadge, toneForLevel } from '../components/ui/PoimenPrimitives'
import {
  EventCardSkeletonList,
  LiquidHeartButton,
  MagneticButton,
  SkeletonHandoff,
  VelocityTiltCard,
  useFavoriteEvents,
} from '../components/ui/MicroInteractions'
import ChurchScopeSwitcher from '../components/ChurchScopeSwitcher'
import { canCreateMeetings, getCurrentUser, persistChurchContextFromProfileRow, persistChurchContextFromJwt } from '../utils/auth'
import {
  listAllEvents, getMemberProfile, upsertMemberProfile,
  getEvent,
} from '../utils/supabaseCheckins'
import { supabase } from '../utils/supabase'
import { useRefreshSignal } from '../hooks/useRefreshSignal'
import { getUserChurchRefs } from '../utils/userScope'
import { useChurchFocus } from '../contexts/ChurchFocusContext'
import { friendlyErrorMessage } from '../utils/network'
import type { AppUser, CheckinEventRow } from '../types/app'

type Greeting = { line1: string; line2: string }

// 0 = morning (5–12), 1 = midday (12–17), 2 = evening (17–21), 3 = night (21–5)
function getWatch(): number {
  const h = new Date().getHours()
  if (h >= 5 && h < 12) return 0
  if (h >= 12 && h < 17) return 1
  if (h >= 17 && h < 21) return 2
  return 3
}

function asGreetingPool(value: unknown): Greeting[] {
  return Array.isArray(value) ? (value as Greeting[]) : []
}

function buildPool(isAdmin: boolean, t: (key: string, opts?: { returnObjects?: boolean }) => string | object): Greeting[] {
  const timePools = [
    asGreetingPool(t('greetings.morning', { returnObjects: true })),
    asGreetingPool(t('greetings.midday', { returnObjects: true })),
    asGreetingPool(t('greetings.evening', { returnObjects: true })),
    asGreetingPool(t('greetings.night', { returnObjects: true })),
  ]
  const timePool = timePools[getWatch()]
  const rolePool = asGreetingPool(isAdmin
    ? t('greetings.admin', { returnObjects: true })
    : t('greetings.leader', { returnObjects: true }))
  return [...timePool, ...rolePool]
}

function getDailyGreeting(isAdmin: boolean, t: (key: string, opts?: { returnObjects?: boolean }) => string | object): Greeting {
  const pool = buildPool(isAdmin, t)
  if (pool.length === 0) return { line1: t('common.welcome') as string, line2: '' }
  const today = new Date()
  const dateSeed = today.getFullYear() * 10000 + (today.getMonth() + 1) * 100 + today.getDate()
  const idx = (dateSeed * 4 + getWatch()) % pool.length
  return pool[idx]
}

function HomeGreeting({ user }: { user: AppUser | null }) {
  const { t } = useTranslation()
  const isAdmin = !!(user?.isAdmin || user?.isSuperAdmin)
  const { line1, line2 } = getDailyGreeting(isAdmin, t)
  const firstName = user?.firstName || user?.email?.split('@')[0] || ''
  const dateLabel = format(new Date(), 'EEEE, d MMMM').toUpperCase()
  const pictureUrl = typeof window !== 'undefined' ? localStorage.getItem('pictureUrl') : null
  const initials = [user?.firstName?.[0], user?.lastName?.[0]].filter(Boolean).join('').toUpperCase() || '?'

  const [before, after] = line1.split('{{name}}')

  return (
    <div className='relative px-4 pt-4 pb-1 sm:px-6 md:mx-auto md:w-full md:max-w-5xl'>
      <PullToRefreshIndicator />
      <NavDrawer user={user} />

      <div className='rounded-2xl border border-border/80 bg-card p-4 shadow-sm sm:p-5'>
        <div className='flex items-start justify-between gap-3'>
          <div className='flex min-w-0 items-center gap-3.5'>
            <div className='shrink-0 rounded-full border-2 border-primary/35 p-0.5'>
              {pictureUrl ? (
                <img
                  src={pictureUrl}
                  alt={initials}
                  width={48}
                  height={48}
                  decoding='async'
                  className='size-12 rounded-full bg-secondary object-cover'
                />
              ) : (
                <div className='flex size-12 items-center justify-center rounded-full bg-primary/14 text-sm font-bold text-primary'>
                  {initials}
                </div>
              )}
            </div>
            <div className='min-w-0'>
              <p className='m-0 text-[11px] font-semibold uppercase tracking-widest text-muted-foreground'>
                {dateLabel}
              </p>
              <h1 className='m-0 mt-0.5 text-lg font-bold leading-snug tracking-tight text-foreground sm:text-xl'>
                {before}<span className='text-primary'>{firstName}</span>{after}
              </h1>
              {line2 && (
                <p className='m-0 mt-0.5 text-xs text-muted-foreground'>{line2}</p>
              )}
            </div>
          </div>
          <LanguageSwitcher className='shrink-0' />
        </div>

        <div className='mt-3.5 flex flex-wrap items-center justify-between gap-2 border-t border-border/60 pt-3.5'>
          <ChurchScopeSwitcher
            className='min-w-0 flex-1'
            fallback={
              <span className='rounded-full bg-secondary px-3 py-1 text-xs font-semibold text-foreground'>
                {user?.unitName || t('home.noAssignedScope')}
              </span>
            }
          />
          <Link
            to='/events'
            aria-label={t('nav.displayEventQr', 'Display event QR')}
            className='inline-flex h-9 shrink-0 items-center gap-1.5 rounded-full border border-border bg-secondary px-3 text-xs font-semibold text-foreground no-underline transition-colors hover:bg-secondary/80 active:scale-[0.98]'
          >
            <svg viewBox='0 0 24 24' width='15' height='15' fill='currentColor' aria-hidden>
              <path d='M3 3h8v8H3V3zm2 2v4h4V5H5zm8-2h8v8h-8V3zm2 2v4h4V5h-4zM3 13h8v8H3v-8zm2 2v4h4v-4H5zm10 0h2v2h-2v-2zm4-2h2v4h-2v-4zm-4 4h2v4h-2v-4zm4 2h2v2h-2v-2zm-2-4h2v2h-2v-2z' />
            </svg>
            <span>QR</span>
          </Link>
        </div>
      </div>
    </div>
  )
}

type HomeState =
  | { status: 'loading' }
  | { status: 'error'; error: string }
  | { status: 'ok'; events: CheckinEventRow[] }

// Persist the last-rendered events list per user so cold loads paint instantly
// with the previously-seen data while the network revalidates in the background.
// The Supabase listAllEvents() in-memory cache only lives for the page session;
// this layer survives full reloads / tab restores.
const HOME_CACHE_KEY = 'flc:home:events:v1'
const HOME_CACHE_MAX_AGE_MS = 24 * 60 * 60 * 1000  // 24h sanity cap

function readPersistedEvents(userId?: string): CheckinEventRow[] | null {
  if (!userId) return null
  try {
    const raw = localStorage.getItem(`${HOME_CACHE_KEY}:${userId}`)
    if (!raw) return null
    const parsed = JSON.parse(raw) as { ts: number; events: CheckinEventRow[] }
    if (
      typeof parsed?.ts !== 'number' ||
      !Array.isArray(parsed.events) ||
      Date.now() - parsed.ts > HOME_CACHE_MAX_AGE_MS
    ) return null
    const events = parsed.events.filter(isRenderableEvent)
    return events.length ? events : null
  } catch { return null }
}

function writePersistedEvents(userId: string | undefined, events: CheckinEventRow[]) {
  if (!userId) return
  try {
    localStorage.setItem(
      `${HOME_CACHE_KEY}:${userId}`,
      JSON.stringify({ ts: Date.now(), events }),
    )
  } catch { /* quota / disabled storage */ }
}

function focusCacheSuffix(focusedScope: { level?: string; id?: string } | null | undefined) {
  if (!focusedScope?.level || !focusedScope?.id) return 'all'
  return `${focusedScope.level}:${focusedScope.id}`
}

function isRenderableEvent(evt: Partial<CheckinEventRow> | null | undefined): evt is CheckinEventRow {
  return !!(
    evt &&
    typeof evt.id === 'string' &&
    typeof evt.name === 'string' &&
    typeof evt.status === 'string'
  )
}

function formatEventDate(value: string | null | undefined, tbdLabel: string): string {
  const date = new Date(value ?? '')
  if (Number.isNaN(date.getTime())) return tbdLabel
  return format(date, 'd MMM')
}

export default function LeaderHomeScreen() {
  const { t } = useTranslation()
  const user = getCurrentUser()
  const navigate = useNavigate()
  const isAdmin = !!(user?.isAdmin || user?.isSuperAdmin)
  const canCreate = canCreateMeetings(user)
  const { focusedScope, focusedHat, isMultiRole } = useChurchFocus()
  const { isFavorite, toggleFavorite } = useFavoriteEvents()
  const homeCacheKey = `${user?.userId ?? 'anon'}:${focusCacheSuffix(focusedScope)}`
  const [state, setState] = useState<HomeState>(() => {
    const cached = readPersistedEvents(homeCacheKey)
    return cached ? { status: 'ok', events: cached } : { status: 'loading' }
  })
  const [refreshKey, setRefreshKey] = useState(0)

  const triggerRefresh = useCallback(() => setRefreshKey((k) => k + 1), [])
  useRefreshSignal(triggerRefresh)

  // Memoised live/upcoming/past split — re-filtering and re-sorting on every
  // unrelated re-render is wasted work once the list is stable.
  const eventGroups = useMemo(() => {
    if (state.status !== 'ok') return null
    // Status alone can't say "live": every event is ACTIVE from creation, so
    // tomorrow's event showed as live with a "Check in now" button. Live means
    // check-in is actually open — from 1 hour before start (the server's
    // pre-event window in submit_checkin) until the end. PAUSED events inside
    // that window stay under Live so their state is visible.
    const now = Date.now()
    const opensAt = (e: CheckinEventRow) => new Date(e.starts_at).getTime() - 60 * 60 * 1000
    const endsAt = (e: CheckinEventRow) => new Date(e.ends_at).getTime()
    const isPast = (e: CheckinEventRow) => e.status === 'ENDED' || endsAt(e) < now
    const byFavoriteThen = (cmp: (a: CheckinEventRow, b: CheckinEventRow) => number) =>
      (a: CheckinEventRow, b: CheckinEventRow) => {
        const fa = isFavorite(a.id) ? 0 : 1
        const fb = isFavorite(b.id) ? 0 : 1
        if (fa !== fb) return fa - fb
        return cmp(a, b)
      }
    const live     = state.events
      .filter(e => !isPast(e) && opensAt(e) <= now)
      .sort(byFavoriteThen((a, b) => endsAt(a) - endsAt(b)))
    const upcoming = state.events
      .filter(e => !isPast(e) && opensAt(e) > now)
      .sort(byFavoriteThen((a, b) => new Date(a.starts_at).getTime() - new Date(b.starts_at).getTime()))
    const past     = state.events
      .filter(isPast)
      .sort(byFavoriteThen((a, b) => endsAt(b) - endsAt(a)))
    return { live, upcoming, past }
  }, [state, isFavorite])


  // Cleanup legacy storage from the removed v1 Church-in-Focus key.
  useEffect(() => {
    try { localStorage.removeItem('flc:churchInFocus') } catch { /* ignore */ }
  }, [])

  // Re-seed UI state from cache when the focus changes.
  useEffect(() => {
    const cached = readPersistedEvents(homeCacheKey)
    if (cached) setState({ status: 'ok', events: cached })
    else setState({ status: 'loading' })
  }, [homeCacheKey])

  // Warm the chunks for the screens a leader is most likely to open next
  // (check-in form, event dashboard) once the browser is idle, so tapping an
  // event card never waits on a chunk download. Imports resolve to the same
  // modules React.lazy uses in App.tsx, so there's no double-fetch.
  useEffect(() => {
    const idle = window.requestIdleCallback ?? ((cb: () => void) => window.setTimeout(cb, 1500))
    const cancelIdle = window.cancelIdleCallback ?? window.clearTimeout
    const handle = idle(() => {
      import('./CheckInFormScreen').catch(() => {})
      import('./admin/EventDashboardScreen').catch(() => {})
    })
    return () => cancelIdle(handle)
  }, [])

  // Warm the event detail for live events once the list has rendered, so
  // opening one paints from the service worker's cache while it revalidates.
  //
  // This deliberately does NOT prefetch listCheckedIn any more. That call
  // pages through EVERY check-in record for the event, and nothing on the home
  // screen renders records — so the cost was pure waste, scaling as
  // (viewers x attendees) and re-firing on every visibilitychange, i.e. every
  // screen unlock and app switch. On a 1,000-attendee event with 1,000 leaders
  // that is a million rows moved per refresh cycle, which on Supabase's
  // metered egress is a bill as well as a latency problem.
  useEffect(() => {
    if (state.status !== 'ok') return
    const liveIds = state.events.filter((e) => e.status === 'ACTIVE').slice(0, 2).map((e) => e.id)
    if (liveIds.length === 0) return
    const idle = window.requestIdleCallback ?? ((cb: () => void) => window.setTimeout(cb, 2000))
    const cancelIdle = window.cancelIdleCallback ?? window.clearTimeout
    const handle = idle(() => {
      for (const id of liveIds) {
        getEvent(id).catch(() => {})
      }
    })
    return () => cancelIdle(handle)
  }, [state])

  // Re-fetch whenever the tab becomes visible again (user returns from event edit)
  useEffect(() => {
    function onVisible() {
      if (document.visibilityState === 'visible') {
        setRefreshKey((k) => k + 1)
      }
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => document.removeEventListener('visibilitychange', onVisible)
  }, [])

  // Live Realtime updates when events are created, paused, or ended.
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined
    const channel = supabase
      .channel('home:events')
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'checkin_events' },
        () => {
          clearTimeout(timer)
          timer = setTimeout(() => { setRefreshKey((k) => k + 1) }, 1000)
        },
      )
      .subscribe()

    return () => {
      clearTimeout(timer)
      void supabase.removeChannel(channel)
    }
  }, [])

  useEffect(() => {
    let cancelled = false
    ;(async () => {
      // On re-fetch, keep showing current data while loading (don't flash spinner)
      if (state.status === 'ok') {
        // silent refresh — keep old state visible
      } else {
        setState({ status: 'loading' })
      }
      try {
        // Re-read inside the effect so we pick up any context persisted during
        // a previous async step (e.g. a re-login or a profile fetch below).
        let activeUser = getCurrentUser()

        // FAST PATH: persist the JWT churchScopes synchronously so the events
        // query below has SOMETHING to filter on even if member_profiles
        // hasn't been hydrated yet. This alone unblocks ~70% of accounts.
        persistChurchContextFromJwt((activeUser as any).churchScopes)
        activeUser = getCurrentUser()

        // The JWT only embeds the user's own level; events are filtered by
        // every level in the ancestor chain. If we don't yet have IDs for
        // every ancestor level, hydrate them in PARALLEL with the events
        // query — most leaders get a usable filter from the JWT alone, so
        // we don't need to wait for the profile round-trip.
        const LEVEL_ORDER = ['bacenta','governorship','council','stream','campus','oversight','denomination']
        const ownIdx = activeUser?.level ? LEVEL_ORDER.indexOf(activeUser.level) : -1
        const needsAncestors =
          activeUser?.userId &&
          activeUser.level &&
          LEVEL_ORDER
            .slice(ownIdx >= 0 ? ownIdx : 0)
            .some((lvl) => !(activeUser as any)[lvl]?.id)

        // Snapshot the scope set the first events fetch will use, so after
        // hydration we can tell whether anything actually changed and only
        // re-fetch when it did. This avoids the previous "always 4 calls
        // on cold load" behaviour when the JWT already had what we needed.
        const scopeKeyBefore = scopeFingerprint(activeUser)

        // Kick off both the profile-hydration AND the events fetch concurrently.
        const hydrationPromise = needsAncestors
          ? (async () => {
              try {
                const profile = await getMemberProfile(activeUser!.userId)
                if (profile) {
                  persistChurchContextFromProfileRow(profile)
                  return true
                }
                // Profile not in Supabase yet — fall back to graph.
                const { resolveCurrentMember, memberToProfileRow } = await import('../utils/membersApi')
                const member = await resolveCurrentMember(activeUser)
                if (member) {
                  const row = memberToProfileRow(member)
                  persistChurchContextFromProfileRow(row)
                  // Async-write to Supabase so future sessions skip this fallback.
                  upsertMemberProfile({ ...row, id: activeUser!.userId }).catch(() => {})
                  return true
                }
                return false
              } catch { return false }
            })()
          : Promise.resolve(false)

        const events = await listAllEvents(activeUser ?? undefined, { focusedScope: focusedScope ?? undefined })
        if (cancelled) return
        setState({ status: 'ok', events })
        writePersistedEvents(homeCacheKey, events)

        // Re-fetch ONLY when hydration actually widened the scope set.
        if (needsAncestors) {
          hydrationPromise.then(async (hydrated) => {
            if (!hydrated || cancelled) return
            const freshUser = getCurrentUser()
            const scopeKeyAfter = scopeFingerprint(freshUser)
            if (scopeKeyAfter === scopeKeyBefore) return
            try {
              const events2 = await listAllEvents(freshUser ?? undefined, { focusedScope: focusedScope ?? undefined })
              if (cancelled) return
              setState({ status: 'ok', events: events2 })
              writePersistedEvents(homeCacheKey, events2)
            } catch { /* keep the first-paint state */ }
          })
        }
      } catch (err: any) {
        if (!cancelled) setState({ status: 'error', error: friendlyErrorMessage(err) })
      }
    })()
    return () => { cancelled = true }
  }, [refreshKey, focusedScope?.id, focusedScope?.level, homeCacheKey])

  return (
    <PageShell>
      <HomeGreeting user={user} />
      <PageMain className='flex flex-col gap-6 pt-4'>
        {state.status === 'error' && <Alert variant='destructive'>{state.error}</Alert>}

        {state.status !== 'error' && (
          <SkeletonHandoff
            loading={state.status === 'loading'}
            skeleton={<EventCardSkeletonList count={3} />}
          >
            {eventGroups && (() => {
              const { live, upcoming, past } = eventGroups

              const quickActionsCard = (
                <SectionCard
                  title='Quick Actions'
                  tone='brand'
                  icon={<HomeIcon d='M13 10V3L4 14h7v7l9-11h-7z' />}
                >
                  {canCreate && (
                    <ActionTile
                      to='/admin/events/new'
                      title={t('home.createEvent')}
                      subtitle='Launch a new check-in session'
                      tone='brand'
                      icon={<HomeIcon d='M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z' />}
                    />
                  )}
                  <ActionTile
                    to='/app/events'
                    title={t('nav.events', 'Events')}
                    subtitle='Browse all live, upcoming & past events'
                    tone='members'
                    icon={<HomeIcon d='M19 4h-1V2h-2v2H8V2H6v2H5a3 3 0 0 0-3 3v12a3 3 0 0 0 3 3h14a3 3 0 0 0 3-3V7a3 3 0 0 0-3-3zm1 15a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-8h16v8z' />}
                    trailing={<TrailingBadge count={live.length + upcoming.length} tone={live.length > 0 ? 'success' : 'muted'} />}
                  />
                  {isAdmin && (
                    <ActionTile
                      to='/admin/members'
                      title={t('nav.members', 'Members')}
                      subtitle='Search leaders & admins across Neo4j'
                      tone='churches'
                      icon={<HomeIcon d='M12 12c2.7 0 4.8-2.1 4.8-4.8S14.7 2.4 12 2.4 7.2 4.5 7.2 7.2 9.3 12 12 12zm0 2.4c-3.2 0-9.6 1.6-9.6 4.8v2.4h19.2v-2.4c0-3.2-6.4-4.8-9.6-4.8z' />}
                    />
                  )}
                </SectionCard>
              )

              if (live.length === 0 && upcoming.length === 0 && past.length === 0) {
                return (
                  <div className='flex flex-col gap-6'>
                    {quickActionsCard}
                    <EmptyState
                      kind='no-scope'
                      title={focusedHat ? t('home.noEventsFor', { name: focusedHat.name }) : t('home.noEventsTitle')}
                      description={
                        isMultiRole && focusedHat
                          ? t('home.noEventsMultiRole', { role: focusedHat.roleLabel })
                          : isAdmin
                            ? t('home.noEventsAdmin')
                            : t('home.noEventsLeader')
                      }
                      icon={<HomeIcon d='M19 4h-1V2h-2v2H8V2H6v2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6a2 2 0 0 0-2-2zm0 16H5V9h14v11z' />}
                      action={
                        canCreate ? (
                          <Button type='button' onClick={() => navigate('/admin/events/new')}>
                            {t('home.createEvent')}
                          </Button>
                        ) : undefined
                      }
                    />
                  </div>
                )
              }

              return (
                <div className='flex flex-col gap-6'>
                  {live.length > 0 && (
                    <section className='flex flex-col gap-3'>
                      <div className='flex items-center justify-between'>
                        <p className='section-heading m-0 text-success'>{t('home.liveNow')}</p>
                        <TrailingBadge count={live.length} tone='success' />
                      </div>
                      <LiveEventHero
                        evt={live[0]}
                        favorite={isFavorite(live[0].id)}
                        onToggleFavorite={() => toggleFavorite(live[0].id)}
                        onCheckIn={() => navigate(`/checkin/${live[0].id}`)}
                      />
                      {live.length > 1 && (
                        <SectionCard
                          title='More Live Events'
                          tone='success'
                          icon={<HomeIcon d='M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z' />}
                        >
                          {live.slice(1).map((evt) => (
                            <PoimenEventTile
                              key={evt.id}
                              evt={evt}
                              variant='live'
                              favorite={isFavorite(evt.id)}
                              onToggleFavorite={() => toggleFavorite(evt.id)}
                            />
                          ))}
                        </SectionCard>
                      )}
                    </section>
                  )}

                  {quickActionsCard}

                  {upcoming.length > 0 && (
                    <SectionCard
                      title={t('home.upcoming')}
                      tone='maps'
                      icon={<HomeIcon d='M11.99 2C6.47 2 2 6.48 2 12s4.47 10 9.99 10C17.52 22 22 17.52 22 12S17.52 2 11.99 2zM12 20c-4.42 0-8-3.58-8-8s3.58-8 8-8 8 3.58 8 8-3.58 8-8 8zm.5-13H11v6l5.25 3.15.75-1.23-4.5-2.67z' />}
                      right={<TrailingBadge count={upcoming.length} tone='maps' />}
                    >
                      {upcoming.slice(0, 3).map((evt) => (
                        <PoimenEventTile
                          key={evt.id}
                          evt={evt}
                          variant='upcoming'
                          favorite={isFavorite(evt.id)}
                          onToggleFavorite={() => toggleFavorite(evt.id)}
                        />
                      ))}
                    </SectionCard>
                  )}

                  {past.length > 0 && (
                    <SectionCard
                      title={t('home.recent')}
                      tone='muted'
                      icon={<HomeIcon d='M13 3a9 9 0 0 0-9 9H1l4 4 4-4H6a7 7 0 1 1 2.06 4.94l-1.42 1.42A9 9 0 1 0 13 3zm-1 5v5l4.28 2.54.72-1.21-3.5-2.08V8z' />}
                      right={
                        <Link to='/app/events?view=past' className='text-xs font-semibold text-primary no-underline hover:underline'>
                          {t('home.viewPastEvents')}
                        </Link>
                      }
                    >
                      {past.slice(0, 3).map((evt) => (
                        <PoimenEventTile
                          key={evt.id}
                          evt={evt}
                          variant='past'
                          favorite={isFavorite(evt.id)}
                          onToggleFavorite={() => toggleFavorite(evt.id)}
                        />
                      ))}
                    </SectionCard>
                  )}
                </div>
              )
            })()}
          </SkeletonHandoff>
        )}
      </PageMain>
    </PageShell>
  )
}

function HomeIcon({ d }: { d: string }) {
  return (
    <svg viewBox='0 0 24 24' width='18' height='18' fill='currentColor' aria-hidden>
      <path d={d} />
    </svg>
  )
}

function PoimenEventTile({
  evt,
  variant,
  favorite,
  onToggleFavorite,
}: {
  evt: CheckinEventRow
  variant: 'live' | 'upcoming' | 'past'
  favorite: boolean
  onToggleFavorite: () => void
}) {
  const { t } = useTranslation()
  const statusLabel = variant === 'live' ? t('home.statusLive') : variant === 'past' ? t('home.statusEnded') : t('home.statusUpcoming')
  const tone = variant === 'live' ? 'success' : variant === 'past' ? 'muted' : toneForLevel(evt.scope_level)
  return (
    <ActionTile
      to={`/events/${evt.id}`}
      title={evt.name}
      subtitle={`${evt.scope_church_name || ''}${evt.venue_name ? ` · ${evt.venue_name}` : ''} · ${formatEventDate(evt.starts_at, t('home.tbd'))}`}
      tone={tone}
      icon={<HomeIcon d='M19 4h-1V2h-2v2H8V2H6v2H5a3 3 0 0 0-3 3v12a3 3 0 0 0 3 3h14a3 3 0 0 0 3-3V7a3 3 0 0 0-3-3zm1 15a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-8h16v8z' />}
      trailing={(
        <div className='flex items-center gap-1'>
          <LiquidHeartButton
            size='sm'
            active={favorite}
            ariaLabel={`Favorite ${evt.name}`}
            onToggle={onToggleFavorite}
          />
          <TrailingBadge label={statusLabel} tone={tone} />
        </div>
      )}
    />
  )
}

function LiveEventHero({
  evt,
  favorite,
  onToggleFavorite,
  onCheckIn,
}: {
  evt: CheckinEventRow
  favorite: boolean
  onToggleFavorite: () => void
  onCheckIn: () => void
}) {
  const { t } = useTranslation()
  return (
    <VelocityTiltCard>
      <div className='overflow-hidden rounded-2xl border border-success/25 bg-card shadow-sm'>
        <div className='flex items-center justify-between gap-2 border-b border-border px-4 py-2 text-xs font-semibold text-success'>
          <span className='flex items-center gap-2'>
            <span className='size-2 rounded-full bg-success' aria-hidden />
            {t('home.checkInOpen')}
          </span>
          <LiquidHeartButton
            size='sm'
            active={favorite}
            ariaLabel={`Pin ${evt.name}`}
            onToggle={onToggleFavorite}
          />
        </div>
        <div className='p-4 sm:p-5'>
          <h2 className='m-0 text-lg font-semibold tracking-tight text-foreground'>{evt.name}</h2>
          <p className='m-0 mt-1 text-sm text-muted-foreground'>{evt.scope_church_name}{evt.venue_name ? ` · ${evt.venue_name}` : ''}</p>
          <p className='m-0 mt-2 text-xs text-muted-foreground'>{t('home.closes', { date: formatEventDate(evt.ends_at, t('home.tbd')) })}</p>
          <div className='mt-4 flex gap-2'>
            <MagneticButton
              type='button'
              onClick={onCheckIn}
              className='btn-pill btn-primary flex min-h-11 flex-1 items-center justify-center px-4 text-sm font-semibold'
            >
              {t('home.checkInNow')}
            </MagneticButton>
            <Link to={`/events/${evt.id}`} className='btn-pill btn-secondary flex min-h-11 items-center justify-center px-4 text-sm font-semibold no-underline active:scale-[0.98]'>{t('home.details')}</Link>
          </div>
        </div>
      </div>
    </VelocityTiltCard>
  )
}

/** Stable string key for the user's full scope set. Used to detect whether
 *  profile hydration actually widened the scope before triggering a second
 *  events fetch. Order is canonical (SCOPE_LEVELS) inside getUserChurchRefs,
 *  so this is a deterministic fingerprint. */
function scopeFingerprint(user: any): string {
  if (!user) return ''
  return getUserChurchRefs(user).map((r) => `${r.level}:${r.id}`).join('|')
}
