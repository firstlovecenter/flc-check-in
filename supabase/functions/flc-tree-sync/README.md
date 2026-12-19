# flc-tree-sync Edge Function

Mirrors the FL Admin Portal church spine (Denomination through Bacenta), active
leader/admin edges, and member profiles from Neo4j into Supabase using
`apply_graph_snapshot` and `refresh_member_profiles_from_graph`.

## Schedule

Supabase Cron invokes this function every 15 minutes through the
`flc-neo4j-tree-sync-15m` job. The job reads `project_url`, `project_anon_key`,
and `tree_sync_key` from Supabase Vault. The same `TREE_SYNC_KEY` value must be
configured as an Edge Function secret.

Scheduled requests are authenticated with `x-tree-sync-key`. Manual requests
may instead provide a valid FLC JWT belonging to a denomination leader/admin.

## Edge Function Secrets

- `NEO4J_URI`, `NEO4J_USER`, `NEO4J_PASSWORD`
- `NEO4J_DATABASE` (optional; defaults to `neo4j`)
- `TREE_SYNC_KEY` (required for scheduled sync)
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` (provided by Supabase)
