import { Capacitor, registerPlugin } from '@capacitor/core'
import { enrolmentFields, signedMessage, type SignedFields } from '../../supabase/functions/biometric-checkin/signature'

import { getDeviceFingerprint } from './deviceFingerprint'
import { getBiometricStatus, requestBiometricChallenge, submitBiometricCheckIn, type BiometricStatus } from './supabaseCheckins'

// Native half: android/.../BiometricCheckInPlugin.java. Browsers have no such
// check they could prove to the server, so there the method points to the app.
interface BiometricPlugin {
  isAvailable(): Promise<{ available: boolean }>
  sign(o: { message: string; title: string; subtitle: string; cancel: string }): Promise<{ publicKey: string; signature: string }>
}
const plugin = registerPlugin<BiometricPlugin>('BiometricCheckIn')

export type BiometricSupport = 'ready' | 'not_set_up' | 'app_only'

export async function biometricSupport(): Promise<BiometricSupport> {
  if (!Capacitor.isNativePlatform() || !Capacitor.isPluginAvailable('BiometricCheckIn')) return 'app_only'
  try {
    return (await plugin.isAvailable()).available ? 'ready' : 'not_set_up'
  } catch {
    return 'not_set_up'
  }
}

/** Sent and signed as this exact text. */
export const coordinateText = (value: number) => value.toFixed(7)

export type BiometricOutcome =
  | { status: 'signed'; publicKey: string; signature: string }
  | { status: 'cancelled' }
  | { status: 'failed'; message?: string }

/** Asks for the fingerprint or face; a match unlocks the phone's key, which signs these fields. */
export async function signWithBiometrics(
  fields: SignedFields,
  text: { title: string; subtitle: string; cancel: string },
): Promise<BiometricOutcome> {
  try {
    return { status: 'signed', ...(await plugin.sign({ message: signedMessage(fields), ...text })) }
  } catch (err: any) {
    if (err?.code === 'CANCELLED') return { status: 'cancelled' }
    // FAILED carries the phone's own translated wording, e.g. "Too many attempts".
    return { status: 'failed', message: err?.code === 'FAILED' ? err.message : undefined }
  }
}

// ---- Optional setup, offered after sign-in and from the profile ----

/** Also cleared by logout(), so "Not now" lasts until the person signs out. */
export const BIOMETRIC_SETUP_SKIPPED_KEY = 'flc:biometricSetupSkipped'

/** Null when this device can't do it or the server can't say. */
export async function biometricSetupStatus(): Promise<BiometricStatus | null> {
  if ((await biometricSupport()) !== 'ready') return null
  return getBiometricStatus(await getDeviceFingerprint())
}

/** Right after sign-in the connection or session may not be ready, so a missing answer is retried. */
export async function biometricSetupStatusAfterSignIn(isCancelled: () => boolean): Promise<BiometricStatus | null> {
  if ((await biometricSupport()) !== 'ready') return null
  for (const waitMs of [0, 2000, 5000, 15000]) {
    await new Promise((resolve) => setTimeout(resolve, waitMs))
    if (isCancelled()) return null
    const status = await biometricSetupStatus().catch(() => null)
    if (status) return status
  }
  return null
}

export type BiometricSetupOutcome =
  | { status: 'done' }
  | { status: 'cancelled' }
  | { status: 'failed'; reason?: string; message?: string }

export async function setUpBiometrics(
  memberId: string,
  text: { title: string; subtitle: string; cancel: string },
): Promise<BiometricSetupOutcome> {
  const fingerprint = await getDeviceFingerprint()
  const challenge = await requestBiometricChallenge(null, fingerprint)
  if (!challenge?.ok) return { status: 'failed', reason: challenge?.reason }
  const fields = { nonce: challenge.nonce, member_id: memberId, fingerprint }
  const signed = await signWithBiometrics(enrolmentFields(fields), text)
  if (signed.status !== 'signed') return signed
  const result = await submitBiometricCheckIn({
    action: 'enrol', ...fields, public_key: signed.publicKey, signature: signed.signature, platform: 'android',
  })
  return result?.ok ? { status: 'done' } : { status: 'failed', reason: result?.reason }
}
