# Hineni — database lockdown and large events

048 and 050 are **applied** (`supabase/migrations/`, 2026-12-24; rollbacks in
`supabase/rollbacks/`). 049, 051, 052 and 053 are **not applied** (`supabase/drafts/`).

## Who may do what once 048–053 are applied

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

## Rollout order

| Step | Apply when | What breaks if early |
|---|---|---|
| 048, 050 | Done | — |
| 053 | Any time; must come before 049 | Nothing |
| Release web and iOS | Next | — |
| 049 | Identity log lines are clean for a full service | Clients without token exchange can't check in |
| 051 | The new builds are out and token exchange is on everywhere | Admins on old builds can't change anything |
| 052 | Old builds are retired, venue screens have links, token exchange is proven | Old builds can't open events; lists look empty to anyone without a token |

## Large events

Measured on a 4-core test machine with 15 database connections, a 5,000-person roster and drafts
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
