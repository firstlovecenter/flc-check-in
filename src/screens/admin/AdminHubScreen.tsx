import { useTranslation } from 'react-i18next'
import { useNavigate } from 'react-router-dom'
import TopBar from '../../components/TopBar'
import { PageShell, PageMainNarrow } from '../../components/layout/PageShell'
import { SectionCard, ActionTile, TrailingBadge } from '../../components/ui/PoimenPrimitives'
import { MagneticButton } from '../../components/ui/MicroInteractions'
import { canCreateMeetings, getCurrentUser } from '../../utils/auth'

function SvgIcon({ d }: { d: string }) {
  return (
    <svg viewBox='0 0 24 24' width='20' height='20' fill='currentColor' aria-hidden>
      <path d={d} />
    </svg>
  )
}

export default function AdminHubScreen() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const user = getCurrentUser()
  const canCreate = canCreateMeetings(user)
  const isAdmin = Boolean(user?.isAdmin || user?.isSuperAdmin)
  const isSuperAdmin = Boolean(user?.isSuperAdmin)

  return (
    <PageShell>
      <TopBar user={user} />
      <PageMainNarrow className='flex flex-col gap-5'>
        <div className='flex items-start justify-between gap-3'>
          <div>
            <h1 className='m-0 text-xl font-bold tracking-tight text-foreground'>
              {t('nav.admin', 'Admin & Tools')}
            </h1>
            <p className='m-0 mt-1 text-xs text-muted-foreground'>
              Manage events, venue QR codes, church directory, and attendance reports.
            </p>
          </div>
          {canCreate && (
            <MagneticButton
              type='button'
              onClick={() => navigate('/admin/events/new')}
              className='btn-pill btn-primary shrink-0 px-4 py-2 text-xs font-semibold'
            >
              + {t('home.createEvent', 'Create Event')}
            </MagneticButton>
          )}
        </div>

        <SectionCard
          title='Events & Check-In'
          tone='brand'
          icon={<SvgIcon d='M19 4h-1V2h-2v2H8V2H6v2H5a3 3 0 0 0-3 3v12a3 3 0 0 0 3 3h14a3 3 0 0 0 3-3V7a3 3 0 0 0-3-3zm1 15a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-8h16v8z' />}
        >
          {canCreate && (
            <ActionTile
              to='/admin/events/new'
              title={t('home.createEvent', 'Create Event')}
              subtitle='Open a new service or leadership check-in'
              tone='brand'
              icon={<SvgIcon d='M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z' />}
              trailing={<TrailingBadge label='New' tone='brand' />}
            />
          )}
          <ActionTile
            to='/events'
            title={t('nav.displayEventQr', 'Display event QR')}
            subtitle='Launch projector QR & rotating PIN screen'
            tone='success'
            icon={<SvgIcon d='M3 3h8v8H3V3zm2 2v4h4V5H5zm8-2h8v8h-8V3zm2 2v4h4V5h-4zM3 13h8v8H3v-8zm2 2v4h4v-4H5zm10 0h2v2h-2v-2zm4-2h2v4h-2v-4zm-4 4h2v4h-2v-4zm4 2h2v2h-2v-2zm-2-4h2v2h-2v-2z' />}
          />
          {isAdmin && (
            <ActionTile
              to='/admin/reports'
              title={t('nav.reports', 'Reports')}
              subtitle='Export CSV attendance summaries'
              tone='maps'
              icon={<SvgIcon d='M19 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V5a2 2 0 0 0-2-2zM9 17H7v-7h2v7zm4 0h-2V7h2v10zm4 0h-2v-4h2v4z' />}
            />
          )}
        </SectionCard>

        {isAdmin && (
          <SectionCard
            title='Church Directory'
            tone='members'
            icon={<SvgIcon d='M12 12c2.7 0 4.8-2.1 4.8-4.8S14.7 2.4 12 2.4 7.2 4.5 7.2 7.2 9.3 12 12 12zm0 2.4c-3.2 0-9.6 1.6-9.6 4.8v2.4h19.2v-2.4c0-3.2-6.4-4.8-9.6-4.8z' />}
          >
            <ActionTile
              to='/admin/members'
              title={t('nav.members', 'Members')}
              subtitle='Search leaders & admins from Neo4j directory'
              tone='members'
              icon={<SvgIcon d='M9.5 3a6.5 6.5 0 1 0 4.23 11.43l5 4.99 1.41-1.41-4.99-5A6.5 6.5 0 0 0 9.5 3zm0 2a4.5 4.5 0 1 1 0 9 4.5 4.5 0 0 1 0-9z' />}
            />
          </SectionCard>
        )}

        {isSuperAdmin && (
          <SectionCard
            title='Superadmin Tools'
            tone='churches'
            icon={<SvgIcon d='M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4z' />}
          >
            <ActionTile
              to='/admin/groups'
              title={t('nav.specialGroups', 'Special Groups')}
              subtitle='Manage cross-church attendance groups'
              tone='churches'
              icon={<SvgIcon d='M16 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm-8 0a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm0 2c-2.33 0-7 1.17-7 3.5V19h14v-2.5C15 14.17 10.33 13 8 13zm8 0c-.29 0-.62.02-.97.05 1.16.84 1.97 1.97 1.97 3.45V19h6v-2.5c0-2.33-4.67-3.5-7-3.5z' />}
            />
            <div className='flex items-center gap-3 px-2.5 py-2.5'>
              <div className='flex size-10 shrink-0 items-center justify-center rounded-xl bg-success/14 text-success'>
                <SvgIcon d='M12 6v3l4-4-4-4v3c-4.42 0-8 3.58-8 8 0 1.57.46 3.03 1.24 4.26L6.7 14.8A5.87 5.87 0 0 1 6 12c0-3.31 2.69-6 6-6zm6.76 1.74L17.3 9.2c.44.84.7 1.79.7 2.8 0 3.31-2.69 6-6 6v-3l-4 4 4 4v-3c4.42 0 8-3.58 8-8 0-1.57-.46-3.03-1.24-4.26z' />
              </div>
              <div className='min-w-0 flex-1'>
                <p className='m-0 text-[15px] font-semibold text-foreground'>Automatic Neo4j Sync</p>
                <p className='m-0 mt-0.5 text-xs text-muted-foreground'>Tree & memberships sync daily at 12:00 AM GMT</p>
              </div>
              <TrailingBadge label='Daily · 12 AM' tone='success' />
            </div>
          </SectionCard>
        )}
      </PageMainNarrow>
    </PageShell>
  )
}
