// biometric-checkin — check-in with Face ID or a fingerprint.
//
// The phone matches the face or finger itself; a match unlocks a private key in its secure chip,
// which signs a one-time challenge (biometric_challenge RPC). This function verifies the signature,
// records the phone, then runs the normal submit_checkin AS THE CALLER, so sign-in, geofence, time,
// roster and one-phone-per-event rules all still apply. It never receives biometric data.
//
// With action "enrol" it only registers the phone, for people who set this up after signing in.
//
// Deploy with verify_jwt off: it verifies the minted token itself.
// Uses EXCHANGE_JWT_SECRET (shared with flc-token-exchange) and the built-in SUPABASE_* secrets.

import * as jose from 'https://esm.sh/jose@5.9.6'
import { enrolmentFields, isSignatureValid } from './signature.ts'

const ALLOWED_ORIGINS = ['https://hineni.firstlovecenter.com', 'capacitor://localhost', 'https://localhost']

function json(req: Request, body: Record<string, unknown>, status = 200): Response {
  const origin = req.headers.get('origin') ?? ''
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Access-Control-Allow-Origin': ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0],
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      Vary: 'Origin',
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
    },
  })
}

async function rpc(name: string, apikey: string, bearer: string, params: Record<string, unknown>) {
  const res = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: { apikey, Authorization: `Bearer ${bearer}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(8_000),
  })
  if (!res.ok) throw new Error(`${name} answered ${res.status}`)
  return await res.json() as Record<string, unknown>
}

const ENROL_FIELDS = ['member_id', 'fingerprint', 'nonce', 'public_key', 'signature'] as const
const REQUIRED = [...ENROL_FIELDS, 'event_id', 'lat', 'lng'] as const

async function handle(req: Request): Promise<Response> {
  if (req.method === 'OPTIONS') return json(req, {})
  if (req.method !== 'POST') return json(req, { ok: false, reason: 'method_not_allowed' }, 405)

  const secret = Deno.env.get('EXCHANGE_JWT_SECRET')
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  const apikey = req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY')
  if (!secret || !serviceKey || !apikey) return json(req, { error: 'not_configured' }, 503)

  const token = (req.headers.get('authorization') ?? '').replace(/^Bearer\s+/i, '')
  let memberIds: string[]
  try {
    const { payload } = await jose.jwtVerify(token, new TextEncoder().encode(secret), {
      issuer: 'flc-token-exchange', algorithms: ['HS256'],
    })
    // Same ids, in the same order, as flc_caller_ids().
    memberIds = [payload.sub, payload.graph_member_id].filter((v): v is string => typeof v === 'string' && v !== '')
  } catch {
    memberIds = []
  }
  if (memberIds.length === 0) return json(req, { ok: false, reason: 'identity_required' })

  const raw = await req.json().catch(() => null) as Record<string, unknown> | null
  const enrolling = raw?.action === 'enrol'
  if (!raw || (enrolling ? ENROL_FIELDS : REQUIRED).some((k) => typeof raw[k] !== 'string' || !raw[k] || (raw[k] as string).length > 512)) {
    return json(req, { ok: false, reason: 'biometric_failed' }, 400)
  }
  const body = raw as Record<(typeof REQUIRED)[number], string> & Record<string, unknown>
  const accept = (eventId: string | null) => rpc('biometric_accept', serviceKey, serviceKey, {
    p_member_ids: memberIds,
    p_event_id: eventId,
    p_member_id: body.member_id,
    p_nonce: body.nonce,
    p_fingerprint: body.fingerprint,
    p_public_key: body.public_key,
    p_platform: typeof body.platform === 'string' ? body.platform.slice(0, 40) : null,
  })

  if (enrolling) {
    const valid = await isSignatureValid(body.public_key, body.signature, enrolmentFields(body))
    return json(req, valid ? await accept(null) : { ok: false, reason: 'biometric_failed' })
  }

  const lat = Number(body.lat)
  const lng = Number(body.lng)
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return json(req, { ok: false, reason: 'outside_fence' })

  if (!(await isSignatureValid(body.public_key, body.signature, body))) {
    return json(req, { ok: false, reason: 'biometric_failed' })
  }

  const accepted = await accept(body.event_id)

  // Runs even when not accepted: a phone resending after a lost answer gets its recorded check-in.
  const result = await rpc('submit_checkin', apikey, token, {
    p_event_id: body.event_id,
    p_member_id: body.member_id,
    p_member_name: body.member_name ?? null,
    p_member_role: body.member_role ?? null,
    p_member_unit: body.member_unit ?? null,
    p_method: 'BIOMETRIC',
    p_lat: lat,
    p_lng: lng,
    p_fingerprint: body.fingerprint,
  })
  return json(req, result.reason === 'biometric_required' && !accepted.ok ? accepted : result)
}

Deno.serve(async (req) => {
  const started = performance.now()
  let res: Response
  try {
    res = await handle(req)
  } catch (err) {
    console.error('[biometric-checkin]', err instanceof Error ? err.message : err)
    res = json(req, { error: 'internal' }, 503)
  }
  if (req.method === 'POST') {
    const { ok, reason } = await res.clone().json()
    console.log(JSON.stringify({ fn: 'biometric-checkin', status: res.status, ok, reason, ms: Math.round(performance.now() - started) }))
  }
  return res
})
