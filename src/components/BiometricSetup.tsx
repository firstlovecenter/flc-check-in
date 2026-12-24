import { useCallback, useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { getCurrentUser } from '../utils/auth'
import { BIOMETRIC_SETUP_SKIPPED_KEY, biometricSetupStatus, biometricSetupStatusAfterSignIn, biometricSupport, setUpBiometrics, type BiometricSupport } from '../utils/biometricCheckIn'
import type { BiometricStatus } from '../utils/supabaseCheckins'
import { Alert } from './ui/alert'
import { Button } from './ui/button'
import { Modal } from './ui/modal'
import { ActionTile } from './ui/PoimenPrimitives'

const canSetUp = (s: BiometricStatus | null) => !!s && !s.registered && !s.other_member

/** Offers biometric check-in as soon as someone signs in on a phone that isn't set up yet. */
export function BiometricSetupPrompt() {
  const { t } = useTranslation()
  const userId = getCurrentUser()?.userId ?? ''
  const [skipped, setSkipped] = useState(() => localStorage.getItem(BIOMETRIC_SETUP_SKIPPED_KEY) === userId)
  const [status, setStatus] = useState<BiometricStatus | null>(null)
  useEffect(() => {
    if (skipped) return
    let cancelled = false
    biometricSetupStatusAfterSignIn(() => cancelled).then((s) => { if (!cancelled) setStatus(s) }).catch(() => {})
    return () => { cancelled = true }
  }, [skipped])
  const skip = useCallback(() => {
    localStorage.setItem(BIOMETRIC_SETUP_SKIPPED_KEY, userId)
    setSkipped(true)
  }, [userId])
  if (skipped || !status || !canSetUp(status)) return null
  return <SetupModal status={status} dismissLabel={t('biometricSetup.notNow')} onDismiss={skip} onDone={() => setStatus(null)} />
}

/** Row in the profile's Profile Setup card. Always there, and says why when it can't be used. */
export function BiometricSetupRow() {
  const { t } = useTranslation()
  const [support, setSupport] = useState<BiometricSupport | null>(null)
  const [status, setStatus] = useState<BiometricStatus | null>(null)
  const [checking, setChecking] = useState(true)
  const [open, setOpen] = useState(false)
  const close = useCallback(() => setOpen(false), [])
  const load = useCallback(async () => {
    setChecking(true)
    setSupport(await biometricSupport())
    setStatus(await biometricSetupStatus().catch(() => null))
    setChecking(false)
  }, [])
  useEffect(() => { void load() }, [load])

  const subtitle = support === 'app_only' ? 'biometricSetup.appOnly'
    : support === 'not_set_up' ? 'biometricSetup.phoneNotReady'
      : status?.registered ? 'biometricSetup.ready'
        : status?.other_member ? 'biometricSetup.otherMember'
          : status ? 'biometricSetup.offer'
            : checking ? 'biometricSetup.checking' : 'biometricSetup.retry'
  const canRetry = support === 'ready' && !status && !checking
  return (
    <>
      <ActionTile
        title={t('biometricSetup.row')}
        subtitle={t(subtitle)}
        onClick={canSetUp(status) ? () => setOpen(true) : canRetry ? () => { void load() } : undefined}
        showChevron={canSetUp(status)}
        icon={<FingerprintIcon size={18} />}
      />
      {open && status && (
        <SetupModal
          status={status}
          dismissLabel={t('common.cancel')}
          onDismiss={close}
          onDone={() => { setStatus({ registered: true, other_phone: false, other_member: false }); close() }}
        />
      )}
    </>
  )
}

function SetupModal({ status, dismissLabel, onDismiss, onDone }: {
  status: BiometricStatus
  dismissLabel: string
  onDismiss: () => void
  onDone: () => void
}) {
  const { t } = useTranslation()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function setUp() {
    const user = getCurrentUser()
    if (!user) return
    setBusy(true)
    setError('')
    const result = await setUpBiometrics(user.userId, {
      title: t('biometricSetup.title'), subtitle: t('checkin.biometric.promptTitle'), cancel: t('common.cancel'),
    }).catch(() => ({ status: 'failed' as const, reason: undefined, message: undefined }))
    setBusy(false)
    if (result.status === 'done') onDone()
    else if (result.status === 'failed') setError(result.message ?? t(reasonKey(result.reason)))
  }

  return (
    <Modal open onClose={onDismiss} className='max-w-sm'>
      <div className='flex flex-col items-center gap-4 text-center'>
        <span className='text-primary'><FingerprintIcon size={48} /></span>
        <h2 className='m-0 text-lg font-bold text-foreground'>{t('biometricSetup.title')}</h2>
        <p className='m-0 text-sm text-muted-foreground'>{t('biometricSetup.body')}</p>
        {status.other_phone && <Alert>{t('biometricSetup.replaces')}</Alert>}
        {error && <Alert variant='destructive'>{error}</Alert>}
        <Button type='button' size='lg' className='w-full' disabled={busy} onClick={setUp}>{t('biometricSetup.setUp')}</Button>
        <Button type='button' variant='ghost' className='w-full' onClick={onDismiss}>{dismissLabel}</Button>
      </div>
    </Modal>
  )
}

function reasonKey(reason?: string): string {
  switch (reason) {
    case 'biometric_other_member': return 'biometricSetup.otherMember'
    case 'biometric_expired': return 'checkin.reasons.biometricExpired'
    case 'biometric_failed': return 'checkin.reasons.biometricFailed'
    case 'identity_required':
    case 'identity_mismatch': return 'checkin.reasons.identityRequired'
    default: return 'biometricSetup.failed'
  }
}

/** Shown at check-in when this phone isn't set up yet, since the same scan sets it up. */
export function BiometricFirstUseNote() {
  const { t } = useTranslation()
  const [status, setStatus] = useState<BiometricStatus | null>(null)
  useEffect(() => {
    let cancelled = false
    biometricSetupStatus().then((s) => { if (!cancelled) setStatus(s) }).catch(() => {})
    return () => { cancelled = true }
  }, [])
  return canSetUp(status) ? <Alert className='text-center'>{t('biometricSetup.firstUse')}</Alert> : null
}

function FingerprintIcon({ size }: { size: number }) {
  return (
    <svg viewBox='0 0 24 24' width={size} height={size} fill='none' stroke='currentColor' strokeWidth='1.8' strokeLinecap='round' aria-hidden>
      <path d='M5 8a8 8 0 0 1 14 0M4 13a8 8 0 0 1 16 0v2M8 20a13 13 0 0 1-1-6 5 5 0 0 1 10 0c0 2 .3 3.5 1 5M12 13v2c0 2 .4 4 1.2 6' />
    </svg>
  )
}
