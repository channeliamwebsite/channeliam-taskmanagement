-- =============================================================================
-- 076: Chrome / browser push notifications
--
-- Every in-app notice of the pushed types (assignments, status changes such as
-- the 075 hand-off / send-back notices, completions, due soon, overdue) is also
-- delivered as a browser push to the recipient's subscribed browsers. The
-- in-app notification system stays the source; push is an extra delivery.
--
-- Changes (additive; no row is deleted or rewritten, no existing policy or
-- grant is widened):
--   1. public.push_subscriptions: one row per browser endpoint. RLS: a user
--      reads and deletes only their own rows; rows are written only through
--      public.save_push_subscription (the endpoint moves to whoever is signed
--      in on that browser now).
--   2. public.notifications.push_sent_at: set once by the delivery route
--      (service role) to claim a notification -> no duplicate pushes. Not
--      writable by users (only update (is_read) is granted, 002).
--   3. private.enqueue_push + trigger on notifications: for the pushed types,
--      when the recipient has a subscription, posts {"notification_id"} to the
--      app's delivery route (/api/push/deliver) with pg_net. URL and bearer
--      secret come from Supabase Vault (names push_deliver_url,
--      push_webhook_secret), never from this file. Missing configuration or
--      any pg_net error never blocks the notification itself.
--
-- Needs: pg_net (installed here), Vault secrets push_deliver_url and
-- push_webhook_secret, app env NEXT_PUBLIC_VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY,
-- VAPID_SUBJECT and PUSH_WEBHOOK_SECRET (same value as the Vault secret).
-- Until the Vault secrets exist nothing is sent.
-- Unchanged: notifications themselves, 075 workflow rules, HR, attendance,
-- leave and geofencing.
-- Rollback: supabase/rollbacks/076_browser_push.down.sql
-- =============================================================================

create extension if not exists pg_net with schema extensions;

-- 1. Browser push subscriptions -------------------------------------------------
create table public.push_subscriptions (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references public.profiles (id) on delete cascade,
  endpoint        text not null unique,
  p256dh          text not null,
  auth            text not null,
  user_agent      text,
  created_at      timestamptz not null default now(),
  last_success_at timestamptz,
  failure_count   integer not null default 0,
  constraint push_subscriptions_endpoint_https check (endpoint ~ '^https://' and length(endpoint) <= 2048),
  constraint push_subscriptions_keys_size check (length(p256dh) between 1 and 200 and length(auth) between 1 and 100),
  constraint push_subscriptions_user_agent_size check (user_agent is null or length(user_agent) <= 400)
);
create index push_subscriptions_user_idx on public.push_subscriptions (user_id);
alter table public.push_subscriptions enable row level security;

create policy "push_subscriptions: own rows" on public.push_subscriptions
  for select to authenticated using (user_id = (select auth.uid()) and (select private.current_user_role()) is not null);
create policy "push_subscriptions: delete own" on public.push_subscriptions
  for delete to authenticated using (user_id = (select auth.uid()));

revoke all on public.push_subscriptions from anon, authenticated;
grant select, delete on public.push_subscriptions to authenticated;
grant all on public.push_subscriptions to service_role;

-- The only way to add a subscription. A browser endpoint belongs to whoever is
-- signed in on that browser now, so an older row for the same endpoint (an
-- earlier user of that browser) is replaced.
create or replace function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_user_agent text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or (select private.current_user_role()) is null then
    raise exception 'Sign in with an active account to enable notifications' using errcode = '42501';
  end if;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent)
  values (v_uid, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 400))
  on conflict (endpoint) do update
    set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth,
        user_agent = excluded.user_agent, created_at = now(), last_success_at = null, failure_count = 0;
end;
$$;
revoke all on function public.save_push_subscription(text, text, text, text) from public, anon;
grant execute on function public.save_push_subscription(text, text, text, text) to authenticated;

-- 2. One push per notification ---------------------------------------------------
alter table public.notifications add column push_sent_at timestamptz;

-- 3. Delivery hook --------------------------------------------------------------
create or replace function private.enqueue_push()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_url text;
  v_secret text;
begin
  if not exists (select 1 from public.push_subscriptions s where s.user_id = new.user_id) then
    return null;
  end if;
  begin
    select decrypted_secret into v_url from vault.decrypted_secrets where name = 'push_deliver_url';
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_webhook_secret';
    if v_url is null or v_secret is null or v_url !~ '^https://' then
      return null;
    end if;
    perform net.http_post(
      url := v_url,
      body := jsonb_build_object('notification_id', new.id),
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
      timeout_milliseconds := 10000
    );
  exception when others then
    raise warning 'Push delivery not queued for notification %: %', new.id, sqlerrm;
  end;
  return null;
end;
$$;
revoke all on function private.enqueue_push() from public, anon, authenticated;

create trigger enqueue_push
  after insert on public.notifications
  for each row
  when (new.type in ('TASK_ASSIGNED', 'TASK_STATUS_CHANGED', 'TASK_COMPLETED', 'TASK_DUE_SOON', 'TASK_OVERDUE'))
  execute function private.enqueue_push();
