import { beforeEach, describe, expect, it, vi } from 'vitest'

const native = vi.hoisted(() => ({
  isApp: true,
  plugin: { isAvailable: vi.fn(), save: vi.fn(), load: vi.fn(), clear: vi.fn() },
}))
vi.mock('@capacitor/core', () => ({
  Capacitor: { isNativePlatform: () => native.isApp, isPluginAvailable: () => native.isApp },
  registerPlugin: () => native.plugin,
}))
vi.mock('../lib/i18n', () => ({ default: { t: (key: string) => key } }))
vi.mock('./auth', () => ({ decodeJWT: vi.fn(), isTokenExpired: () => false, loginWithCredentials: vi.fn() }))

import { isBiometricLoginOn, loadCredentials, passwordSignInSucceeded, turnOnBiometricLogin } from './biometricLogin'

const ama = { email: 'Ama@Example.com ', password: 'secret' }

beforeEach(() => {
  const store = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => { store.set(key, value) },
    removeItem: (key: string) => { store.delete(key) },
  })
  vi.clearAllMocks()
  native.isApp = true
  native.plugin.isAvailable.mockResolvedValue({ available: true })
  native.plugin.save.mockResolvedValue(undefined)
  native.plugin.clear.mockResolvedValue(undefined)
})

describe('biometric sign-in', () => {
  it('keeps the password out of web storage', async () => {
    const written = vi.spyOn(localStorage, 'setItem')
    expect(await turnOnBiometricLogin(ama)).toBeNull()
    expect(isBiometricLoginOn()).toBe(true)
    expect(JSON.stringify(written.mock.calls)).not.toContain('secret')
  })

  it('stays off when the person cancels', async () => {
    native.plugin.save.mockRejectedValue({ code: 'CANCELLED' })
    expect(await turnOnBiometricLogin(ama)).toBe('')
    expect(isBiometricLoginOn()).toBe(false)
  })

  it('turns off when the phone\'s fingerprints changed', async () => {
    await turnOnBiometricLogin(ama)
    native.plugin.load.mockRejectedValue({ code: 'CHANGED' })
    expect(await loadCredentials()).toEqual({ problem: 'auth.quick.changed' })
    expect(isBiometricLoginOn()).toBe(false)
  })

  it('forgets the previous person when someone else signs in', async () => {
    await turnOnBiometricLogin(ama)
    await passwordSignInSucceeded({ email: 'ama@example.com', password: 'secret' })
    expect(isBiometricLoginOn()).toBe(true)
    await passwordSignInSucceeded({ email: 'kofi@example.com', password: 'other' })
    expect(isBiometricLoginOn()).toBe(false)
    expect(native.plugin.clear).toHaveBeenCalled()
  })

  it('does nothing on the website', async () => {
    localStorage.setItem('flc:biometricLogin', 'ama@example.com')
    native.isApp = false
    expect(isBiometricLoginOn()).toBe(false)
  })
})
