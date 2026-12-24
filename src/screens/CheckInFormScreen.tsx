import { useCallback, useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import ScreenHeader from '../components/ScreenHeader'
import Spinner from '../components/Spinner'
import { Skeleton } from '../components/ui/skeleton'
import { PageShell, PageMainNarrow } from '../components/layout/PageShell'
import { CenterCard as LayoutCenterCard } from '../components/layout/CenterCard'
import { Card, CardContent } from '../components/ui/card'
import { Badge } from '../components/ui/badge'
import { Alert } from '../components/ui/alert'
import { Button } from '../components/ui/button'
import { TabPillGlide } from '../components/ui/MicroInteractions'
import { cn } from '../lib/utils'
import GeofenceGuard from '../components/checkin/GeofenceGuard'
import QRScanner from '../components/checkin/QRScanner'
import PinEntry from '../components/checkin/PinEntry'
import RotatingPinDisplay from '../components/checkin/RotatingPinDisplay'
import { BiometricFirstUseNote } from '../components/BiometricSetup'
import LocationPreWarmer from '../components/LocationPreWarmer'
import { getCurrentUser, formatName, logout } from '../utils/auth'
import { openCheckIn, requestBiometricChallenge, submitBiometricCheckIn, submitCheckIn } from '../utils/supabaseCheckins'
import { candidateMemberIds } from '../utils/eventEntryGate'
import { getDeviceFingerprint, warmDeviceFingerprint } from '../utils/deviceFingerprint'
import { getCurrentPosition } from '../utils/geo'
import { vibrateSuccess } from '../utils/haptics'
import { friendlyErrorMessage, isNetworkError } from '../utils/network'
import { useOnlineStatus } from '../hooks/useOnlineStatus'
import {
  cacheOfflineCheckInSession,
  enqueueOfflineCheckIn,
  getOfflineCheckInSession,
  getPendingOfflineCheckIns,
  removePendingOfflineCheckIn,
  type PendingCheckIn,
} from '../utils/offlineCheckins'
import { biometricSupport, coordinateText, signWithBiometrics, type BiometricSupport } from '../utils/biometricCheckIn'
import i18n from '../lib/i18n'

// Submission failures that are about the DEVICE or ACCOUNT, not the attempt —
// these get the hard error screen (with Logout) instead of an inline retry.
const HARD_FAILURE_REASONS = new Set(['device_already_used'])
const IDENTITY_RETRY_MS = 15_000

export default function CheckInFormScreen() {
  const { t } = useTranslation()
  const { eventId } = useParams()
  const user = getCurrentUser()
  const online = useOnlineStatus()

  // RequireAuth handles the redirect, but guard here to avoid a crash
  // during the brief gap when the token has just expired.
  if (!user) return null

  const [event, setEvent] = useState(null)
  const [existingRecord, setExistingRecord] = useState<any>(undefined) // undefined = not yet loaded
  // Hard errors (event failed to load, device blocked) get a dead-end screen;
  // submit errors stay inline so the user can retry immediately.
  const [hardError, setHardError] = useState<string | null>(null)
  const [submitError, setSubmitError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)
  // 'Confirming…' state: the instant a QR/PIN is captured we transition to a
  // success-shaped screen that resolves to ✓ (or back to the form on error) —
  // the user never stares at a frozen form while the server round-trip runs.
  const [confirming, setConfirming] = useState(false)
  const [success, setSuccess] = useState(null)
  const [pendingOffline, setPendingOffline] = useState<PendingCheckIn | null>(null)
  const [activeTab, setActiveTab] = useState(null)
  const [initialPosition, setInitialPosition] = useState<any>(null)

  useEffect(() => {
    let cancelled = false
    setInitialPosition(null)

    void getCurrentPosition({ timeout: 15000 })
      .then((position) => {
        if (!cancelled) setInitialPosition(position)
        return position
      })
      .catch(() => null)

    // Warm the device fingerprint while the user is still aiming the camera /
    // reading the PIN — but only when that can't freeze a weaker value (see
    // warmDeviceFingerprint). Otherwise submit computes it after the scan.
    void warmDeviceFingerprint().catch(() => {})

    ;(async () => {
      try {
        // ONE round trip for event + eligibility + any existing record. This
        // used to be three sequential calls; at a venue that meant three full
        // latency hops before the scanner rendered, and three connections per
        // attendee against a shared PostgREST pool.
        const { found, event: evt, record } = await openCheckIn({
          eventId,
          memberIds: candidateMemberIds(user),
          email: user.email,
        })
        if (cancelled) return
        if (!found) {
          setHardError(t('checkin.eventNotFound'))
          return
        }
        setEvent(evt)
        setExistingRecord(record)
        try { await cacheOfflineCheckInSession(user.userId, eventId, { event: evt, record, savedAt: Date.now() }) } catch { /* online check-in remains available if local storage is disabled */ }
        const queued = await getPendingOfflineCheckIns(user.userId)
        const queuedForEvent = queued.find((item) => item.eventId === eventId && item.member.id === user.userId)
        if (queuedForEvent) setPendingOffline(queuedForEvent)
        // Default tab: first allowed method that's not MANUAL
        const tabs = evt.allowed_check_in_methods.filter((m) => m !== 'MANUAL')
        setActiveTab(await firstUsableMethod(tabs))
      } catch (err: any) {
        if (cancelled) return
        const cached = await getOfflineCheckInSession<{ event: any; record: any; savedAt: number }>(user.userId, eventId)
        if (cached?.event && Date.now() - cached.savedAt <= 24 * 60 * 60 * 1000) {
          setEvent(cached.event)
          setExistingRecord(cached.record)
          const tabs = (cached.event.allowed_check_in_methods || []).filter((m) => m !== 'MANUAL')
          setActiveTab(await firstUsableMethod(tabs))
          const queued = await getPendingOfflineCheckIns(user.userId)
          setPendingOffline(queued.find((item) => item.eventId === eventId && item.member.id === user.userId) ?? null)
        } else {
          setHardError(friendlyErrorMessage(err))
        }
      }
    })()
    return () => { cancelled = true }
  }, [eventId, user.userId, user.email])

  const [identityRetry, setIdentityRetry] = useState(0)
  const [awaitingIdentity, setAwaitingIdentity] = useState(false)

  const submit = useCallback(async (method: 'QR' | 'PIN', payload: { qrToken?: string; pin?: string }, position) => {
    if (submitting) return
    setSubmitting(true)
    setSubmitError(null)
    setConfirming(true)  // instant transition to the success-shaped screen
    try {
      const fingerprint = await getDeviceFingerprint()
      const checkIn = {
        userId: user.userId,
        eventId,
        member: { id: user.userId, name: formatName(user), role: user.level, unitName: user.unitName },
        method, lat: position.lat, lng: position.lng, fingerprint, event, ...payload,
      }
      if (!online) {
        const queued = await enqueueOfflineCheckIn(checkIn)
        setPendingOffline(queued)
        setConfirming(false)
        return
      }
      const result = await submitCheckIn(checkIn)
      const unanswered = result.reason === 'rpc_error' && isNetworkError(result.error)
      if (!result.ok && (unanswered || result.reason === 'identity_required')) {
        const queued = await enqueueOfflineCheckIn(checkIn)
        setPendingOffline(queued)
        setConfirming(false)
      } else if (result.ok) {
        vibrateSuccess()
        setSuccess(result.record)
      } else if (HARD_FAILURE_REASONS.has(result.reason)) {
        setConfirming(false)
        setHardError(reasonText(result))
      } else {
        setConfirming(false)
        setSubmitError(reasonText(result))
      }
    } catch (err: any) {
      setConfirming(false)
      if (!online && event) {
        try {
          const fingerprint = await getDeviceFingerprint()
          const queued = await enqueueOfflineCheckIn({
            userId: user.userId,
            eventId,
            member: { id: user.userId, name: formatName(user), role: user.level, unitName: user.unitName },
            method, lat: position.lat, lng: position.lng, fingerprint, event, ...payload,
          })
          setPendingOffline(queued)
        } catch (storageErr: any) {
          setSubmitError(friendlyErrorMessage(storageErr))
        }
      } else {
        setSubmitError(friendlyErrorMessage(err))
      }
    } finally {
      setSubmitting(false)
    }
  }, [event, eventId, online, submitting, user.firstName, user.lastName, user.level, user.title, user.unitName, user.userId])

  const submitBiometric = useCallback(async (position) => {
    if (submitting) return
    setSubmitting(true)
    setSubmitError(null)
    try {
      const fingerprint = await getDeviceFingerprint()
      const challenge = await requestBiometricChallenge(eventId, fingerprint)
      if (!challenge?.ok) {
        setSubmitError(reasonText(challenge ?? { reason: 'biometric_failed' }))
        return
      }
      const fields = {
        nonce: challenge.nonce,
        event_id: eventId,
        member_id: user.userId,
        fingerprint,
        lat: coordinateText(position.lat),
        lng: coordinateText(position.lng),
      }
      const signed = await signWithBiometrics(fields, {
        title: t('checkin.biometric.promptTitle'),
        subtitle: event.name,
        cancel: t('common.cancel'),
      })
      if (signed.status === 'cancelled') return
      if (signed.status === 'failed') {
        setSubmitError(signed.message ?? t('checkin.biometric.unavailable'))
        return
      }
      setConfirming(true)
      const result = await submitBiometricCheckIn({
        ...fields,
        member_name: formatName(user),
        member_role: user.level ?? null,
        member_unit: user.unitName ?? null,
        public_key: signed.publicKey,
        signature: signed.signature,
        platform: 'android',
      })
      if (result?.ok) {
        vibrateSuccess()
        setSuccess(result.record)
      } else if (HARD_FAILURE_REASONS.has(result?.reason)) {
        setHardError(reasonText(result))
      } else {
        setSubmitError(reasonText(result ?? { reason: 'biometric_failed' }))
      }
    } catch (err: any) {
      setSubmitError(friendlyErrorMessage(err))
    } finally {
      setConfirming(false)
      setSubmitting(false)
    }
  }, [event, eventId, submitting, t, user.firstName, user.lastName, user.level, user.title, user.unitName, user.userId])

  const handleQR  = useCallback((token, position) => submit('QR',  { qrToken: token }, position), [submit])
  const handlePIN = useCallback((pin, position)   => submit('PIN', { pin },            position), [submit])

  useEffect(() => {
    if (!pendingOffline || !online) return
    let cancelled = false
    let retryTimer: ReturnType<typeof setTimeout> | undefined
    ;(async () => {
      try {
        const result = await submitCheckIn(pendingOffline)
        if (cancelled) return
        // Not a verdict on the check-in, only on the sign-in token: keep the
        // entry and try again shortly.
        const needsIdentity = !result.ok && result.reason === 'identity_required'
        setAwaitingIdentity(needsIdentity)
        if (needsIdentity) {
          retryTimer = setTimeout(() => setIdentityRetry((n) => n + 1), IDENTITY_RETRY_MS)
          return
        }
        if (result.ok) {
          await removePendingOfflineCheckIn(user.userId, pendingOffline.id)
          setPendingOffline(null)
          setSuccess(result.record)
          vibrateSuccess()
        } else if (!['rpc_error'].includes(result.reason)) {
          setSubmitError(reasonText(result))
        }
      } catch {
        // Keep the encrypted outbox entry and try again after the next reconnect.
      }
    })()
    return () => {
      cancelled = true
      clearTimeout(retryTimer)
    }
  }, [pendingOffline?.id, online, user.userId, identityRetry])


  if (hardError) {
    return (
      <CenterCard showLogout>
        <h2 className='text-lg font-semibold mb-1 text-destructive'>{t('checkin.cannotCheckInDevice')}</h2>
        <p className='text-sm m-0 text-muted-foreground'>{hardError}</p>
      </CenterCard>
    )
  }
  // Still loading event or existing-record lookup — show the form's shape
  // (header, tabs, scanner square) so the real form paints with no shift.
  if (!event || existingRecord === undefined) {
    return (
      <PageShell>
        <ScreenHeader title={t('checkin.title')} back={{ to: '/home', label: t('nav.home') }} />
        <PageMainNarrow className='py-6'>
          <Skeleton className='mb-4 h-4 w-1/2' />
          <Skeleton className='mb-5 h-11 rounded-xl' />
          <Skeleton className='mx-auto aspect-square w-full rounded-2xl' />
        </PageMainNarrow>
      </PageShell>
    )
  }

  // Time window check — client only blocks UI for events more than 1 hour
  // before start. The server is the sole timing enforcer; these checks are
  // display hints only so the user sees a meaningful message instead of
  // a cryptic error when they tap 'Check In'.
  const now = Date.now()
  const startsMs  = new Date(event.starts_at).getTime()
  const endsMs    = new Date(event.ends_at).getTime()
  const EARLY_MS  = 60 * 60 * 1000          // 1 hour — mirrors the server rule
  const showingPendingOffline = Boolean(pendingOffline && !success && !existingRecord)
  if (event.status === 'PAUSED' && !showingPendingOffline) {
    return <CenterCard><h2 className='text-lg font-semibold mb-2 text-warning'>{t('checkin.eventPaused')}</h2><p className='text-muted-foreground'>{t('checkin.eventPausedBody', { name: event.name })}</p></CenterCard>
  }
  if ((event.status === 'ENDED' || now > endsMs) && !showingPendingOffline) {
    return <CenterCard><h2 className='text-lg font-semibold mb-2 text-muted-foreground'>{t('checkin.eventEnded')}</h2><p className='text-muted-foreground'>{t('checkin.eventEndedBody', { name: event.name })}</p></CenterCard>
  }
  if (now < startsMs - EARLY_MS && !showingPendingOffline) {
    const opensAt = new Date(startsMs - EARLY_MS)
    const timeStr = opensAt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
    return <CenterCard><h2 className='text-lg font-semibold mb-2 text-muted-foreground'>{t('checkin.notOpenYet')}</h2><p className='text-muted-foreground'>{t('checkin.notOpenYetBody', { name: event.name, time: timeStr })}</p></CenterCard>
  }

  // ── Confirming: QR/PIN captured, server round-trip in flight ─────────────
  // Success-shaped screen so the eventual ✓ is a state change, not a layout
  // change. Failures fall back to the form with an inline error.
  if (confirming && !success) {
    return (
      <PageShell>
        <ScreenHeader title={event.name} back={{ to: '/home', label: t('nav.home') }} />
        <PageMainNarrow className='flex flex-col gap-4 py-8'>
          <Card>
            <CardContent className='p-6 text-center'>
              <div className='mb-3 flex justify-center'><Spinner fullPage={false} /></div>
              <h2 className='mb-1 text-xl font-bold tracking-tight text-foreground'>{t('checkin.confirming')}</h2>
              <p className='text-sm text-muted-foreground'>{event.name}</p>
              <p className='mt-1 text-xs text-muted-foreground'>{t('checkin.recordingCheckIn')}</p>
            </CardContent>
          </Card>
        </PageMainNarrow>
      </PageShell>
    )
  }

  // ── Already checked in ────────────────────────────────────────────────────
  // Use `success` (just submitted) or `existingRecord` (returning to the screen)
  const activeRecord = success || existingRecord

  if (pendingOffline && !activeRecord) {
    const pendingFailure = submitError || (pendingOffline.lastError ? reasonText({ reason: pendingOffline.lastError }) : null)
    return (
      <PageShell>
        <ScreenHeader title={event.name} back={{ to: '/home', label: t('nav.home') }} />
        <PageMainNarrow className='flex flex-col gap-4 py-8'>
          <Card>
            <CardContent className='p-6 text-center'>
              <div className='mb-3 text-4xl'>⌛</div>
              <h2 className='mb-1 text-xl font-bold tracking-tight text-foreground'>{t('checkin.offlinePendingTitle')}</h2>
              <p className='text-sm text-foreground'>{event.name}</p>
              <p className='mt-2 text-sm text-muted-foreground'>{t('checkin.offlinePendingBody')}</p>
              <Badge className='mt-4'>{t('checkin.pendingVerification')}</Badge>
            </CardContent>
          </Card>
          {awaitingIdentity && !pendingFailure && (
            <Alert className='text-center'>{reasonText({ reason: 'identity_required' })}</Alert>
          )}
          {pendingFailure && <Alert variant='destructive' className='text-center'>{pendingFailure}</Alert>}
          {online && pendingFailure && (
            <Button variant='outline' className='w-full' onClick={async () => {
              await removePendingOfflineCheckIn(user.userId, pendingOffline.id)
              setPendingOffline(null)
              setSubmitError(null)
            }}>{t('common.retry')}</Button>
          )}
          <Link to='/home' className='btn-pill btn-secondary w-full text-center no-underline'>{t('checkin.backHome')}</Link>
        </PageMainNarrow>
      </PageShell>
    )
  }

  if (activeRecord) {
    return (
      <PageShell>
        <ScreenHeader title={event.name} back={{ to: '/home', label: t('nav.home') }} />
        <PageMainNarrow className='flex flex-col gap-4 py-8'>
          <Card>
            <CardContent className='p-6 text-center'>
              <div className='mb-3 text-4xl'>✅</div>
              <h2 className='mb-1 text-xl font-bold tracking-tight text-success'>{t('checkin.checkedIn')}</h2>
              <p className='text-sm text-foreground'>{event.name}</p>
              <p className='mt-1 text-xs text-muted-foreground'>
                {event.scope_level} · {event.scope_church_name}
              </p>
              <div className='mt-4 flex flex-wrap justify-center gap-3'>
                <Badge variant='success'>{activeRecord.method || success?.method}</Badge>
              </div>
              <p className='mt-3 text-sm font-semibold text-foreground'>
                {/* submit_checkin's response omits checked_in_at — a fresh
                    submit just happened, so "now" is the accurate time. */}
                {t('checkin.checkedInAt', { time: fmt(activeRecord.checked_in_at ?? new Date().toISOString()) })}
              </p>
            </CardContent>
          </Card>

          {submitError && <Alert variant='destructive' className='text-center'>{submitError}</Alert>}

          <Link to='/home' className='btn-pill btn-secondary w-full text-center no-underline'>
            {t('checkin.backHome')}
          </Link>
        </PageMainNarrow>
      </PageShell>
    )
  }

  return (
    <GeofenceGuard event={event} initialPosition={initialPosition}>
      {(position) => (
        <PageShell>
          <LocationPreWarmer />
          <ScreenHeader title={event.name} back={{ to: '/home', label: t('nav.home') }} />
          <PageMainNarrow className='py-6'>
            <p className='section-heading mb-4'>{event.scope_level} · {event.scope_church_name}</p>
            {submitError && activeTab === 'QR' && <Alert variant='destructive' className='mb-4 text-center'>{submitError}</Alert>}

            {event.allowed_check_in_methods.filter((m) => m !== 'MANUAL').length > 1 && (
              <TabPillGlide
                className='mb-5'
                ariaLabel='Check-in method'
                value={activeTab}
                onChange={(m) => { setActiveTab(m); setSubmitError(null) }}
                options={event.allowed_check_in_methods
                  .filter((m) => m !== 'MANUAL')
                  .map((m) => ({ value: m, label: t(`common.method.${m}`) }))}
              />
            )}

            {activeTab === 'QR' && (
              <div className='flex flex-col gap-3'>
                <p className='text-sm text-center text-muted-foreground'>
                  {t('checkin.qrHint')}
                </p>
                <QRScanner onDecode={(token) => handleQR(token, position)} onError={() => {}} />
                {submitting && <p className='text-xs text-center text-muted-foreground'>{t('checkin.submitting')}</p>}
              </div>
            )}

            {activeTab === 'PIN' && (
              <div className='flex flex-col gap-4'>
                <RotatingPinDisplay event={event} position={position} />
                <PinEntry
                  disabled={submitting}
                  hint={t('checkin.pinHint')}
                  onSubmit={(pin) => handlePIN(pin, position)}
                />
              </div>
            )}

            {activeTab === 'BIOMETRIC' && (
              <BiometricPanel online={online} submitting={submitting} onConfirm={() => submitBiometric(position)} />
            )}

            {submitError && activeTab !== 'QR' && <Alert variant='destructive' className='mt-4 text-center'>{submitError}</Alert>}

          </PageMainNarrow>
        </PageShell>
      )}
    </GeofenceGuard>
  )
}

/** The first method this device can use, so nobody opens on one that only the app supports. */
async function firstUsableMethod(methods: string[]): Promise<string | null> {
  if (methods[0] !== 'BIOMETRIC' || methods.length === 1) return methods[0] ?? null
  return (await biometricSupport()) === 'ready' ? methods[0] : methods[1]
}

function BiometricPanel({ online, submitting, onConfirm }: { online: boolean; submitting: boolean; onConfirm: () => void }) {
  const { t } = useTranslation()
  const [support, setSupport] = useState<BiometricSupport | null>(null)
  useEffect(() => { void biometricSupport().then(setSupport) }, [])
  if (!support) return null
  const blocked = support === 'app_only' ? 'checkin.biometric.appOnly'
    : support === 'not_set_up' ? 'checkin.biometric.notSetUp'
    : !online ? 'checkin.biometric.needsInternet' : null
  if (blocked) return <Alert className='text-center'>{t(blocked)}</Alert>
  return (
    <div className='flex flex-col gap-4'>
      <p className='text-center text-sm text-muted-foreground'>{t('checkin.biometric.hint')}</p>
      <BiometricFirstUseNote />
      <Button type='button' size='lg' className='w-full' disabled={submitting} onClick={onConfirm}>
        {t('checkin.biometric.submit')}
      </Button>
    </div>
  )
}

function fmt(iso: string | null) {
  if (!iso) return '—'
  return new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
}

function reasonText(result) {
  switch (result.reason) {
    case 'outside_fence':        return i18n.t('checkin.reasons.outsideFence')
    case 'invalid_qr_token':     return i18n.t('checkin.reasons.invalidQrToken')
    case 'qr_expired':           return i18n.t('checkin.reasons.qrExpired')
    case 'missing_qr_token':     return i18n.t('checkin.reasons.missingQrToken')
    case 'missing_pin':          return i18n.t('checkin.reasons.missingPin')
    case 'wrong_pin':            return result.attempts_left == null
      ? i18n.t('checkin.reasons.wrongPinRetry')
      : i18n.t('checkin.reasons.wrongPin', { count: result.attempts_left })
    case 'locked_out':           return i18n.t('checkin.reasons.lockedOut', { time: new Date(result.lockout_until).toLocaleTimeString() })
    case 'pin_not_set':          return i18n.t('checkin.reasons.pinNotSet')
    case 'event_paused':         return i18n.t('checkin.reasons.eventPaused')
    case 'event_ended':          return i18n.t('checkin.reasons.eventEnded')
    case 'not_started':          return result.opens_at
                                   ? i18n.t('checkin.reasons.notStartedAt', { time: new Date(result.opens_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) })
                                   : i18n.t('checkin.reasons.notStarted')
    case 'role_not_allowed':
    case 'not_eligible':         return i18n.t('checkin.reasons.notEligible')
    case 'method_not_allowed':   return i18n.t('checkin.reasons.methodNotAllowed')
    case 'event_not_active':     return i18n.t('checkin.reasons.eventNotActive', { status: result.status?.toLowerCase() || 'not active' })
    case 'event_not_found':      return i18n.t('checkin.eventNotFound')
    case 'device_already_used':
      return result.claimed_by_name
        ? i18n.t('checkin.reasons.deviceUsedBy', { name: result.claimed_by_name })
        : i18n.t('checkin.reasons.deviceAlreadyUsed')
    case 'biometric_expired':
    case 'biometric_required':   return i18n.t('checkin.reasons.biometricExpired')
    case 'biometric_failed':     return i18n.t('checkin.reasons.biometricFailed')
    case 'biometric_other_member': return i18n.t('checkin.reasons.biometricOtherMember')
    case 'identity_required':    return i18n.t('checkin.reasons.identityRequired')
    case 'identity_mismatch':    return i18n.t('checkin.reasons.identityMismatch')
    case 'already_checked_in':   return i18n.t('checkin.reasons.alreadyCheckedIn')
    case 'unsupported_method':   return i18n.t('checkin.reasons.unsupportedMethod')
    case 'server_error':         return friendlyErrorMessage(result.detail, i18n.t('checkin.reasons.serverError'))
    case 'rpc_error':
    case 'db_error':             return friendlyErrorMessage(result.error, i18n.t('checkin.reasons.serverError'))
    default:                     return result.reason || i18n.t('checkin.reasons.failed')
  }
}

/**
 * Centred status card. By default renders a "Back to Home" link so users
 * never land in a dead-end state (e.g. paused event, expired QR/PIN).
 *
 * Pass `showLogout` for hard failures where Home isn't the right exit —
 * e.g. "device blocked by another user" needs the current user to sign out
 * so a different account (or a freshly cleared device) can check in.
 */
function CenterCard({
  children,
  showLogout = false,
}: {
  children: React.ReactNode
  showLogout?: boolean
}) {
  const { t } = useTranslation()
  function handleLogout() {
    logout()
    window.location.assign('/')
  }
  return (
    <LayoutCenterCard>
      <div className='flex flex-col gap-4'>
        {children}
        {showLogout ? (
          <Button type='button' variant='outline' className='w-full border-destructive text-destructive' onClick={handleLogout}>
            {t('nav.logOut')}
          </Button>
        ) : (
          <Link to='/home' className='btn-pill btn-secondary w-full text-center no-underline'>
            {t('checkin.backHome')}
          </Link>
        )}
      </div>
    </LayoutCenterCard>
  )
}
