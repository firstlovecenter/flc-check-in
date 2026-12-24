# Hineni — check-in methods

Allowed methods per event: `allowed_check_in_methods` — subset of `QR` | `PIN` | `FACE_ID` | `MANUAL`.

Server validation lives in Supabase RPCs (`submit_checkin`, etc.); client checks are UX only
except crypto generation.

## QR

- Display: `QRDisplayScreen`, event dashboard, `QRCodeDisplay` + `checkinsCrypto.ts` (HMAC, 60s buckets).
- Scan: `CheckInFormScreen` → `QRScanner` / `@zxing/browser`.
- Accepts current + previous time bucket at boundary.

## PIN

- HOTP-style 6-digit, 15s window from event `qr_secret_hex`.
- Rate limit: 5 failures / 10 min → 15 min lockout (server).
- Admin can reset PIN from dashboard controls.

## Face ID

- Enrol: `FaceEnrollSweep` / `FaceCapture` — 5 frames → mean 128-d descriptor in `member_profiles`.
- Match: distance &lt; 0.55 + blink liveness; `claim_face_match` then `submit_checkin`.
- Claim TTL 60s, single use. Admin reset via Member Biometrics.

## Manual (admin)

- `FullReport` defaulted tab — admin on-site, reason required, audit logged.
- Same geofence rules as leaders.
- Clients call `submit_manual_checkin` (draft 048), which checks admin scope, geofence and roster
  on the server. They fall back to a direct insert until it is deployed; draft 049 closes that path.

## Caller identity (drafts 048/049, not applied)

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
