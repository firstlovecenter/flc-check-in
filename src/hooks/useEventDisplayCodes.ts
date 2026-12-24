// The rotating QR and PIN for an event, for screens that genuinely show them.
//
// The server hands out about two minutes of ready-made codes at a time, never
// the secret they come from, so a copied response is worthless soon after.

import { useEffect, useState } from 'react'
import {
  getEventDisplayCodes, type DisplayCode, type EventDisplayCodes,
} from '../utils/supabaseCheckins'

const QR_WINDOW_SEC = 60
const PIN_WINDOW_SEC = 15
// Shortest cover from one fetch: 60s of QR. Randomised so that a full venue does
// not ask for new codes in the same second.
const refetchDelayMs = () => 40_000 + Math.random() * 12_000
const RETRY_MS = 5_000

interface Options { token?: string; lat?: number; lng?: number }

const codeFor = (codes: DisplayCode[], nowSec: number, windowSec: number) =>
  codes.find((c) => c.bucket === Math.floor(nowSec / windowSec))?.value ?? null

export function useEventDisplayCodes(eventId: string, { token, lat, lng }: Options = {}) {
  const [codes, setCodes] = useState<(EventDisplayCodes & { clockOffsetMs: number }) | null>(null)
  /** Why there are no codes: a server reason, or 'unreachable'. */
  const [reason, setReason] = useState<string | null>(null)
  const [, setTick] = useState(0)

  useEffect(() => {
    let latest = 0 // a newer request, or unmounting, makes older answers stale
    let timer: ReturnType<typeof setTimeout> | undefined
    let last: EventDisplayCodes | null = null

    const load = async () => {
      clearTimeout(timer)
      const request = ++latest
      let delay = refetchDelayMs()
      try {
        const res = await getEventDisplayCodes(eventId, { token, lat, lng })
        if (request !== latest) return
        if (res.ok === true) {
          last = res
          setCodes({ ...res, clockOffsetMs: res.serverTime * 1000 - Date.now() })
          setReason(null)
        } else {
          last = null
          setCodes(null)
          setReason(res.reason)
        }
      } catch {
        if (request !== latest) return
        delay = RETRY_MS + Math.random() * RETRY_MS
        // Codes already on screen stay up until they run out.
        if (!last) setReason('unreachable')
      }
      timer = setTimeout(load, delay)
    }
    // Browsers pause timers in hidden tabs, so catch up on return.
    const onVisible = () => { if (document.visibilityState === 'visible') void load() }

    void load()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      latest = -1
      clearTimeout(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [eventId, token, lat, lng])

  useEffect(() => {
    const id = setInterval(() => setTick((n) => n + 1), 1000)
    return () => clearInterval(id)
  }, [])

  const nowSec = (Date.now() + (codes?.clockOffsetMs ?? 0)) / 1000
  return {
    qr: codes ? codeFor(codes.qr, nowSec, QR_WINDOW_SEC) : null,
    pin: codes ? codeFor(codes.pin, nowSec, PIN_WINDOW_SEC) : null,
    secsLeft: PIN_WINDOW_SEC - (Math.floor(nowSec) % PIN_WINDOW_SEC),
    event: codes?.event ?? null,
    reason,
  }
}
