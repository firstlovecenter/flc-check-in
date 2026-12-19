type StoredEnvelope = { iv: string; ciphertext: string; expiresAt: number }
export type PendingCheckIn = {
  id: string
  userId: string
  eventId: string
  event: any
  member: { id: string; name: string; role: string; unitName: string }
  method: 'QR' | 'PIN'
  lat: number
  lng: number
  fingerprint: string
  qrToken?: string
  pin?: string
  queuedAt: number
  lastError?: string
}

const DB_NAME = 'hineni-offline-v1'
const DATA_STORE = 'encrypted-data'
const KEY_STORE = 'device-key'
const SESSION_TTL_MS = 24 * 60 * 60 * 1000

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, 1)
    request.onupgradeneeded = () => {
      const db = request.result
      if (!db.objectStoreNames.contains(DATA_STORE)) db.createObjectStore(DATA_STORE)
      if (!db.objectStoreNames.contains(KEY_STORE)) db.createObjectStore(KEY_STORE)
    }
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error ?? new Error('Offline storage unavailable'))
  })
}

async function getDeviceKey(db: IDBDatabase): Promise<CryptoKey> {
  const existing = await new Promise<CryptoKey | undefined>((resolve, reject) => {
    const request = db.transaction(KEY_STORE, 'readonly').objectStore(KEY_STORE).get('aes-gcm')
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
  if (existing) return existing
  const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt'])
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction(KEY_STORE, 'readwrite')
    tx.objectStore(KEY_STORE).put(key, 'aes-gcm')
    tx.oncomplete = () => resolve()
    tx.onerror = () => reject(tx.error)
  })
  return key
}

function toBase64(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary)
}

function fromBase64(value: string): Uint8Array {
  return Uint8Array.from(atob(value), (char) => char.charCodeAt(0))
}

function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.byteLength)
  copy.set(bytes)
  return copy.buffer
}

async function getData<T>(key: string): Promise<T | null> {
  if (typeof indexedDB === 'undefined' || !globalThis.crypto?.subtle) return null
  const db = await openDb()
  try {
    const envelope = await new Promise<StoredEnvelope | undefined>((resolve, reject) => {
      const request = db.transaction(DATA_STORE, 'readonly').objectStore(DATA_STORE).get(key)
      request.onsuccess = () => resolve(request.result)
      request.onerror = () => reject(request.error)
    })
    if (!envelope) return null
    if (envelope.expiresAt <= Date.now()) {
      await deleteData(key)
      return null
    }
    const deviceKey = await getDeviceKey(db)
    const plaintext = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: toArrayBuffer(fromBase64(envelope.iv)) },
      deviceKey,
      toArrayBuffer(fromBase64(envelope.ciphertext)),
    )
    return JSON.parse(new TextDecoder().decode(plaintext)) as T
  } catch {
    return null
  } finally {
    db.close()
  }
}

async function putData<T>(key: string, value: T, ttl = SESSION_TTL_MS): Promise<void> {
  if (typeof indexedDB === 'undefined' || !globalThis.crypto?.subtle) throw new Error('Secure offline storage is unavailable')
  const db = await openDb()
  try {
    const deviceKey = await getDeviceKey(db)
    const iv = crypto.getRandomValues(new Uint8Array(12))
    const plaintext = new TextEncoder().encode(JSON.stringify(value))
    const ciphertext = await crypto.subtle.encrypt({ name: 'AES-GCM', iv: toArrayBuffer(iv) }, deviceKey, plaintext)
    const envelope: StoredEnvelope = { iv: toBase64(iv), ciphertext: toBase64(new Uint8Array(ciphertext)), expiresAt: Date.now() + ttl }
    await new Promise<void>((resolve, reject) => {
      const tx = db.transaction(DATA_STORE, 'readwrite')
      tx.objectStore(DATA_STORE).put(envelope, key)
      tx.oncomplete = () => resolve()
      tx.onerror = () => reject(tx.error)
    })
  } finally {
    db.close()
  }
}

async function deleteData(key: string): Promise<void> {
  const db = await openDb()
  try {
    await new Promise<void>((resolve, reject) => {
      const tx = db.transaction(DATA_STORE, 'readwrite')
      tx.objectStore(DATA_STORE).delete(key)
      tx.oncomplete = () => resolve()
      tx.onerror = () => reject(tx.error)
    })
  } finally {
    db.close()
  }
}

const sessionKey = (userId: string, eventId: string) => `session:${userId}:${eventId}`
const queueKey = (userId: string) => `queue:${userId}`

export function cacheOfflineCheckInSession(userId: string, eventId: string, value: unknown) {
  return putData(sessionKey(userId, eventId), value)
}

export function getOfflineCheckInSession<T>(userId: string, eventId: string) {
  return getData<T>(sessionKey(userId, eventId))
}

export async function enqueueOfflineCheckIn(input: Omit<PendingCheckIn, 'id' | 'queuedAt'>): Promise<PendingCheckIn> {
  const items = await getData<PendingCheckIn[]>(queueKey(input.userId)) ?? []
  const duplicate = items.find((item) => item.eventId === input.eventId && item.member.id === input.member.id)
  if (duplicate) return duplicate
  const item: PendingCheckIn = { ...input, id: crypto.randomUUID(), queuedAt: Date.now() }
  items.push(item)
  await putData(queueKey(input.userId), items, 7 * 24 * 60 * 60 * 1000)
  return item
}

export function getPendingOfflineCheckIns(userId: string) {
  return getData<PendingCheckIn[]>(queueKey(userId)).then((items) => items ?? [])
}

export async function removePendingOfflineCheckIn(userId: string, pendingId: string): Promise<void> {
  const items = await getPendingOfflineCheckIns(userId)
  await putData(queueKey(userId), items.filter((item) => item.id !== pendingId), 7 * 24 * 60 * 60 * 1000)
}

export async function updatePendingOfflineCheckIn(userId: string, pendingId: string, patch: Partial<PendingCheckIn>): Promise<void> {
  const items = await getPendingOfflineCheckIns(userId)
  await putData(queueKey(userId), items.map((item) => item.id === pendingId ? { ...item, ...patch } : item), 7 * 24 * 60 * 60 * 1000)
}
