// Remembers which phone this is. Check-in is locked to one phone per person, and Safari wipes a site's own storage
// after a week without a visit; a cookie set by the server stays. The first id a browser sends is the one it keeps.
const COOKIE = 'flc_device'
const YEAR_AND_A_BIT = 400 * 24 * 60 * 60 // the longest browsers allow
const ID = /^[0-9a-f]{64}$/

export default function handler(req, res) {
  res.setHeader('Cache-Control', 'no-store')
  if (req.method !== 'POST') return res.status(405).json({ error: 'method_not_allowed' })
  const kept = new RegExp(`(?:^|;\\s*)${COOKIE}=([0-9a-f]{64})(?:;|$)`).exec(req.headers.cookie ?? '')?.[1]
  const id = kept ?? req.body?.id
  if (typeof id !== 'string' || !ID.test(id)) return res.status(400).json({ error: 'invalid_id' })
  res.setHeader('Set-Cookie', `${COOKIE}=${id}; HttpOnly; Secure; SameSite=Strict; Max-Age=${YEAR_AND_A_BIT}; Path=/api/device-id`)
  return res.status(200).json({ id })
}
