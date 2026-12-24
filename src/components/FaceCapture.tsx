import { useEffect, useRef } from 'react'
import { useTranslation } from 'react-i18next'
import type { FaceText, ScanReply } from '../face/capture'
import type { ScanMode } from '../face/scan'
import { FACE_TEXT_EN } from '../face/text'

type Props = {
  mode: ScanMode
  repeat?: boolean
  onScan(templates: number[][]): Promise<ScanReply | null>
}

/** Camera view for a face scan. The scanner itself is only downloaded when this is shown. */
export default function FaceCapture({ mode, repeat, onScan }: Props) {
  const { t } = useTranslation()
  const host = useRef<HTMLDivElement>(null)
  const latest = useRef(onScan)
  useEffect(() => { latest.current = onScan }, [onScan])
  useEffect(() => {
    let stop = () => {}
    let cancelled = false
    const text = Object.fromEntries(Object.keys(FACE_TEXT_EN).map((key) => [key, t(`face.scan.${key}`)])) as FaceText
    import('../face/capture').then(({ mountFaceCapture }) => {
      if (!cancelled && host.current) stop = mountFaceCapture(host.current, { mode, repeat, text, onScan: (s) => latest.current(s) })
    }).catch(() => { if (host.current) host.current.textContent = text.loadFailed })
    return () => { cancelled = true; stop() }
  }, [mode, repeat, t])
  return <div ref={host} className='text-foreground' />
}
