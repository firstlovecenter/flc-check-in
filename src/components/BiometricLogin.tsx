import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { loginWithCredentials, logout } from '../utils/auth'
import {
  canUseBiometricLogin, declineBiometricLogin, isBiometricLoginOn, loadCredentials, LOCK_AFTER_MS,
  signedInEmail, turnOffBiometricLogin, turnOnBiometricLogin, unlockApp, type Credentials,
} from '../utils/biometricLogin'
import { friendlyErrorMessage } from '../utils/network'
import { Alert } from './ui/alert'
import { Button } from './ui/button'
import { Input } from './ui/input'
import { Label } from './ui/label'
import { Modal } from './ui/modal'
import { ActionTile } from './ui/PoimenPrimitives'

const shouldLock = () => isBiometricLoginOn() && !!localStorage.getItem('accessToken')

/** Covers the Android app at launch, and after five minutes away, until the phone's owner is confirmed. */
export function BiometricLock({ children }: { children: ReactNode }) {
  const [locked, setLocked] = useState(shouldLock)
  const [opened, setOpened] = useState(!locked)
  useEffect(() => {
    let hiddenAt = 0
    const onChange = () => {
      if (document.visibilityState === 'hidden') hiddenAt = Date.now()
      else if (hiddenAt && Date.now() - hiddenAt >= LOCK_AFTER_MS && shouldLock()) setLocked(true)
    }
    document.addEventListener('visibilitychange', onChange)
    return () => document.removeEventListener('visibilitychange', onChange)
  }, [])
  const open = useCallback(() => { setLocked(false); setOpened(true) }, [])
  return (
    <>
      {/* Kept mounted behind a later lock, so nothing being typed is lost. */}
      {opened && <div className='contents' inert={locked}>{children}</div>}
      {locked && <LockScreen onOpen={open} />}
    </>
  )
}

function LockScreen({ onOpen }: { onOpen: () => void }) {
  const { t } = useTranslation()
  const [problem, setProblem] = useState('')
  const asked = useRef(false)
  const unlock = useCallback(async () => {
    setProblem('')
    const result = await unlockApp()
    if (result === null) onOpen()
    else setProblem(result)
  }, [onOpen])
  useEffect(() => {
    if (asked.current) return
    asked.current = true
    void unlock()
  }, [unlock])
  return (
    <div className='fixed inset-0 z-[100] flex flex-col items-center justify-center gap-4 bg-background px-7 text-center'>
      <span className='text-primary'><FingerprintIcon size={56} /></span>
      <h1 className='m-0 text-2xl font-bold text-foreground'>{t('auth.quick.locked')}</h1>
      {problem && <Alert variant='destructive' className='max-w-sm'>{problem}</Alert>}
      <Button type='button' size='lg' className='w-full max-w-sm' onClick={() => void unlock()}>{t('auth.quick.unlock')}</Button>
      <Button type='button' variant='ghost' onClick={() => { logout(); window.location.replace('/') }}>{t('auth.quick.usePassword')}</Button>
    </div>
  )
}

/** On the sign-in screen, once it has been turned on. */
export function BiometricLoginButton({ disabled, onProblem, onCredentials }: {
  disabled: boolean; onProblem: (message: string) => void; onCredentials: (saved: Credentials) => void
}) {
  const { t } = useTranslation()
  if (!isBiometricLoginOn()) return null
  async function start() {
    onProblem('')
    const result = await loadCredentials()
    if ('credentials' in result) onCredentials(result.credentials)
    else onProblem(result.problem)
  }
  return (
    <Button type='button' variant='outline' className='min-h-11 w-full' disabled={disabled} onClick={() => void start()}>
      <FingerprintIcon size={18} />
      {t('auth.quick.button')}
    </Button>
  )
}

/** Offered once after a password sign-in. */
export function BiometricLoginOffer({ offer }: { offer: Credentials }) {
  const { t } = useTranslation()
  const [problem, setProblem] = useState('')
  return (
    <Modal open onClose={declineBiometricLogin} className='max-w-sm'>
      <div className='flex flex-col items-center gap-4 text-center'>
        <span className='text-primary'><FingerprintIcon size={48} /></span>
        <h2 className='m-0 text-lg font-bold text-foreground'>{t('auth.quick.offerTitle')}</h2>
        <p className='m-0 text-sm text-muted-foreground'>{t('auth.quick.offerBody')}</p>
        {problem && <Alert variant='destructive'>{problem}</Alert>}
        <Button type='button' size='lg' className='w-full' onClick={async () => setProblem(await turnOnBiometricLogin(offer) ?? '')}>
          {t('auth.quick.turnOn')}
        </Button>
        <Button type='button' variant='ghost' className='w-full' onClick={declineBiometricLogin}>{t('auth.quick.notNow')}</Button>
      </div>
    </Modal>
  )
}

/** Row in the profile. Nothing on the website or on phones without a strong enough sensor. */
export function BiometricLoginRow() {
  const { t } = useTranslation()
  const [on, setOn] = useState(isBiometricLoginOn)
  const [available, setAvailable] = useState(on)
  const [open, setOpen] = useState(false)
  const close = useCallback(() => setOpen(false), [])
  useEffect(() => { void canUseBiometricLogin().then((can) => setAvailable((was) => was || can)) }, [])
  if (!available) return null
  const done = () => { setOn(isBiometricLoginOn()); close() }
  return (
    <>
      <ActionTile
        title={t('auth.quick.row')}
        subtitle={t(on ? 'auth.quick.on' : 'auth.quick.off')}
        onClick={() => setOpen(true)}
        icon={<FingerprintIcon size={18} />}
      />
      {open && (on ? <TurnOffModal onDismiss={close} onDone={done} /> : <TurnOnModal onDismiss={close} onDone={done} />)}
    </>
  )
}

function TurnOffModal({ onDismiss, onDone }: { onDismiss: () => void; onDone: () => void }) {
  const { t } = useTranslation()
  return (
    <Modal open onClose={onDismiss} className='max-w-sm'>
      <div className='flex flex-col items-center gap-4 text-center'>
        <h2 className='m-0 text-lg font-bold text-foreground'>{t('auth.quick.turnOffTitle')}</h2>
        <p className='m-0 text-sm text-muted-foreground'>{t('auth.quick.turnOffBody')}</p>
        <Button type='button' variant='destructive' size='lg' className='w-full' onClick={() => { turnOffBiometricLogin(); onDone() }}>
          {t('auth.quick.turnOff')}
        </Button>
        <Button type='button' variant='ghost' className='w-full' onClick={onDismiss}>{t('common.cancel')}</Button>
      </div>
    </Modal>
  )
}

function TurnOnModal({ onDismiss, onDone }: { onDismiss: () => void; onDone: () => void }) {
  const { t } = useTranslation()
  const [password, setPassword] = useState('')
  const [problem, setProblem] = useState('')
  const [busy, setBusy] = useState(false)
  async function submit(event: FormEvent) {
    event.preventDefault()
    if (busy || !password) return
    setBusy(true)
    setProblem('')
    const credentials = { email: signedInEmail(), password }
    try {
      await loginWithCredentials(credentials.email, password) // Never save a password that doesn't work.
      const result = await turnOnBiometricLogin(credentials)
      if (result === null) onDone()
      else setProblem(result)
    } catch (error) {
      setProblem(friendlyErrorMessage(error, t('auth.signIn.genericError')))
    } finally {
      setBusy(false)
    }
  }
  return (
    <Modal open onClose={onDismiss} className='max-w-sm'>
      <form onSubmit={submit} className='flex flex-col gap-4'>
        <h2 className='m-0 text-center text-lg font-bold text-foreground'>{t('auth.quick.row')}</h2>
        <p className='m-0 text-center text-sm text-muted-foreground'>{t('auth.quick.askPassword')}</p>
        <div className='space-y-1.5'>
          <Label htmlFor='quick-password'>{t('auth.signIn.passwordLabel')}</Label>
          <Input
            id='quick-password' type='password' autoComplete='current-password' enterKeyHint='done' autoCapitalize='none'
            value={password} onChange={(event) => setPassword(event.target.value)} disabled={busy}
          />
        </div>
        {problem && <Alert variant='destructive'>{problem}</Alert>}
        <Button type='submit' size='lg' className='w-full' disabled={busy || !password}>{t('auth.quick.turnOn')}</Button>
        <Button type='button' variant='ghost' className='w-full' onClick={onDismiss}>{t('common.cancel')}</Button>
      </form>
    </Modal>
  )
}

function FingerprintIcon({ size }: { size: number }) {
  return (
    <svg viewBox='0 0 24 24' width={size} height={size} fill='none' stroke='currentColor' strokeWidth='1.8' strokeLinecap='round' aria-hidden>
      <path d='M5 8a8 8 0 0 1 14 0M4 13a8 8 0 0 1 16 0v2M8 20a13 13 0 0 1-1-6 5 5 0 0 1 10 0c0 2 .3 3.5 1 5M12 13v2c0 2 .4 4 1.2 6' />
    </svg>
  )
}
