import { useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { format } from 'date-fns'
import ScreenHeader from '../../components/ScreenHeader'
import Spinner from '../../components/Spinner'
import { PageShell, PageMain } from '../../components/layout/PageShell'
import { Badge } from '../../components/ui/badge'
import { PaginationControls, useClientPagination } from '../../components/PaginationControls'
import { cn } from '../../lib/utils'
import {
  clearMemberFace, releaseMemberPhone, getMemberProfile, listEventsAttendedByMember,
} from '../../utils/supabaseCheckins'
import { getMemberById } from '../../utils/membersApi'
import { getCurrentUser } from '../../utils/auth'
import { faceReasonKey } from '../../utils/faceCheckIn'
import { Button } from '../../components/ui/button'
import { friendlyErrorMessage } from '../../utils/network'

type Status = 'loading' | 'ok' | 'error'

const EVENTS_PAGE_SIZE = 5

const HIERARCHY_KEYS = ['denomination', 'oversight', 'campus', 'stream', 'council', 'governorship', 'bacenta'] as const
const ROLE_RELATIONS: Array<[string, string, string]> = [
  ['leadsDenomination', 'denomination', 'Leader'],
  ['isAdminForDenomination', 'denomination', 'Admin'],
  ['leadsOversight', 'oversight', 'Leader'],
  ['isAdminForOversight', 'oversight', 'Admin'],
  ['leadsCampus', 'campus', 'Leader'],
  ['isAdminForCampus', 'campus', 'Admin'],
  ['leadsStream', 'stream', 'Leader'],
  ['isAdminForStream', 'stream', 'Admin'],
  ['leadsCouncil', 'council', 'Leader'],
  ['isAdminForCouncil', 'council', 'Admin'],
  ['isArrivalsAdminForCouncil', 'council', 'Arrivals Admin'],
  ['isArrivalsPayerForCouncil', 'council', 'Arrivals Payer'],
  ['leadsGovernorship', 'governorship', 'Leader'],
  ['isAdminForGovernorship', 'governorship', 'Admin'],
  ['isArrivalsAdminForGovernorship', 'governorship', 'Arrivals Admin'],
  ['isArrivalsAdminForStream', 'stream', 'Arrivals Admin'],
  ['isArrivalsCounterForStream', 'stream', 'Arrivals Counter'],
  ['isTellerForStream', 'stream', 'Teller'],
  ['isArrivalsAdminForCampus', 'campus', 'Arrivals Admin'],
  ['leadsBacenta', 'bacenta', 'Leader'],
]

function roleAssignments(member: any) {
  if (!member) return []
  const entries: Array<{ id: string; level: string; name: string; role: string }> = []
  const seen = new Set<string>()
  for (const [field, level, role] of ROLE_RELATIONS) {
    for (const church of Array.isArray(member[field]) ? member[field] : []) {
      if (!church?.id || !church?.name) continue
      const id = `${level}:${church.id}:${role}`
      if (seen.has(id)) continue
      seen.add(id)
      entries.push({ id, level, name: church.name, role })
    }
  }
  if (member.bacenta?.id && member.bacenta?.name) {
    const id = `bacenta:${member.bacenta.id}:Member`
    if (!seen.has(id)) entries.push({ id, level: 'bacenta', name: member.bacenta.name, role: 'Member' })
  }
  return entries.sort((a, b) => HIERARCHY_KEYS.indexOf(a.level as typeof HIERARCHY_KEYS[number]) - HIERARCHY_KEYS.indexOf(b.level as typeof HIERARCHY_KEYS[number]))
}

const PHONE_REASONS: Record<string, string> = {
  phone_own: 'phoneLock.own',
  phone_not_your_member: 'phoneLock.notYourMember',
  phone_none: 'phoneLock.none',
}

/** An admin's one-off reset of something saved for this member. The server checks whose member it is. */
function MemberReset({ title, text, act, reasonKey }: {
  title: string
  text: 'face.reset' | 'phoneLock.release'
  act: () => Promise<any>
  reasonKey: (reason?: string) => string | undefined
}) {
  const { t } = useTranslation()
  const [state, setState] = useState<'idle' | 'busy' | 'done'>('idle')
  const [problem, setProblem] = useState('')
  async function reset() {
    if (!window.confirm(t(`${text}.confirm`))) return
    setState('busy')
    setProblem('')
    const result = await act().catch(() => null)
    setState(result?.ok ? 'done' : 'idle')
    if (!result?.ok) setProblem(t(reasonKey(result?.reason) ?? `${text}.failed`))
  }
  return (
    <Section title={title}>
      <p className='m-0 mb-3 text-sm text-muted-foreground'>{t(`${text}.body`)}</p>
      <Button type='button' variant='outline' disabled={state === 'busy' || state === 'done'} onClick={reset}>{t(`${text}.action`)}</Button>
      {state === 'done' && <p role='status' className='m-0 mt-2 text-sm text-success'>{t(`${text}.done`)}</p>}
      {problem && <p role='alert' className='m-0 mt-2 text-sm text-destructive'>{problem}</p>}
    </Section>
  )
}

export default function MemberDetailScreen() {
  const { t } = useTranslation()
  const { memberId = '' } = useParams()
  const [status, setStatus] = useState<Status>('loading')
  const [profile, setProfile] = useState<any | null>(null)
  const [graphMember, setGraphMember] = useState<any | null>(null)
  const [events, setEvents] = useState<any[]>([])
  const [error, setError] = useState<string | null>(null)
  const eventsPage = useClientPagination(events, EVENTS_PAGE_SIZE, events.length)
  async function load() {
    setStatus('loading')
    setError(null)
    try {
      const [p, evs, graph] = await Promise.all([
        getMemberProfile(memberId),
        listEventsAttendedByMember(memberId),
        getMemberById(memberId).catch(() => null),
      ])
      setProfile(p)
      setGraphMember(graph)
      setEvents(evs || [])
      setStatus('ok')
    } catch (err: any) {
      setError(friendlyErrorMessage(err, t('profile.loadError')))
      setStatus('error')
    }
  }

  useEffect(() => { if (memberId) load() }, [memberId]) // eslint-disable-line

  const name = profile
    ? [profile.title, profile.first_name, profile.last_name].filter(Boolean).join(' ') || profile.id
    : '—'
  const initials = profile
    ? [profile.first_name?.[0], profile.last_name?.[0]].filter(Boolean).join('').toUpperCase() || '?'
    : '?'
  const assignments = roleAssignments(graphMember)

  return (
    <PageShell>
      <ScreenHeader title={t('members.detail.title')} back={{ to: '/admin/members', label: t('members.detail.back') }} />
      <PageMain className='max-w-3xl flex flex-col gap-4'>

        {status === 'loading' && <Spinner />}
        {status === 'error' && (
          <p className='text-sm text-center text-destructive'>{error}</p>
        )}

        {profile && (
          <>
            {/* Identity card */}
            <div
              className='p-5 flex items-center gap-4 surface-card'
            >
              <Avatar pictureUrl={profile.picture_url} initials={initials} size={72} />
              <div className='min-w-0 flex-1'>
                <h2 className='m-0 truncate text-lg font-bold tracking-tight text-foreground'>
                  {name}
                </h2>
                {profile.email && (
                  <p className='text-xs m-0 mt-0.5 truncate text-muted-foreground'>
                    {profile.email}
                  </p>
                )}
                {profile.phone && (
                  <p className='text-xs m-0 mt-0.5 truncate text-muted-foreground'>
                    {profile.phone}
                  </p>
                )}
              </div>
            </div>

            {/* Roles */}
            {(assignments.length > 0 || (Array.isArray(profile.roles) && profile.roles.length > 0)) && (
              <Section title={assignments.length > 0 ? t('profile.churchRoles') : t('members.detail.roles')}>
                <div className='flex flex-col gap-1.5'>
                  {assignments.length > 0
                    ? assignments.map((assignment) => (
                      <div key={assignment.id} className='px-3 py-2 flex items-center justify-between gap-3 rounded-lg border border-border bg-secondary'>
                        <span className='text-sm font-semibold text-foreground'>{assignment.role}</span>
                        <span className='text-xs text-muted-foreground text-right'>{assignment.name} · {assignment.level}</span>
                      </div>
                    ))
                    : profile.roles.map((r: string) => <Badge key={r} variant='muted'>{r}</Badge>)}
                </div>
              </Section>
            )}

            {/* Hierarchy */}
            <Section title={t('members.detail.hierarchy')}>
              <div className='flex flex-col gap-1.5'>
                {HIERARCHY_KEYS.map((key) => {
                  const id = profile[`${key}_id`]
                  const name = profile[`${key}_name`]
                  if (!id) return null
                  return (
                    <div
                      key={key}
                      className='px-3 py-2 flex items-center justify-between gap-3 rounded-lg border border-border bg-secondary'
                    >
                      <span className='eyebrow m-0'>{key.charAt(0).toUpperCase() + key.slice(1)}</span>
                      <span className='text-sm font-semibold truncate text-foreground'>{name || id}</span>
                    </div>
                  )
                })}
                {HIERARCHY_KEYS.every((key) => !profile[`${key}_id`]) && (
                  <p className='text-sm text-muted-foreground'>{t('members.detail.noHierarchy')}</p>
                )}
              </div>
            </Section>

            {getCurrentUser()?.isAdmin && (
              <>
                  <MemberReset title={t('phoneLock.title')} text='phoneLock.release' act={() => releaseMemberPhone(memberId)} reasonKey={(reason) => PHONE_REASONS[reason ?? '']} />
                  <MemberReset title={t('face.setup.row')} text='face.reset' act={() => clearMemberFace(memberId)} reasonKey={faceReasonKey} />
              </>
            )}

            {/* Attendance */}
            <Section title={`${t('profile.attendanceStats')} (${events.length})`}>
              {events.length === 0 && (
                <p className='text-sm text-muted-foreground'>{t('members.detail.noCheckIns')}</p>
              )}
              <div className='flex flex-col gap-1.5'>
                {eventsPage.pageItems.map((evt) => (
                  <Link
                    key={evt.id}
                    to={`/events/${evt.id}`}
                    className='list-row flex items-center justify-between gap-3 rounded-lg border border-border bg-secondary px-3 py-2.5 no-underline'
                  >
                    <div className='min-w-0'>
                      <p className='text-sm font-semibold m-0 truncate text-foreground'>{evt.name}</p>
                      <p className='text-xs m-0 mt-0.5 truncate text-muted-foreground'>
                        {evt.scope_level} · {evt.scope_church_name} · {format(new Date(evt.starts_at), 'PP')}
                      </p>
                    </div>
                    <Badge variant={evt.status === 'ACTIVE' ? 'success' : 'muted'} className='shrink-0'>
                      {t(`common.status.${evt.status}`, { defaultValue: evt.status })}
                    </Badge>
                  </Link>
                ))}
                <PaginationControls
                  page={eventsPage.page}
                  totalPages={eventsPage.totalPages}
                  total={eventsPage.total}
                  pageSize={EVENTS_PAGE_SIZE}
                  onPageChange={eventsPage.setPage}
                  noun='events'
                />
              </div>
            </Section>
          </>
        )}
      </PageMain>
    </PageShell>
  )
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className='flex flex-col gap-2'>
      <p className='eyebrow'>{title}</p>
      {children}
    </section>
  )
}

function Avatar({ pictureUrl, initials, size }: { pictureUrl: string | null; initials: string; size: number }) {
  const cls = cn('shrink-0 rounded-full border border-border bg-secondary object-cover')
  if (pictureUrl) {
    return (
      <img
        src={pictureUrl}
        alt={initials}
        width={size}
        height={size}
        decoding='async'
        className={cls}
        onError={(e) => { (e.currentTarget as HTMLImageElement).style.display = 'none' }}
      />
    )
  }
  return (
    <div
      aria-label={initials}
      className={cn(cls, 'flex items-center justify-center font-bold text-muted-foreground')}
      style={{ width: size, height: size, fontSize: Math.round(size * 0.36) }}
    >
      {initials}
    </div>
  )
}
