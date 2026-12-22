-- Rollback of 076 (browser push). Removes the delivery hook, the column and
-- the subscriptions table (subscriptions are dropped with it; browsers simply
-- stop receiving pushes). Notifications themselves are kept. pg_net stays
-- installed (harmless, may be used elsewhere). Remove the Vault secrets
-- push_deliver_url / push_webhook_secret separately if no longer wanted.
begin;
drop trigger if exists enqueue_push on public.notifications;
drop function if exists private.enqueue_push();
alter table public.notifications drop column if exists push_sent_at;
drop function if exists public.save_push_subscription(text, text, text, text);
drop table if exists public.push_subscriptions;
delete from supabase_migrations.schema_migrations where version = '076';
commit;
