import { useEffect, useState } from 'react'
import { Navigate, useParams, useSearchParams } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import Spinner from '../../components/Spinner'
import { Alert } from '../../components/ui/alert'
import { getCurrentUser } from '../../utils/auth'
import { useChurchFocus } from '../../contexts/ChurchFocusContext'
import {
  loadEventRole,
  resolveEventEntryRoute,
  capsForEntry,
  type EventEntryRoute,
  type EventRole,
} from '../../utils/eventEntryGate'
import type { ViewerCaps } from '../../utils/eventCaps'
import { friendlyErrorMessage } from '../../utils/network'
import EventDashboard from '../../components/admin/EventDashboard'
import WrongHatNotice from '../../components/checkin/WrongHatNotice'

type GateState =
  | { status: 'loading' }
  | { status: 'error'; error: string }
  | { status: 'route'; route: EventEntryRoute }
  | { status: 'dashboard'; caps: ViewerCaps | null; hat: EventRole['hat'] }
  | { status: 'no-access'; role: EventRole }

/** Cheap snapshot gate before any dashboard eligibility fan-out.
 *
 *  Decided by the user's best role FOR THIS EVENT (pickEventRole), so someone
 *  with several roles gets the full report without switching first. A role held
 *  elsewhere in the church never counts. Picking another role on the event
 *  re-runs the gate. People who manage the event land on the dashboard, where
 *  "Check in now" is the first button. */
export default function EventEntryScreen() {
  const { t } = useTranslation()
  const { eventId } = useParams()
  const [searchParams] = useSearchParams()
  const user = getCurrentUser()
  const { focusedHat, availableHats, eventHatKeys } = useChurchFocus()
  const chosenKey = eventId ? eventHatKeys[eventId] : undefined
  const rolesKey = chosenKey ?? availableHats.map((h) => h.key).join()
  const [state, setState] = useState<GateState>({ status: 'loading' })

  // ScopeBreakdown → `/events/:id?scopeLevel=&scopeChurchId=` is a dashboard
  // drill-down, not a fresh event open. Skip the check-in redirect for those.
  const hasScopeDrilldown = !!(
    searchParams.get('scopeLevel') && searchParams.get('scopeChurchId')
  )

  useEffect(() => {
    if (!eventId || !user) return
    let cancelled = false

    ;(async () => {
      setState({ status: 'loading' })
      try {
        // Run the gate even for drill-downs. It is one cheap Postgres RPC, and
        // it means capsOverride is ALWAYS supplied to the dashboard — which is
        // what lets useEventEligibility drop its graph-backed capability
        // cascade entirely. Previously drill-downs passed caps: null and fell
        // through to that cascade, so the Neo4j path stayed alive for them.
        const role = await loadEventRole(eventId, user, { hats: availableHats, focusedHat, chosenKey })
        const { hat, entry } = role
        if (cancelled) return

        const caps = capsForEntry(user, hat, entry)
        // Say so plainly instead of showing an empty dashboard.
        if (entry.found && !caps.canView && !caps.canCheckIn && !caps.canManage) {
          setState({ status: 'no-access', role })
          return
        }

        const route = resolveEventEntryRoute(user, hat, entry, { hasScopeDrilldown })
        setState(route === 'dashboard' ? { status: 'dashboard', caps, hat } : { status: 'route', route })
      } catch (err: any) {
        if (!cancelled) setState({ status: 'error', error: friendlyErrorMessage(err) })
      }
    })()

    return () => { cancelled = true }
    // rolesKey: picking a role here, or roles arriving late, re-decides the route.
  }, [eventId, user?.userId, user?.email, hasScopeDrilldown, rolesKey])

  if (!user) return null
  if (!eventId) return <Alert variant='destructive'>{t('events.missingEvent')}</Alert>

  if (state.status === 'loading') {
    return <Spinner fullPage message={t('checkin.loadingEvent')} />
  }

  if (state.status === 'error') {
    return (
      <div className='mx-auto max-w-md px-5 py-10'>
        <Alert variant='destructive'>{state.error}</Alert>
      </div>
    )
  }

  if (state.status === 'no-access') {
    return (
      <WrongHatNotice
        eventId={eventId}
        hat={state.role.hat}
        canSwitch={!!chosenKey && availableHats.length > 1}
        scopeChurchName={state.role.entry.scopeChurchName}
      />
    )
  }

  if (state.status === 'route' && state.route === 'checkin') {
    return <Navigate to={`/checkin/${eventId}`} replace />
  }

  if (state.status === 'route' && state.route === 'home') {
    return <Navigate to='/home' replace />
  }

  // Hand the already-resolved capabilities down so the dashboard does not
  // re-derive them through the legacy cascade (and its Neo4j calls).
  return (
    <EventDashboard
      eventId={eventId}
      capsOverride={state.status === 'dashboard' ? state.caps : null}
      eventHat={state.status === 'dashboard' ? state.hat : null}
    />
  )
}
