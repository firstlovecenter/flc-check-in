import { useEffect, useMemo, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import ScreenHeader from '../ScreenHeader'
import { format, formatDistanceToNowStrict } from 'date-fns'
import {
  listAllEvents,
  listEventsAttendedByMember,
} from '../../utils/supabaseCheckins'
import { getCurrentUser } from '../../utils/auth'
import { useRefreshSignal } from '../../hooks/useRefreshSignal'
import { useChurchFocus } from '../../contexts/ChurchFocusContext'
import { PageShell, PageMain } from '../layout/PageShell'
import { CenterCard } from '../layout/CenterCard'
import { Badge } from '../ui/badge'
import { SectionCard, TrailingBadge } from '../ui/PoimenPrimitives'
import {
  EventCardSkeletonList,
  LiquidHeartButton,
  MagneticButton,
  SearchExpandField,
  SkeletonHandoff,
  VelocityTiltCard,
  useFavoriteEvents,
} from '../ui/MicroInteractions'
import { cn } from '../../lib/utils'
import { friendlyErrorMessage } from '../../utils/network'

const PAST_PREVIEW_LIMIT = 5

function SectionIcon({ d }: { d: string }) {
  return (
    <svg viewBox='0 0 24 24' width='16' height='16' fill='currentColor' aria-hidden>
      <path d={d} />
    </svg>
  )
}

export default function EventHistoryList() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const user = getCurrentUser()
  const { focusedScope } = useChurchFocus()
  const [searchParams] = useSearchParams()
  const { isFavorite, toggleFavorite } = useFavoriteEvents()

  const [events, setEvents] = useState<any[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [search, setSearch] = useState('')
  const [showAllPast, setShowAllPast] = useState(() => searchParams.get('view')?.toLowerCase() === 'past')
  const [refreshKey, setRefreshKey] = useState(0)
  useRefreshSignal(() => setRefreshKey((k) => k + 1))

  useEffect(() => {
    let cancelled = false
    if (events.length === 0) setLoading(true)
    ;(async () => {
      try {
        const [scopeEvts, attendedEvts] = await Promise.all([
          listAllEvents(user ?? undefined, {
            limit: 200,
            focusedScope: focusedScope ?? undefined,
          }),
          listEventsAttendedByMember(user!.userId),
        ])
        if (cancelled) return
        const byId = new Map<string, any>()
        for (const e of scopeEvts) byId.set(e.id, e)
        for (const e of attendedEvts) if (!byId.has(e.id)) byId.set(e.id, e)
        if (!cancelled) setEvents([...byId.values()])
      } catch (err: any) {
        if (!cancelled) setError(friendlyErrorMessage(err))
      } finally {
        if (!cancelled) setLoading(false)
      }
    })()
    return () => { cancelled = true }
  }, [user?.userId, refreshKey, focusedScope?.level, focusedScope?.id])

  const sections = useMemo(() => {
    const now = Date.now()
    const opensAt = (e: any) => new Date(e.starts_at).getTime() - 60 * 60 * 1000
    const endsAt = (e: any) => new Date(e.ends_at).getTime()
    const startsAt = (e: any) => new Date(e.starts_at).getTime()

    const q = search.trim().toLowerCase()
    const matched = !q
      ? events
      : events.filter((e) => {
          const haystack = [e.name, e.scope_church_name, e.venue_name, e.scope_level, e.status]
            .filter(Boolean)
            .join(' ')
            .toLowerCase()
          return haystack.includes(q)
        })

    const byFavoriteThen = (cmp: (a: any, b: any) => number) => (a: any, b: any) => {
      const fa = isFavorite(a.id) ? 0 : 1
      const fb = isFavorite(b.id) ? 0 : 1
      if (fa !== fb) return fa - fb
      return cmp(a, b)
    }

    const isPast = (e: any) => e.status === 'ENDED' || endsAt(e) <= now

    const live = matched
      .filter((e) => !isPast(e) && opensAt(e) <= now)
      .sort(byFavoriteThen((a, b) => endsAt(a) - endsAt(b)))

    const upcoming = matched
      .filter((e) => !isPast(e) && opensAt(e) > now)
      .sort(byFavoriteThen((a, b) => startsAt(a) - startsAt(b)))

    const past = matched
      .filter(isPast)
      .sort(byFavoriteThen((a, b) => endsAt(b) - endsAt(a)))

    return { live, upcoming, past }
  }, [events, search, isFavorite])

  if (error) {
    return (
      <CenterCard>
        <p className='text-destructive'>{error}</p>
      </CenterCard>
    )
  }

  const visiblePast = showAllPast ? sections.past : sections.past.slice(0, PAST_PREVIEW_LIMIT)
  const hiddenPastCount = Math.max(0, sections.past.length - PAST_PREVIEW_LIMIT)
  const hasAny = sections.live.length > 0 || sections.upcoming.length > 0 || sections.past.length > 0

  return (
    <PageShell>
      <ScreenHeader
        title={t('events.history.title')}
        right={
          user?.isAdmin ? (
            <Link to='/admin/reports' className='text-xs text-primary no-underline hover:underline'>
              {t('events.history.reportsLink')}
            </Link>
          ) : null
        }
      />
      <PageMain className='flex flex-col gap-4'>
        <SearchExpandField
          value={search}
          onChange={setSearch}
          defaultExpanded={true}
          placeholder={t('events.history.searchPlaceholder', { view: 'events' })}
          collapsedLabel={t('events.history.searchAria', 'Search events')}
          ariaLabel={t('events.history.searchAria', 'Search events')}
        />

        <SkeletonHandoff loading={loading} skeleton={<EventCardSkeletonList count={4} />}>
          {!hasAny ? (
            <div className='mt-8 text-center'>
              <p className='m-0 text-sm font-semibold text-foreground'>
                {search.trim() ? t('empty.noMatches', 'No matching events') : t('events.history.noneTitle', { view: 'all' })}
              </p>
              <p className='m-0 mt-1 text-sm text-muted-foreground'>{t('events.history.noneBody')}</p>
            </div>
          ) : (
            <div className='flex flex-col gap-5'>
              {sections.live.length > 0 && (
                <SectionCard
                  title={t('events.history.live', 'Live Events')}
                  tone='success'
                  icon={<SectionIcon d='M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-2 15-5-5 1.41-1.41L10 14.17l7.59-7.59L19 8l-9 9z' />}
                  right={<TrailingBadge count={sections.live.length} tone='success' />}
                  bodyClassName='flex flex-col gap-2 p-2.5 divide-y-0'
                >
                  {sections.live.map((evt) => (
                    <UnifiedEventRow
                      key={evt.id}
                      evt={evt}
                      isLive={true}
                      favorite={isFavorite(evt.id)}
                      onToggleFavorite={() => toggleFavorite(evt.id)}
                      onCheckIn={() => navigate(`/checkin/${evt.id}`)}
                    />
                  ))}
                </SectionCard>
              )}

              {sections.upcoming.length > 0 && (
                <SectionCard
                  title={t('events.history.upcoming', 'Upcoming Events')}
                  tone='maps'
                  icon={<SectionIcon d='M11.99 2C6.47 2 2 6.48 2 12s4.47 10 9.99 10C17.52 22 22 17.52 22 12S17.52 2 11.99 2zM12 20c-4.42 0-8-3.58-8-8s3.58-8 8-8 8 3.58 8 8-3.58 8-8 8zm.5-13H11v6l5.25 3.15.75-1.23-4.5-2.67z' />}
                  right={<TrailingBadge count={sections.upcoming.length} tone='maps' />}
                  bodyClassName='flex flex-col gap-2 p-2.5 divide-y-0'
                >
                  {sections.upcoming.map((evt) => (
                    <UnifiedEventRow
                      key={evt.id}
                      evt={evt}
                      isLive={false}
                      favorite={isFavorite(evt.id)}
                      onToggleFavorite={() => toggleFavorite(evt.id)}
                    />
                  ))}
                </SectionCard>
              )}

              {sections.past.length > 0 && (
                <div id='past-events'>
                  <SectionCard
                    title={t('events.history.past', 'Past Events')}
                    tone='muted'
                    icon={<SectionIcon d='M13 3a9 9 0 0 0-9 9H1l4 4 4-4H6a7 7 0 1 1 2.06 4.94l-1.42 1.42A9 9 0 1 0 13 3zm-1 5v5l4.28 2.54.72-1.21-3.5-2.08V8z' />}
                    right={<TrailingBadge count={sections.past.length} tone='muted' />}
                    bodyClassName='flex flex-col gap-2 p-2.5 divide-y-0'
                  >
                    {visiblePast.map((evt) => (
                      <UnifiedEventRow
                        key={evt.id}
                        evt={evt}
                        isLive={false}
                        favorite={isFavorite(evt.id)}
                        onToggleFavorite={() => toggleFavorite(evt.id)}
                      />
                    ))}

                    {sections.past.length > PAST_PREVIEW_LIMIT && (
                      <div className='pt-1'>
                        {!showAllPast ? (
                          <MagneticButton
                            type='button'
                            onClick={() => setShowAllPast(true)}
                            className='btn-pill btn-secondary w-full border border-border/80 text-xs font-semibold text-primary'
                          >
                            {t('events.history.viewMore', 'View more')} ({hiddenPastCount} more)
                          </MagneticButton>
                        ) : (
                          <button
                            type='button'
                            onClick={() => setShowAllPast(false)}
                            className='btn-pill btn-secondary w-full border border-border/80 text-xs font-semibold text-muted-foreground'
                          >
                            {t('events.history.showFewer', 'Show top 5')}
                          </button>
                        )}
                      </div>
                    )}
                  </SectionCard>
                </div>
              )}
            </div>
          )}
        </SkeletonHandoff>
      </PageMain>
    </PageShell>
  )
}

function UnifiedEventRow({
  evt,
  isLive,
  favorite,
  onToggleFavorite,
  onCheckIn,
}: {
  evt: any
  isLive: boolean
  favorite: boolean
  onToggleFavorite: () => void
  onCheckIn?: () => void
}) {
  const { t } = useTranslation()
  const stripeClass =
    evt.status === 'ACTIVE'
      ? 'bg-success'
      : evt.status === 'PAUSED'
        ? 'bg-warning'
        : 'bg-muted-foreground'
  const badgeVariant =
    evt.status === 'ACTIVE' ? 'success' : evt.status === 'PAUSED' ? 'warning' : 'muted'

  return (
    <VelocityTiltCard>
      <div className='flex flex-col gap-2 rounded-xl border border-border/60 bg-secondary/45 p-1'>
        <div className='flex items-center gap-1'>
          <Link to={`/events/${evt.id}`} className='event-row flex flex-1 overflow-hidden no-underline transition-[filter,transform] hover:brightness-105 active:scale-[0.99]'>
            <div className={cn('w-1 shrink-0', stripeClass)} />
            <div className='flex min-w-0 flex-1 items-center justify-between gap-3 px-3 py-2.5'>
              <div className='min-w-0 flex-1'>
                <p className='m-0 truncate text-sm font-bold tracking-tight text-foreground'>{evt.name}</p>
                <p className='m-0 mt-0.5 truncate text-xs text-muted-foreground'>
                  {evt.scope_church_name}
                  {' · '}
                  <span className='text-[11px] font-bold uppercase tracking-wide text-primary'>
                    {evt.scope_level}
                  </span>
                  {evt.venue_name ? ` · ${evt.venue_name}` : ''}
                </p>
              </div>
              <div className='min-w-[68px] shrink-0 text-right'>
                <Badge variant={badgeVariant as 'success' | 'warning' | 'muted'}>
                  {t(`common.status.${evt.status}`, { defaultValue: evt.status })}
                </Badge>
                <p className='m-0 mt-1 text-xs text-muted-foreground'>
                  {isLive
                    ? formatDistanceToNowStrict(new Date(evt.ends_at), { addSuffix: false })
                    : format(new Date(evt.starts_at), 'd MMM yy')}
                </p>
                {isLive && <p className='m-0 text-[11px] opacity-70 text-muted-foreground'>{t('events.history.remaining')}</p>}
              </div>
            </div>
          </Link>
          <LiquidHeartButton
            size='sm'
            active={favorite}
            ariaLabel={`Favorite ${evt.name}`}
            onToggle={onToggleFavorite}
            className='mr-1'
          />
        </div>

        {isLive && evt.status === 'ACTIVE' && onCheckIn && (
          <MagneticButton
            type='button'
            onClick={onCheckIn}
            className='btn-pill btn-primary min-h-10 w-full text-xs font-semibold'
          >
            {t('home.checkInNow', 'Check In Now')}
          </MagneticButton>
        )}
      </div>
    </VelocityTiltCard>
  )
}
