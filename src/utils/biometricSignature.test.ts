// @vitest-environment node
import { generateKeyPairSync, sign, type KeyObject } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import { derToRaw, enrolmentFields, isSignatureValid, signedMessage } from '../../supabase/functions/biometric-checkin/signature'

const fields = {
  nonce: 'ab'.repeat(32), event_id: 'e1', member_id: 'm1', fingerprint: 'f'.repeat(64),
  lat: '5.6037000', lng: '-0.1870000',
}
const newKey = () => {
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
  return { privateKey, spki: publicKey.export({ type: 'spki', format: 'der' }).toString('base64') }
}
// Node signs in DER by default, exactly as iPhones and Android phones do.
const signFields = (key: KeyObject, f = fields) => sign('sha256', Buffer.from(signedMessage(f)), key).toString('base64')

describe('biometric signature', () => {
  it('accepts genuine signatures', async () => {
    const { privateKey, spki } = newKey()
    for (let i = 0; i < 20; i++) expect(await isSignatureValid(spki, signFields(privateKey), fields)).toBe(true)
  })

  it('pads short numbers and drops the DER sign byte', () => {
    const high = new Uint8Array(32).fill(0xff)
    const raw = derToRaw(new Uint8Array([0x30, 38, 0x02, 1, 7, 0x02, 33, 0, ...high]))
    expect([...raw!]).toEqual([...new Uint8Array(31), 7, ...high])
  })

  it('rejects another key and any changed field', async () => {
    const { privateKey, spki } = newKey()
    const signature = signFields(privateKey)
    expect(await isSignatureValid(newKey().spki, signature, fields)).toBe(false)
    for (const k of Object.keys(fields) as Array<keyof typeof fields>) {
      expect(await isSignatureValid(spki, signature, { ...fields, [k]: `${fields[k]}0` }), k).toBe(false)
    }
  })

  it('keeps phone setup and check-in signatures apart', async () => {
    const { privateKey, spki } = newKey()
    const enrol = enrolmentFields(fields)
    expect(signedMessage(enrolmentFields({ nonce: 'n1', member_id: 'm1', fingerprint: 'f1' }))).toBe('hineni-biometric-v1\nn1\nenrol\nm1\nf1\n\n')
    expect(await isSignatureValid(spki, signFields(privateKey, enrol), enrol)).toBe(true)
    expect(await isSignatureValid(spki, signFields(privateKey, enrol), fields)).toBe(false)
    expect(await isSignatureValid(spki, signFields(privateKey), enrol)).toBe(false)
  })

  it('rejects malformed input', async () => {
    const { spki } = newKey()
    expect(derToRaw(new Uint8Array([0x30, 2, 2, 0]))).toBeNull()
    expect(await isSignatureValid(spki, 'not base64!', fields)).toBe(false)
    expect(await isSignatureValid('AAAA', btoa('junk'), fields)).toBe(false)
  })
})
