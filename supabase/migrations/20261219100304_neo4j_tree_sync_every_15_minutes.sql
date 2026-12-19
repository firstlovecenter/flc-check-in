-- Keep the canonical Neo4j hierarchy snapshot fresh without relying on an
-- app login. The function independently validates TREE_SYNC_KEY before it
-- uses its server-side Neo4j credentials or Supabase service role.
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

-- Replacing the named job makes this migration safe to re-apply.
select cron.unschedule(jobid)
  from cron.job
 where jobname = 'flc-neo4j-tree-sync-15m';

select cron.schedule(
  'flc-neo4j-tree-sync-15m',
  '*/15 * * * *',
  $job$
    select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url')
             || '/functions/v1/flc-tree-sync',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'project_anon_key'),
        'x-tree-sync-key', (select decrypted_secret from vault.decrypted_secrets where name = 'tree_sync_key')
      ),
      body := jsonb_build_object('reason', 'scheduled', 'scheduled_at', now()),
      timeout_milliseconds := 60000
    );
  $job$
);
