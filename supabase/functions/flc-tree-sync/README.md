# flc-tree-sync Edge Function

Mirrors the FL Admin Portal church spine (`Denomination → ... → Bacenta`), active
leader/admin edges, and active member profiles directly from Neo4j into Supabase
(`apply_graph_snapshot` + `refresh_member_profiles_from_graph`) with **zero admin user
token required**.

## Schedule (Daily 12:00 AM)

Scheduled either via:
- **Vercel Cron** (`vercel.json` → `/api/cron/sync-neo4j-tree` at `0 0 * * *` UTC/GMT), or
- **Supabase Cron** (`Dashboard → Edge Functions → flc-tree-sync → Cron → 0 0 * * *`, `POST`).

## Secrets

Set these secrets in **Vercel Project Environment Variables** (for `/api/cron/sync-neo4j-tree` and `/api/neo4j-members`) and/or **Supabase Edge Function Secrets** (for `flc-tree-sync`):

- `NEO4J_URI` (e.g. `neo4j+s://<host>:7687`)
- `NEO4J_USER`
- `NEO4J_PASSWORD`
- `NEO4J_DATABASE` (optional, default `neo4j`)
- `SUPABASE_URL` & `SUPABASE_SERVICE_ROLE_KEY` (auto-injected inside Supabase Edge Functions; set in Vercel for `/api/cron/sync-neo4j-tree`)
- `CRON_SECRET` / `TREE_SYNC_KEY` (optional shared secret for cron authentication)
