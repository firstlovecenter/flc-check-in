import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import TopBar from '../components/TopBar'
import Spinner from '../components/Spinner'
import { FaceSetupRow } from '../components/FaceSetup'
import { BiometricLoginRow } from '../components/BiometricLogin'
import { PageShell, PageMainNarrow } from '../components/layout/PageShell'
import { Card, CardContent } from '../components/ui/card'
import { Alert } from '../components/ui/alert'
import { Badge } from '../components/ui/badge'
import { SectionCard, ActionTile, TrailingBadge, toneForLevel } from '../components/ui/PoimenPrimitives'
import { HoldToConfirmButton, SkeletonHandoff, SquashToggle } from '../components/ui/MicroInteractions'
import { cn } from '../lib/utils'
import { useTheme } from '../hooks/useTheme'
import { getCurrentUser, logout } from '../utils/auth'
import { getUserRoleScopes } from '../utils/roleScopes'
import { resolveCurrentMember } from '../utils/membersApi'
import { getAttendanceStats } from '../utils/supabaseCheckins'
import { friendlyErrorMessage } from '../utils/network'

const LEVEL_ORDER = ['denomination', 'oversight', 'campus', 'stream', 'council', 'governorship', 'bacenta']

function buildAllHierarchyRoles(member: any) {
  if (!member) return []
  const entries: Array<{ id: string; level: string; name: string; role: string }> = []
  const seen = new Set<string>()
  const pushAll = (levelKey: string, list: any[] | undefined, role: string) => {
    for (const node of Array.isArray(list) ? list : []) {
      if (!node?.id || !node?.name) continue
      const k = `${levelKey}:${node.id}:${role}`
      if (seen.has(k)) continue
      seen.add(k)
      entries.push({ id: k, level: levelKey, name: node.name, role })
    }
  }

  pushAll('denomination', member.leadsDenomination, 'Leader')
  pushAll('denomination', member.isAdminForDenomination, 'Admin')
  pushAll('oversight', member.leadsOversight, 'Leader')
  pushAll('oversight', member.isAdminForOversight, 'Admin')
  pushAll('campus', member.leadsCampus, 'Leader')
  pushAll('campus', member.isAdminForCampus, 'Admin')
  pushAll('stream', member.leadsStream, 'Leader')
  pushAll('stream', member.isAdminForStream, 'Admin')
  pushAll('council', member.leadsCouncil, 'Leader')
  pushAll('council', member.isAdminForCouncil, 'Admin')
  pushAll('council', member.isArrivalsAdminForCouncil, 'Arrivals Admin')
  pushAll('council', member.isArrivalsPayerForCouncil, 'Arrivals Payer')
  pushAll('governorship', member.leadsGovernorship, 'Leader')
  pushAll('governorship', member.isAdminForGovernorship, 'Admin')
  pushAll('governorship', member.isArrivalsAdminForGovernorship, 'Arrivals Admin')
  pushAll('stream', member.isArrivalsAdminForStream, 'Arrivals Admin')
  pushAll('stream', member.isArrivalsCounterForStream, 'Arrivals Counter')
  pushAll('stream', member.isTellerForStream, 'Teller')
  pushAll('campus', member.isArrivalsAdminForCampus, 'Arrivals Admin')
  pushAll('bacenta', member.leadsBacenta, 'Leader')

  if (member.bacenta?.id && member.bacenta?.name) {
    const k = `bacenta:${member.bacenta.id}:Member`
    if (!seen.has(k)) {
      entries.push({ id: k, level: 'bacenta', name: member.bacenta.name, role: 'Member' })
    }
  }

  return entries.sort((a, b) => LEVEL_ORDER.indexOf(a.level) - LEVEL_ORDER.indexOf(b.level))
}

function SvgIcon({ d }: { d: string }) {
  return (
    <svg viewBox='0 0 24 24' width='18' height='18' fill='currentColor' aria-hidden>
      <path d={d} />
    </svg>
  )
}

export default function ProfileScreen() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const user = getCurrentUser()
  const { label: themeLabel, resolved: resolvedTheme, setPreference: setThemePreference, toggle: toggleTheme } = useTheme()
  const [member, setMember] = useState<any>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [stats, setStats] = useState<any>(null)

  useEffect(() => {
    let cancelled = false
    ;(async () => {
      try {
        const m = await resolveCurrentMember(user)
        if (!cancelled) setMember(m)
      } catch (err: any) {
        if (!cancelled) setError(friendlyErrorMessage(err, t('profile.loadError')))
      } finally {
        if (!cancelled) setLoading(false)
      }
    })()
    return () => { cancelled = true }
  }, [])

  useEffect(() => {
    const id = member?.id || user?.userId
    if (!id) return
    getAttendanceStats(id)
      .then(setStats)
      .catch(() => {})
  }, [member?.id, user?.userId])

  const graphHierarchy = buildAllHierarchyRoles(member)
  const fallbackHats = getUserRoleScopes(user).map((h) => ({
    id: h.key,
    level: h.level,
    name: h.name,
    role: h.source === 'admin' ? 'Admin' : 'Leader',
  }))
  const hierarchy = graphHierarchy.length > 0 ? graphHierarchy : fallbackHats

  const memberTitle = Array.isArray(member?.title) ? member.title[0]?.name : member?.title
  const displayName = member
    ? [memberTitle, member.firstName, member.middleName, member.lastName].filter(Boolean).join(' ')
    : [user?.title, user?.firstName, user?.lastName].filter(Boolean).join(' ')
  const pictureUrl = member?.pictureUrl || null

  function handleSignOut() {
    logout()
    navigate('/', { replace: true })
  }

  return (
    <PageShell>
      <TopBar user={user} />
      <PageMainNarrow className='flex flex-col gap-5'>
        <Card className='rounded-2xl border border-border/80 shadow-sm'>
          <CardContent className='flex flex-col items-center gap-3.5 p-6'>
            <div className='rounded-full border-2 border-primary/35 p-1'>
              {pictureUrl ? (
                <img
                  src={pictureUrl}
                  alt={displayName}
                  width={84}
                  height={84}
                  decoding='async'
                  className='size-[84px] rounded-full object-cover'
                />
              ) : (
                <div className='flex size-[84px] items-center justify-center rounded-full bg-primary/14 text-[30px] font-bold text-primary'>
                  {(displayName?.[0] || '?').toUpperCase()}
                </div>
              )}
            </div>

            <SkeletonHandoff
              loading={loading}
              skeleton={<Spinner fullPage={false} />}
              className='text-center'
            >
              <>
                <div className='text-center'>
                  <p className='m-0 text-lg font-bold tracking-tight text-foreground'>
                    {displayName || t('profile.unknown')}
                  </p>
                  {user?.email && (
                    <p className='m-0 mt-0.5 text-sm text-muted-foreground'>{user.email}</p>
                  )}
                </div>
                {user?.level && <Badge className='mt-2 uppercase tracking-wider'>{user.level}</Badge>}
              </>
            </SkeletonHandoff>
          </CardContent>
        </Card>

        {error && (
          <Alert variant='destructive' className='text-center'>
            {error} — {t('profile.cachedOnly')}
          </Alert>
        )}

        <SectionCard
          title={t('profile.setup')}
          tone='brand'
          icon={<SvgIcon d='M12 12a5 5 0 1 0-5-5 5 5 0 0 0 5 5zm0 2c-4 0-8 2-8 5v2h10.1a6 6 0 0 1 2.4-6.3A13 13 0 0 0 12 14zm10.6 1.6-1.4-1.4-3.7 3.7-1.7-1.7-1.4 1.4 3.1 3.1z' />}
        >
          <FaceSetupRow />
          <BiometricLoginRow />
        </SectionCard>

        {stats && (
          <SectionCard
            title={t('profile.attendanceStats')}
            tone='success'
            icon={<SvgIcon d='M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z' />}
            bodyClassName='p-4 divide-y-0'
          >
            <div className='metric-grid grid-cols-2'>
              <StatBox label={t('profile.present')} value={String(stats.presentCount)} tone='success' />
              <StatBox
                label={t('profile.absent')}
                value={String(stats.absentCount)}
                tone={stats.absentCount > 0 ? 'destructive' : undefined}
              />
            </div>
            {stats.lastCheckIn && (
              <p className='m-0 mt-3 text-xs text-muted-foreground'>
                {t('profile.lastCheckIn')}{' '}
                <span className='font-medium text-foreground'>
                  {new Date(stats.lastCheckIn).toLocaleDateString(undefined, {
                    year: 'numeric',
                    month: 'short',
                    day: 'numeric',
                  })}
                </span>
              </p>
            )}
          </SectionCard>
        )}

        {hierarchy.length > 0 && (
          <SectionCard
            title={t('profile.churchRoles')}
            tone='churches'
            icon={<SvgIcon d='M12 3 2 12h3v8h6v-6h2v6h6v-8h3L12 3z' />}
            right={<TrailingBadge count={hierarchy.length} tone='brand' />}
          >
            {hierarchy.map(({ id, level, name, role }) => (
              <div key={id} className='flex items-center justify-between gap-3 px-2.5 py-2.5'>
                <div className='min-w-0'>
                  <p className='m-0 text-[11px] font-bold uppercase tracking-wider text-muted-foreground'>{level}</p>
                  <p className='m-0 truncate text-sm font-semibold text-foreground'>{name}</p>
                </div>
                <TrailingBadge
                  label={role === 'Leader' ? t('profile.roleLeader') : role === 'Admin' ? t('profile.roleAdmin') : t('profile.roleMember')}
                  tone={role === 'Leader' ? 'brand' : toneForLevel(level)}
                />
              </div>
            ))}
          </SectionCard>
        )}

        {!loading && member && (member.phoneNumber || member.whatsappNumber || member.email) && (
          <SectionCard
            title={t('profile.contact')}
            tone='members'
            icon={<SvgIcon d='M6.62 10.79a15.05 15.05 0 0 0 6.59 6.59l2.2-2.2a1 1 0 0 1 1.01-.24c1.12.37 2.33.57 3.58.57a1 1 0 0 1 1 1V20a1 1 0 0 1-1 1C10.61 21 3 13.39 3 4a1 1 0 0 1 1-1h3.5a1 1 0 0 1 1 1c0 1.25.2 2.46.57 3.58a1 1 0 0 1-.25 1.01l-2.2 2.2z' />}
            bodyClassName='px-4 py-3 flex flex-col gap-3'
          >
            <Row label={t('profile.phone')} value={member.phoneNumber} />
            <Row
              label={t('profile.whatsapp')}
              value={member.whatsappNumber !== member.phoneNumber ? member.whatsappNumber : null}
            />
            <Row label={t('profile.email')} value={member.email} />
          </SectionCard>
        )}

        <SectionCard
          title={t('nav.accountAppearance', 'Account & Appearance')}
          tone='muted'
          icon={<SvgIcon d='M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z' />}
          bodyClassName='flex flex-col gap-2.5 p-3 divide-y-0'
        >
          <SquashToggle
            checked={resolvedTheme === 'dark'}
            onChange={(dark) => setThemePreference(dark ? 'dark' : 'light')}
            label={t('nav.darkMode', 'Dark Mode')}
            description={`Preference: ${themeLabel}`}
          />
          <ActionTile
            title={t('nav.theme', 'Cycle Theme (Auto / Light / Dark)')}
            subtitle={`Current: ${themeLabel}`}
            tone='churches'
            onClick={toggleTheme}
            icon={<SvgIcon d='M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z' />}
            trailing={<TrailingBadge label={themeLabel} tone='muted' />}
            showChevron={false}
          />
          <HoldToConfirmButton
            label={t('nav.holdToSignOut', 'Hold to Sign Out')}
            holdingLabel='Signing out…'
            tone='destructive'
            className='w-full'
            icon={<SvgIcon d='M17 7l-1.4 1.4 2.6 2.6H10v2h8.2l-2.6 2.6L17 17l5-5-5-5zM4 5h8V3H4a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8v-2H4V5z' />}
            onConfirm={handleSignOut}
          />
        </SectionCard>
      </PageMainNarrow>
    </PageShell>
  )
}

function Row({ label, value }: { label: string; value?: string | null }) {
  if (!value) return null
  return (
    <div className='flex flex-col gap-0.5'>
      <p className='m-0 text-xs text-muted-foreground'>{label}</p>
      <p className='m-0 text-sm font-semibold text-foreground'>{value}</p>
    </div>
  )
}

function StatBox({
  label,
  value,
  tone,
}: {
  label: string
  value: string
  tone?: 'success' | 'warning' | 'destructive'
}) {
  return (
    <div className='metric-tile flex flex-col gap-0.5 p-3'>
      <p className='m-0 text-xs uppercase tracking-wider text-muted-foreground'>{label}</p>
      <p
        className={cn(
          'tnum m-0 text-xl font-bold tracking-tight',
          tone === 'success' && 'text-success',
          tone === 'warning' && 'text-warning',
          tone === 'destructive' && 'text-destructive',
          !tone && 'text-foreground',
        )}
      >
        {value}
      </p>
    </div>
  )
}
