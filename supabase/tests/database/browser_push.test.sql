-- 076: browser push -- subscriptions (RLS, save function), the one-push claim
-- column and the delivery hook. One transaction, always rolled back: a queued
-- pg_net request is rolled back too, so nothing is ever sent.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures: wr and de, two active employees.
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000002', 'wr@ah.test', '{"full_name":"WR"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f5000000-0000-4000-8000-000000000003', 'de@ah.test', '{"full_name":"DE"}');
create function pg_temp.as_user(text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', $1, 'role', 'authenticated')::text, true)
$$;
insert into public.notifications (user_id, type, title) values ('f5000000-0000-4000-8000-000000000002', 'TASK_ASSIGNED', 'Before push');

-- ---------------------------------------------------------------------------
-- Push subscriptions
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000002');
select lives_ok($$ select public.save_push_subscription('https://fcm.googleapis.com/fcm/send/ah-test-1', 'pk', 'au', 'Chrome') $$,
  'the writer enables notifications');
select is((select count(*)::int from public.push_subscriptions), 1, 'the writer sees their subscription');
select throws_ok($$ insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values ('f5000000-0000-4000-8000-000000000002', 'https://x.test/a', 'k', 'a') $$,
  '42501', null, 'subscriptions cannot be inserted directly');
select throws_ok($$ select public.save_push_subscription('http://insecure.test/a', 'pk', 'au') $$, '23514', null, 'a non-HTTPS endpoint is refused');
select throws_ok($$ update public.notifications set push_sent_at = now() where user_id = 'f5000000-0000-4000-8000-000000000002' $$,
  '42501', null, 'users cannot mark a notification as pushed');
select pg_temp.as_user('f5000000-0000-4000-8000-000000000003');
select is((select count(*)::int from public.push_subscriptions), 0, 'another user cannot see it');
select lives_ok($$ delete from public.push_subscriptions $$, 'deleting runs (own rows only)');
reset role;
select is((select count(*)::int from public.push_subscriptions where user_id = 'f5000000-0000-4000-8000-000000000002'), 1,
  'another user cannot delete it');
set local role authenticated;
select pg_temp.as_user('f5000000-0000-4000-8000-000000000003');
select lives_ok($$ select public.save_push_subscription('https://fcm.googleapis.com/fcm/send/ah-test-1', 'pk2', 'au2') $$,
  'the same browser signed in as the designer');
reset role;
select is((select user_id from public.push_subscriptions where endpoint = 'https://fcm.googleapis.com/fcm/send/ah-test-1'),
  'f5000000-0000-4000-8000-000000000003'::uuid, 'the endpoint moves to the signed-in user');
set local role anon;
select throws_ok($$ select public.save_push_subscription('https://x.test/b', 'k', 'a') $$, '42501', null, 'anon cannot subscribe');
reset role;

-- ---------------------------------------------------------------------------
-- Delivery hook: queued only for subscribed recipients, once configured
-- ---------------------------------------------------------------------------
create temporary table qcount as select count(*) as n from net.http_request_queue;
-- Unsubscribed recipient (writer's endpoint moved to the designer): never queued.
insert into public.notifications (user_id, type, title) values ('f5000000-0000-4000-8000-000000000002', 'TASK_ASSIGNED', 'No subscription');
select is((select count(*) from net.http_request_queue), (select n from qcount), 'nothing is queued for a user without a subscription');
-- Configure Vault inside this rolled-back transaction when it is not set yet
-- (the queued request is rolled back too: nothing is ever sent).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'push_deliver_url') then
    perform vault.create_secret('https://example.test/api/push/deliver', 'push_deliver_url');
  end if;
  if not exists (select 1 from vault.secrets where name = 'push_webhook_secret') then
    perform vault.create_secret('rehearsal-secret', 'push_webhook_secret');
  end if;
end $$;
insert into public.notifications (user_id, type, title) values ('f5000000-0000-4000-8000-000000000003', 'TASK_COMMENT', 'A comment');
select is((select count(*) from net.http_request_queue), (select n from qcount), 'minor types (comments) are not pushed');
insert into public.notifications (user_id, type, title) values ('f5000000-0000-4000-8000-000000000003', 'TASK_ASSIGNED', 'Assigned');
select is((select count(*) from net.http_request_queue), (select n from qcount) + 1, 'an assignment for a subscribed user is queued once');
select ok((select convert_from(body, 'UTF8') like '%notification_id%' from net.http_request_queue order by id desc limit 1), 'the request carries only the notification id');

select * from finish();
rollback;
