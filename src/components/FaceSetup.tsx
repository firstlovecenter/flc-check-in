import { useCallback, useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { getCurrentUser } from '../utils/auth'
import { faceReasonKey, FACE_SETUP_SKIPPED_KEY, isFaceSetUpAfterSignIn } from '../utils/faceCheckIn'
import { deleteFace, enrolFace, isFaceSetUp } from '../utils/supabaseCheckins'
import FaceCapture from './FaceCapture'
import { Alert } from './ui/alert'
import { Button } from './ui/button'
import { Modal } from './ui/modal'
import { ActionTile } from './ui/PoimenPrimitives'

/** Offers face check-in as soon as someone signs in without a saved face. */
export function FaceSetupPrompt() {
  const { t } = useTranslation()
  const userId = getCurrentUser()?.userId ?? ''
  const [skipped, setSkipped] = useState(() => localStorage.getItem(FACE_SETUP_SKIPPED_KEY) === userId)
  const [needed, setNeeded] = useState(false)
  useEffect(() => {
    if (skipped) return
    let cancelled = false
    void isFaceSetUpAfterSignIn(() => cancelled).then((done) => { if (!cancelled) setNeeded(done === false) })
    return () => { cancelled = true }
  }, [skipped])
  if (skipped || !needed) return null
  const skip = () => {
    localStorage.setItem(FACE_SETUP_SKIPPED_KEY, userId)
    setSkipped(true)
  }
  return <SetupModal dismissLabel={t('face.setup.notNow')} onDismiss={skip} onDone={() => setNeeded(false)} />
}

/** Row in the profile's Profile Setup card. */
export function FaceSetupRow() {
  const { t } = useTranslation()
  /** undefined while checking, null when the server can't say. */
  const [saved, setSaved] = useState<boolean | null | undefined>(undefined)
  const [open, setOpen] = useState(false)
  const close = useCallback(() => setOpen(false), [])
  const load = useCallback(async () => {
    setSaved(undefined)
    setSaved(await isFaceSetUp().catch(() => null))
  }, [])
  useEffect(() => { void load() }, [load])
  const subtitle = saved ? 'ready' : saved === false ? 'offer' : saved === null ? 'retry' : 'checking'
  return (
    <>
      <ActionTile
        title={t('face.setup.row')}
        subtitle={t(`face.setup.${subtitle}`)}
        onClick={saved === undefined ? undefined : saved === null ? () => { void load() } : () => setOpen(true)}
        showChevron={saved != null}
        icon={<FaceIcon size={18} />}
      />
      {open && saved === false && (
        <SetupModal dismissLabel={t('common.cancel')} onDismiss={close} onDone={() => { setSaved(true); close() }} />
      )}
      {open && saved && <DeleteModal onDismiss={close} onDone={() => { setSaved(false); close() }} />}
    </>
  )
}

function SetupModal({ dismissLabel, onDismiss, onDone }: { dismissLabel: string; onDismiss: () => void; onDone: () => void }) {
  const { t } = useTranslation()
  const [scanning, setScanning] = useState(false)
  return (
    <Modal open onClose={onDismiss} className='max-w-sm'>
      <div className='flex flex-col items-center gap-4 text-center'>
        <h2 className='m-0 text-lg font-bold text-foreground'>{t('face.setup.title')}</h2>
        {scanning ? <FaceEnrolment onDone={onDone} /> : (
          <>
            <span className='text-primary'><FaceIcon size={48} /></span>
            <FaceConsent onAgree={() => setScanning(true)} />
          </>
        )}
        <Button type='button' variant='ghost' className='w-full' onClick={onDismiss}>{dismissLabel}</Button>
      </div>
    </Modal>
  )
}

/** What is stored and why, before the camera opens. */
export function FaceConsent({ onAgree }: { onAgree: () => void }) {
  const { t } = useTranslation()
  return (
    <>
      <p className='m-0 text-sm text-muted-foreground'>{t('face.setup.body')}</p>
      <p className='m-0 text-sm text-muted-foreground'>{t('face.setup.consent')}</p>
      <Button type='button' size='lg' className='w-full' onClick={onAgree}>{t('face.setup.agree')}</Button>
    </>
  )
}

/** Only shown after FaceConsent. */
export function FaceEnrolment({ onDone }: { onDone: () => void }) {
  const { t } = useTranslation()
  return (
    <FaceCapture
      mode='enrol'
      onScan={async (templates) => {
        const result = await enrolFace(templates)
        if (!result?.ok) return { ok: false, message: t(faceReasonKey(result?.reason) ?? 'face.setup.failed') }
        onDone()
        return { ok: true, message: t('face.setup.ready') }
      }}
    />
  )
}

function DeleteModal({ onDismiss, onDone }: { onDismiss: () => void; onDone: () => void }) {
  const { t } = useTranslation()
  const [busy, setBusy] = useState(false)
  const [failed, setFailed] = useState(false)
  async function remove() {
    setBusy(true)
    const result = await deleteFace().catch(() => null)
    setBusy(false)
    if (result?.ok) onDone()
    else setFailed(true)
  }
  return (
    <Modal open onClose={onDismiss} className='max-w-sm'>
      <div className='flex flex-col items-center gap-4 text-center'>
        <h2 className='m-0 text-lg font-bold text-foreground'>{t('face.setup.deleteTitle')}</h2>
        <p className='m-0 text-sm text-muted-foreground'>{t('face.setup.deleteBody')}</p>
        {failed && <Alert variant='destructive'>{t('face.setup.deleteFailed')}</Alert>}
        <Button type='button' variant='destructive' size='lg' className='w-full' disabled={busy} onClick={remove}>{t('face.setup.delete')}</Button>
        <Button type='button' variant='ghost' className='w-full' onClick={onDismiss}>{t('common.cancel')}</Button>
      </div>
    </Modal>
  )
}

export function FaceIcon({ size }: { size: number }) {
  return (
    <svg viewBox='0 0 24 24' width={size} height={size} fill='none' stroke='currentColor' strokeWidth='1.8' strokeLinecap='round' aria-hidden>
      <path d='M3 8V5a2 2 0 0 1 2-2h3M16 3h3a2 2 0 0 1 2 2v3M21 16v3a2 2 0 0 1-2 2h-3M8 21H5a2 2 0 0 1-2-2v-3M9 9v1M15 9v1M12 9v4h-1M9 16a4 4 0 0 0 6 0' />
    </svg>
  )
}
