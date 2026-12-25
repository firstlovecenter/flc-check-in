import { useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useParams } from 'react-router-dom'
import GeofenceGuard from '../../components/checkin/GeofenceGuard'
import FaceCapture from '../../components/FaceCapture'
import LocationPreWarmer from '../../components/LocationPreWarmer'
import { PageMainNarrow, PageShell } from '../../components/layout/PageShell'
import ScreenHeader from '../../components/ScreenHeader'
import { Alert } from '../../components/ui/alert'
import { checkInReasonText } from '../../utils/checkInReasons'
import { getCurrentUser } from '../../utils/auth'
import { getDeviceFingerprint } from '../../utils/deviceFingerprint'
import { friendlyErrorMessage } from '../../utils/network'
import { entranceFaceCheckIn, getEvent } from '../../utils/supabaseCheckins'

/** Runs on the event creator's phone or tablet: people walk up and are checked in by face. The server enforces who may run it. */
export default function EntranceScanScreen() {
  const { t } = useTranslation()
  const { eventId = '' } = useParams()
  const [event, setEvent] = useState<any>(null)
  const [error, setError] = useState('')
  useEffect(() => {
    getEvent(eventId).then((e) => {
      const user = getCurrentUser()
      if (!e) setError(t('checkin.eventNotFound'))
      else if (![user?.userId, user?.graphMemberId].includes(e.created_by_id)) setError(t('face.reasons.notManager'))
      else setEvent(e)
    }).catch((err) => setError(friendlyErrorMessage(err)))
  }, [eventId, t])

  // Keep the tablet's screen on.
  useEffect(() => {
    let lock: any
    const hold = () => { void (navigator as any).wakeLock?.request('screen').then((l: any) => { lock = l }).catch(() => {}) }
    const onVisible = () => { if (document.visibilityState === 'visible') hold() }
    hold()
    document.addEventListener('visibilitychange', onVisible)
    return () => { document.removeEventListener('visibilitychange', onVisible); void lock?.release() }
  }, [])

  const header = <ScreenHeader title={event?.name ?? t('face.entrance.title')} back={{ to: `/events/${eventId}`, label: t('events.back') }} />
  if (error || !event) {
    return <PageShell>{header}<PageMainNarrow className='py-6'>{error && <Alert variant='destructive'>{error}</Alert>}</PageMainNarrow></PageShell>
  }
  return (
    <GeofenceGuard event={event}>
      {(position) => (
        <PageShell>
          <LocationPreWarmer />
          {header}
          <PageMainNarrow className='flex flex-col gap-4 py-6'>
            <p className='m-0 text-center text-sm text-muted-foreground'>{t('face.entrance.hint')}</p>
            <FaceCapture
              mode='check'
              repeat
              onScan={async ([template]) => {
                const result = await entranceFaceCheckIn(eventId, template, position, await getDeviceFingerprint())
                if (!result?.ok) return { ok: false, message: result?.reason === 'face_no_match' ? t('face.entrance.noMatch') : checkInReasonText(result ?? {}) }
                const key = result.reason === 'already_checked_in' ? 'already' : 'welcome'
                return { ok: true, message: t(`face.entrance.${key}`, { name: result.member_name }) }
              }}
            />
          </PageMainNarrow>
        </PageShell>
      )}
    </GeofenceGuard>
  )
}
