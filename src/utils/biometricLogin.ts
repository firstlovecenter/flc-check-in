import { useSyncExternalStore } from 'react'
import { Capacitor, registerPlugin } from '@capacitor/core'
import i18n from '../lib/i18n'
import { decodeJWT, isTokenExpired, loginWithCredentials } from './auth'

// Sign-in with the phone's own fingerprint or face unlock, in the Android app only. The native side
// (BiometricLoginPlugin.java) keeps the sign-in details behind a match. Not related to face check-in.

interface Prompt { title: string; subtitle: string; cancel: string }
interface BiometricLoginPlugin {
  isAvailable(): Promise<{ available: boolean }>
  save(options: Prompt & { secret: string }): Promise<void>
  load(options: Prompt): Promise<{ secret: string }>
  clear(): Promise<void>
}
const plugin = registerPlugin<BiometricLoginPlugin>('BiometricLogin')

export interface Credentials { email: string; password: string }
/** null when done, '' when the person cancelled, otherwise what went wrong. */
export type Problem = string | null

const OWNER_KEY = 'flc:biometricLogin'
const DECLINED_KEY = 'flc:biometricLoginDeclined'
export const LOCK_AFTER_MS = 5 * 60_000

const normalise = (email: string) => email.trim().toLowerCase()
const isApp = () => Capacitor.isNativePlatform() && Capacitor.isPluginAvailable('BiometricLogin')

export const isBiometricLoginOn = () => isApp() && !!localStorage.getItem(OWNER_KEY)

export async function canUseBiometricLogin(): Promise<boolean> {
  return isApp() && (await plugin.isAvailable().catch(() => ({ available: false }))).available
}

const prompt = (title: string): Prompt => ({
  title: i18n.t(title), subtitle: i18n.t('auth.quick.promptSubtitle'), cancel: i18n.t('common.cancel'),
})

function problemOf(error: any): string {
  if (error?.code === 'CANCELLED') return ''
  if (error?.code === 'CHANGED') {
    turnOffBiometricLogin()
    return i18n.t('auth.quick.changed')
  }
  return error?.code === 'FAILED' && error.message ? error.message : i18n.t('auth.quick.unavailable')
}

export async function turnOnBiometricLogin(credentials: Credentials): Promise<Problem> {
  try {
    await plugin.save({ secret: JSON.stringify(credentials), ...prompt('auth.quick.turnOnTitle') })
  } catch (error) {
    return problemOf(error)
  }
  localStorage.setItem(OWNER_KEY, normalise(credentials.email))
  localStorage.removeItem(DECLINED_KEY)
  setOffer(null)
  return null
}

export function turnOffBiometricLogin() {
  localStorage.removeItem(OWNER_KEY)
  if (isApp()) plugin.clear().catch(() => {})
}

/** Asks for the fingerprint or face, then hands back the saved sign-in details. */
export async function loadCredentials(): Promise<{ credentials: Credentials } | { problem: string }> {
  try {
    return { credentials: JSON.parse((await plugin.load(prompt('auth.quick.unlockTitle'))).secret) }
  } catch (error) {
    return { problem: problemOf(error) }
  }
}

/** Opens a locked app. Also renews a session that ran out meanwhile. */
export async function unlockApp(): Promise<Problem> {
  const result = await loadCredentials()
  if ('problem' in result) return result.problem
  const token = localStorage.getItem('accessToken')
  if (token && isTokenExpired(token)) {
    // RequireAuth has its own retry and sign-in paths if this fails.
    await loginWithCredentials(result.credentials.email, result.credentials.password).catch(() => {})
  }
  return null
}

export const signedInEmail = (): string => decodeJWT(localStorage.getItem('accessToken') || '')?.email ?? ''

// Offered once after a password sign-in. The details wait in memory only.
let offer: Credentials | null = null
const listeners = new Set<() => void>()
function setOffer(next: Credentials | null) {
  offer = next
  listeners.forEach((notify) => notify())
}
export const useBiometricLoginOffer = () => useSyncExternalStore(
  (notify) => { listeners.add(notify); return () => { listeners.delete(notify) } },
  () => offer,
)
export function declineBiometricLogin() {
  if (offer) localStorage.setItem(DECLINED_KEY, normalise(offer.email))
  setOffer(null)
}

/** Call after someone typed their password and got in. */
export async function passwordSignInSucceeded(credentials: Credentials) {
  if (!isApp()) return
  setOffer(null)
  const owner = normalise(credentials.email)
  if (localStorage.getItem(OWNER_KEY) !== owner) turnOffBiometricLogin() // Someone else's details.
  if (!isBiometricLoginOn() && localStorage.getItem(DECLINED_KEY) !== owner && await canUseBiometricLogin()) setOffer(credentials)
}
