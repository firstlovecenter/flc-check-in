// What the phone signs, and how the server checks it. No Deno or network code, so it can be tested.

export type SignedFields = {
  nonce: string
  event_id: string
  member_id: string
  fingerprint: string
  /** Sent as text, so the phone and the server sign exactly the same characters. */
  lat: string
  lng: string
}

/** Must stay identical in the iOS, Android and web apps. */
export function signedMessage(f: SignedFields): string {
  return ['hineni-biometric-v1', f.nonce, f.event_id, f.member_id, f.fingerprint, f.lat, f.lng].join('\n')
}

/** What a phone signs when it is set up after sign-in. It can't be reused as a check-in, or the reverse. */
export const enrolmentFields = (f: Pick<SignedFields, 'nonce' | 'member_id' | 'fingerprint'>): SignedFields =>
  ({ ...f, event_id: 'enrol', lat: '', lng: '' })

const fromBase64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0))

/** Phones produce DER signatures; Web Crypto wants the two 32-byte numbers side by side. */
export function derToRaw(der: Uint8Array): Uint8Array<ArrayBuffer> | null {
  if (der.length < 8 || der[0] !== 0x30 || der[1] !== der.length - 2) return null
  const raw = new Uint8Array(64)
  let at = 2
  for (const end of [32, 64]) {
    const length = der[at + 1]
    if (der[at] !== 0x02 || !length || at + 2 + length > der.length) return null
    let value = der.subarray(at + 2, at + 2 + length)
    while (value.length > 32 && value[0] === 0) value = value.subarray(1)
    if (value.length > 32) return null
    raw.set(value, end - value.length)
    at += 2 + length
  }
  return at === der.length ? raw : null
}

/** publicKey: base64 SPKI for P-256. signature: base64 DER, ECDSA with SHA-256. */
export async function isSignatureValid(publicKey: string, signature: string, fields: SignedFields): Promise<boolean> {
  try {
    const raw = derToRaw(fromBase64(signature))
    if (!raw) return false
    const key = await crypto.subtle.importKey(
      'spki', fromBase64(publicKey), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify'],
    )
    return await crypto.subtle.verify(
      { name: 'ECDSA', hash: 'SHA-256' }, key, raw, new TextEncoder().encode(signedMessage(fields)),
    )
  } catch {
    return false
  }
}
