# Hineni — check-in methods

Allowed methods per event: `allowed_check_in_methods` — subset of `QR` | `PIN` | `BIOMETRIC` | `MANUAL`.
(`FACE_ID` was the old face-recognition method. It was removed from the apps; the database still accepts the old value.)

Server validation lives in Supabase RPCs (`submit_checkin`, etc.); client checks are UX only
except crypto generation.

## QR

- Display: `QRDisplayScreen`, event dashboard, `QRCodeDisplay` + `checkinsCrypto.ts` (HMAC, 60s buckets).
- Scan: `CheckInFormScreen` → `QRScanner` / `@zxing/browser`.
- Accepts current + previous time bucket at boundary.

## PIN

- HOTP-style 6-digit, 15s window from event `qr_secret_hex`.
- Rate limit: 5 failures / 10 min → 15 min lockout (server).
- Only callers with an exchanged token are counted, so nobody can lock out someone else.
- **Unlock PIN entry** on the event page clears lockouts. It does not change the PIN, which rotates by itself.

## Biometric (Face ID, Touch ID, fingerprint)

Migration `20261224194938_biometric_checkin` and the `biometric-checkin` edge function, live since 2026-12-24.
Works in the apps only, not in a browser.

- The phone matches the face or finger. A match unlocks a private key in its secure chip, which signs
  a one-time code. The edge function verifies the signature, then the normal `submit_checkin` rules apply.
  No face or fingerprint data leaves the phone; the server keeps public keys in `biometric_keys`.
- **Setup is optional.** After sign-in the apps offer it once on phones that can do it. **Not now** lasts until
  the person signs out; Profile → **Profile Setup** → **Biometric check-in** sets it up later.
- Someone who skipped it can still use the method: their first biometric check-in also sets up the phone.
  So setup is only required at events that allow nothing else.
- One active phone per member and one member per phone. Setting up a new phone replaces the old one.
  Changing the faces or fingers saved on the phone makes a new key, registered at the next check-in.
- Setup trusts whoever is signed in. It proves the same phone and its owner's face or finger, not that the
  person at setup was the member.
- Location is GPS only: unlike QR and PIN, it doesn't prove the person saw the venue screen.
- Android needs a strong (class 3) sensor. Many Android face unlocks are weaker, so those phones use the fingerprint.

## Venue screens

- A venue screen, an event manager and an on-site attendee get about two minutes of ready-made codes
  from `get_event_display_codes` (050, applied), never the secret. Client: `useEventDisplayCodes`.
- Event page → **Venue screen link** makes a link that works without a sign-in until the event ends.
  Making a new one switches off the old one.

## Manual (admin)

- `FullReport` defaulted tab — admin on-site, reason required, audit logged.
- Same geofence rules as leaders.
- Clients call `submit_manual_checkin` (048, applied), which checks admin scope, geofence and roster
  on the server. Migration 049 closed the old direct insert, so a client without an exchanged token cannot check anyone in.

## Caller identity (048 and 049 applied)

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
