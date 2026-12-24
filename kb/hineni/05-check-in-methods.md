# Hineni — check-in methods

Allowed methods per event: `allowed_check_in_methods` — subset of `QR` | `PIN` | `MANUAL`.
(`FACE_ID` was removed from the apps; the database still accepts the old value.)

Server validation lives in Supabase RPCs (`submit_checkin`, etc.); client checks are UX only
except crypto generation.

## QR

- Display: `QRDisplayScreen`, event dashboard, `QRCodeDisplay` + `checkinsCrypto.ts` (HMAC, 60s buckets).
- Scan: `CheckInFormScreen` → `QRScanner` / `@zxing/browser`.
- Accepts current + previous time bucket at boundary.

## PIN

- HOTP-style 6-digit, 15s window from event `qr_secret_hex`.
- Rate limit: 5 failures / 10 min → 15 min lockout (server).
- The live check-in does not count wrong PINs until draft 053 is applied.
- Only callers with an exchanged token are counted, so nobody can lock out someone else.
- **Unlock PIN entry** on the event page clears lockouts. It does not change the PIN, which rotates by itself.

## Venue screens

- A venue screen, an event manager and an on-site attendee get about two minutes of ready-made codes
  from `get_event_display_codes` (050, applied), never the secret. Client: `useEventDisplayCodes`.
- Event page → **Venue screen link** makes a link that works without a sign-in until the event ends.
  Making a new one switches off the old one.

## Manual (admin)

- `FullReport` defaulted tab — admin on-site, reason required, audit logged.
- Same geofence rules as leaders.
- Clients call `submit_manual_checkin` (048, applied), which checks admin scope, geofence and roster
  on the server. They still fall back to a direct insert without an exchanged token; draft 049 closes that path.

## Caller identity (048 applied; 049 is a draft)

- `identity_required`: no exchanged token reached the server. Clients renew the token and retry once;
  the web app then keeps the entry queued as **Pending verification** and retries every 15 s.
- `identity_mismatch`: the member ID is not the signed-in person's. The user is asked to sign in again.

## Offline and low-connectivity check-in

- The PWA caches a server-approved event session for 24 hours in encrypted IndexedDB, scoped to the signed-in member.
- If a QR/PIN attempt cannot reach Supabase, the captured attempt is kept in an encrypted local outbox for up to seven days and shown as **Pending verification**.
- The app retries the normal `submit_checkin` RPC when connectivity returns. Supabase still validates event status, eligibility, rotating QR/PIN, geofence, and device claim before attendance is counted.
- Offline entries are never shown as confirmed. Expired or otherwise rejected attempts remain pending with the server reason so the member can retry while the event is open or ask an administrator.
- On low-end Android devices, QR scanning uses the native `BarcodeDetector` when available and downloads the ZXing fallback only when needed. The PWA pre-caches its app shell for offline launch.

## Anti-fraud (summary)

| Defence | Mechanism |
|---------|-----------|
| Remote check-in | Geofence in RPC |
| Device sharing | `claim_device_for_event` + risky banner |
| Clock skew | Postgres `now()` |

(Walk-away tracking was removed — attendance is binary Present/Absent, so
there is no location heartbeat or auto-checkout.)

Details: [README.md](../../README.md) anti-fraud table.

## UI surfaces

- `GeofenceGuard` / `GeofencePicker` — Leaflet circle or polygon.
- `PullToRefreshIndicator` + `RefreshButton` — global refresh signal for lists/dashboard.
