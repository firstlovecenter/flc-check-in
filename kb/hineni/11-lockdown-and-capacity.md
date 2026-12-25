# Hineni — database lockdown and large events

048–053 are all **applied** (`supabase/migrations/`, 2026-12-24; rollbacks in `supabase/rollbacks/`).
To undo them, roll back in reverse order: 052, 051, then 049. After undoing 049, run section 2 of 053 again.

## Who may do what

"Signed in" means the request carries a token from `flc-token-exchange`.

| Data | Read | Write |
|---|---|---|
| Events | Anyone, except `qr_secret` and `pin_hash` | Create: admins and leaders, governorship and up, for their church or below. Edit: admins over the event, or its creator. Delete: creator or denomination admin |
| Rosters | Signed in | Whoever may edit the event |
| Profiles | Signed in | Tree sync; members refresh their own through `sync_own_profile` |
| Church tree | Anyone | Tree sync |
| Special groups | Signed in | Denomination admins |
| Absence notes | Signed in | Admins over the event |
| Audit log | Signed in | Add only, in your own name |
| QR/PIN codes | `get_event_display_codes` | — |

Event and roster rules are triggers on the tables, so they cover every RPC that writes them. Cron jobs
and the service role are exempt.

Not covered: any signed-in person can still read every profile.

## Clients that no longer work

Any build without token exchange (`VITE_USE_SUPABASE_TOKEN_EXCHANGE=1`; for iOS, `useSupabaseTokenExchange`)
cannot check in, change anything or see member lists. Builds older than 2026-12-24 also can't open events
or venue screens. Working versions: Hineni iOS and Android
1.1.0, FLC One iOS 1.1.0, FLC One Android 1.2.0, and anything later.

Since `20261224234824_face_checkin`, biometric check-in also needs Hineni iOS 1.3.0, Hineni Android 1.3.0,
FLC One iOS 1.4.0 or FLC One Android 1.5.0. Older versions keep every other method.

`20261225022749_event_figures_and_creator_face_checkin` is live; the website and apps that use it follow
(Hineni 1.4.0, FLC One iOS 1.5.0, FLC One Android 1.6.0). Older native apps keep working, but reload lists of more
than 1,000 people without end.

`20261225074854_one_phone_per_person` works with older apps too, but they show no proper reason when a phone is refused,
and their id is lost on a reinstall. Hineni 1.5.0, FLC One iOS 1.6.0 and FLC One Android 1.7.0 fix both.

## Large events

Measured on a 4-core test machine with 15 database connections, a 5,000-person roster and
048–052 applied: 5,000 people opening and submitting took about 4 seconds, with none lost. One dashboard count
took about 7 ms. Production is smaller (60 connections, about 1 GB of memory) and has **not** been load tested.

What the apps do to spread the load:

- Check-in retries twice with random waits when the server is busy or gives no answer.
- Home screens poll every 2–3 minutes instead of each holding a Realtime socket.
- On iOS, only the event's admins get the fast dashboard refresh; everyone else refreshes about once a minute.

Before a large event:

1. Check the Supabase plan and raise the database compute size.
2. Load test a staging project with the real sign-in path. The token exchange calls the FLC API once per
   person per hour and is the least proven part.
3. Ask people to sign in before they arrive, so sign-ins don't coincide with check-ins.
4. Open check-in early (the server allows one hour before) and use several venue screens.

Realtime does nothing in production today: the `supabase_realtime` publication has no tables, so dashboards
rely on polling. Don't add `checkin_records` to it without sizing it first.
