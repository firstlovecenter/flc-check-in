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

## Biometric (face check-in)

Migration `20261224234824_face_checkin`, live since 2026-12-24. It replaces the phone-key method
of `20261224194938_biometric_checkin`. Works in the native apps and in a browser. Recorded as `BIOMETRIC`.

- The device turns a face into 128 numbers (a template) and sends only those, never a photo. Nothing goes to an
  outside face-recognition service. Templates are stored and compared in our own database (`member_faces`,
  `member_face_templates`, pgvector). No RPC returns a template or a score.
- **Setup is optional.** After sign-in the apps offer it once. **Not now** lasts until the person signs out;
  Profile → **Profile Setup** → **Face check-in** sets it up. It asks for consent first.
- **Setting up never checks anyone in**, even on the check-in screen. Checking in is its own tap and its own scan.
- **On the member's own phone** (`face_checkin`): the scan must match the signed-in person's saved face, then the
  normal `submit_checkin` rules apply. 10 failures lock the method for 5 minutes.
- **Checking others in** (`face_kiosk_checkin`, `/events/:eventId/entrance`): only the person who **created** the event
  can do this. They sign in and open **Check people in by face**. The server looks for the face among that event's roster only, needs a
  closer match, and refuses when two people are too similar. The tablet must be inside the meeting area.
- Match limits: 0.42 on a phone, 0.55 on a tablet. Measured on public photos that are mostly not of African
  faces, so check both with a pilot of our own members.
- **Checking in needs no head turn**: people only look at the camera. Setup still asks for turns, to save several
  angles. Both can switch cameras.
- The photo check (an anti-spoof model) runs on the device. Without the turn it is the only guard against a photo
  held up to the camera. The server can't verify it, so a modified app could skip it. It has not been tried against real printed photos or replayed videos.
- Setup trusts whoever is signed in.
- **Only admins clear a saved face**, from the member's page (website and apps), and only for people in churches
  they administer. Leaders can't clear their own, and neither can an admin, except a denomination admin.
  `face_delete` enforces this and writes `face.clear` to the audit log.
- Camera page for the native apps: `npm run build:face` → `dist-face/`, shown in a web view.

## One phone per person (`20261225074854_one_phone_per_person`)

- The first successful check-in on someone's own phone ties the two together (`member_devices`). After that no other
  phone can check them in, and that phone can check in nobody else: `phone_not_yours`, `phone_of_other`.
- An admin releases the phone from the member's page (`device_release`, audit `device.release`), for the same people
  whose face they may clear, and not for themselves unless they are a denomination admin.
- Not affected: manual check-in and the entrance face scan, so someone without a phone still gets in.
- Moving from the website to an app needs no admin. Moving back, or between the Hineni app and FLC One, does: an
  app can't see the other app's id, so the server takes them for two phones.
- The id: `app:` + the phone's own id in the apps (survives a reinstall; on Android it changes with the signing key),
  a bare hash on the website. Safari wipes a site's storage after a week, so `api/device-id.js` keeps the hash in a cookie.
  Clearing cookies, a private window or another browser counts as another phone.
- The app reports its own id, so a modified app could lie. This stops sharing a login, not a skilled attacker.

## Fingerprint or face unlock for sign-in

Separate from check-in, and only in the native apps. The phone keeps the email and password behind its own
fingerprint or face match and asks at launch and after 5 minutes away. Adding a fingerprint or face to the phone
wipes them. Code: `BiometricLogin.swift` (iOS), `BiometricLoginPlugin.java` + `src/utils/biometricLogin.ts` (Android).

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
