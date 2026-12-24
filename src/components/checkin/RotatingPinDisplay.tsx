import { useTranslation } from 'react-i18next'
import Spinner from '../Spinner'
import { useEventDisplayCodes } from '../../hooks/useEventDisplayCodes'
import type { CheckinEventRow } from '../../types/app'

// Shows the event's current rotating PIN on the check-in page so a member who
// is already at the venue can read it directly instead of hunting for the
// projected QR/PIN display. The server checks the position and the roster
// before giving a member the PIN.
export default function RotatingPinDisplay(
  { event, position }: { event: CheckinEventRow; position: { lat: number; lng: number } },
) {
  const { t } = useTranslation()
  const { pin, secsLeft, reason } = useEventDisplayCodes(event.id, { lat: position.lat, lng: position.lng })

  // The PIN can still be read off the venue screen, so just step aside.
  if (reason) return null

  return (
    <div className='rounded-xl border border-border bg-secondary p-4 text-center'>
      <p className='section-heading m-0 mb-2'>{t('checkin.rotatingPin.label')}</p>
      {pin ? (
        <p className='tnum m-0 text-4xl font-bold tracking-[0.25em] text-foreground'>{pin}</p>
      ) : (
        <Spinner />
      )}
      <p className='m-0 mt-2 text-xs text-muted-foreground'>{t('checkin.rotatingPin.rotatesIn', { seconds: secsLeft })}</p>
    </div>
  )
}
