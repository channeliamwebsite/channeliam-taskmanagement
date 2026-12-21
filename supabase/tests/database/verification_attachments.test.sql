-- 073: verification attachments (access, validation, cleanup helpers) and the
-- work item delete guard. Run: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures: ad ADMIN (creates items), de INDIVIDUAL stage owner, xx INDIVIDUAL
-- in another workspace (no access), om OPERATIONAL_MANAGER.
-- Test users must not consume real employee codes: sequences are not rolled
-- back (running this on production would burn codes). Inside this rolled-back
-- transaction the column default picks an unused IM9xx code instead.
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();
insert into auth.users (id, email, raw_user_meta_data) values ('f1000000-0000-4000-8000-000000000001', 'ad@va.test', '{"full_name":"AD"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f1000000-0000-4000-8000-000000000002', 'de@va.test', '{"full_name":"DE"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f1000000-0000-4000-8000-000000000003', 'xx@va.test', '{"full_name":"XX"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f1000000-0000-4000-8000-000000000004', 'om@va.test', '{"full_name":"OM"}');
update public.profiles set role = 'ADMIN' where id = 'f1000000-0000-4000-8000-000000000001';
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'f1000000-0000-4000-8000-000000000004';
insert into public.workspaces (id, name, created_by) values
  ('f2000000-0000-4000-8000-000000000001', 'VA1', 'f1000000-0000-4000-8000-000000000001'),
  ('f2000000-0000-4000-8000-000000000002', 'VA2', 'f1000000-0000-4000-8000-000000000003');
insert into public.workspace_members (workspace_id, user_id) values
  ('f2000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001'),
  ('f2000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000002'),
  ('f2000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000003')
on conflict do nothing;
create temporary table ids (k text primary key, v uuid);
grant all on ids to authenticated;
insert into ids values ('project', (select id from public.projects where workspace_id = 'f2000000-0000-4000-8000-000000000001' and is_default));

set local role authenticated;
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000001","role":"authenticated"}';
insert into ids values ('item', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Creative item',
  p_assignee_ids => array['f1000000-0000-4000-8000-000000000001']::uuid[], p_workflow_type => 'CREATIVE'));
insert into ids values ('stage', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Poster',
  p_assignee_ids => array['f1000000-0000-4000-8000-000000000002']::uuid[], p_stage_kind => 'CREATIVE',
  p_parent_task_id => (select v from ids where k = 'item')));
insert into ids values ('empty', public.create_workflow_task(
  p_project_id => (select v from ids where k = 'project'), p_title => 'Untouched item',
  p_assignee_ids => array['f1000000-0000-4000-8000-000000000001']::uuid[], p_workflow_type => 'CREATIVE'));
reset role;

-- Uploaded objects (as if through the storage API): one by de, one by xx.
insert into ids values ('obj', gen_random_uuid()), ('obj2', gen_random_uuid());
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('verification-attachments', (select v from ids where k = 'stage') || '/' || (select v from ids where k = 'obj') || '.png',
   'f1000000-0000-4000-8000-000000000002', '{"mimetype":"image/png","size":1024}'),
  ('verification-attachments', (select v from ids where k = 'stage') || '/' || (select v from ids where k = 'obj2') || '.png',
   'f1000000-0000-4000-8000-000000000003', '{"mimetype":"image/png","size":1024}');

select is((select public from storage.buckets where id = 'verification-attachments'), false, 'bucket is private');
select ok((select file_size_limit from storage.buckets where id = 'verification-attachments') in (10485760, 52428800), 'bucket limit is 10 MB (073) or 50 MB with videos (074)');

-- ---------------------------------------------------------------------------
-- Outsider: no access to the task, its rows or its objects
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), '[{"kind":"LINK","url":"https://a.com"}]') $$,
  (select v from ids where k = 'stage')), '42501', null, 'an employee without task access cannot attach');
select is((select count(*)::int from storage.objects where bucket_id = 'verification-attachments'), 0, 'an outsider cannot see the objects');

-- ---------------------------------------------------------------------------
-- Stage owner submits
-- ---------------------------------------------------------------------------
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok(format($$ insert into public.task_attachments (task_id, file_name, file_url, kind, expires_at) values (%L, 'x', 'x', 'IMAGE', now() + interval '1 year') $$,
  (select v from ids where k = 'stage')), '42501', null, 'clients cannot write the verification columns directly');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), '[{"kind":"LINK","url":"http://a.com"}]') $$,
  (select v from ids where k = 'stage')), '22023', null, 'http links are rejected');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), %L::jsonb) $$,
  (select v from ids where k = 'stage'),
  json_build_array(json_build_object('kind', 'IMAGE', 'path', (select v from ids where k = 'stage') || '/' || (select v from ids where k = 'obj2') || '.png', 'name', 'x.png'))),
  '22023', null, 'an object uploaded by someone else cannot be claimed');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), '[{"kind":"LINK","url":"https://a.com"}]', 1000) $$,
  (select v from ids where k = 'stage')), '22023', null, 'retention is bounded');
select is((select public.add_verification_attachments((select v from ids where k = 'stage'), gen_random_uuid(),
  json_build_array(
    json_build_object('kind', 'IMAGE', 'path', (select v from ids where k = 'stage') || '/' || (select v from ids where k = 'obj') || '.png', 'name', 'poster.png', 'description', 'final'),
    json_build_object('kind', 'LINK', 'url', 'https://drive.example.com/f', 'name', 'Drive'))::jsonb)), 2, 'owner attaches an image and a link');
select is((select format('%s|%s|%s', kind, file_size, (expires_at = 'infinity' or expires_at between now() + interval '11 hours' and now() + interval '13 hours')::text)
  from public.task_attachments where kind = 'IMAGE'), 'IMAGE|1024|true', 'image row records size and its expiry (12 h, or kept while in review with 074)');
select is((select count(*)::int from storage.objects where bucket_id = 'verification-attachments'), 2, 'the stage owner can read objects of their task');
select throws_ok($$ select * from public.verification_cleanup_candidates() $$, '42501', null, 'employees cannot run the cleanup query');
select throws_ok($$ select public.mark_verification_attachments_expired(array[gen_random_uuid()]) $$, '42501', null, 'employees cannot mark rows expired');

-- Admin and Operational Manager can see the rows.
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.task_attachments where kind in ('IMAGE', 'LINK')), 2, 'admin sees the submission');
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000004","role":"authenticated"}';
select is((select count(*)::int from public.task_attachments where kind in ('IMAGE', 'LINK')), 2, 'operational manager sees the submission');

-- Reference materials live on the work item: coordinators add, stage owners read.
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select public.add_verification_attachments((select v from ids where k = 'item'), gen_random_uuid(),
  '[{"kind":"LINK","url":"https://brief.example.com/ref","name":"Brief"}]'::jsonb)), 1, 'admin adds a reference link to the item');
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000002","role":"authenticated"}';
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), '[{"kind":"LINK","url":"https://a.com"}]') $$,
  (select v from ids where k = 'item')), '42501', null, 'a stage owner cannot add reference materials');
select is((select count(*)::int from public.task_attachments where task_id = (select v from ids where k = 'item')), 1,
  'the stage owner can read the item references');
reset role;

-- ---------------------------------------------------------------------------
-- Cleanup helpers (service role): only expired rows and old orphans
-- ---------------------------------------------------------------------------
set local role service_role;
select is((select count(*)::int from public.verification_cleanup_candidates()), 0, 'nothing is returned before expiry (the unclaimed object is still recent)');
reset role;
update public.task_attachments set expires_at = now() - interval '1 minute' where kind = 'IMAGE';
update storage.objects set created_at = now() - interval '1 day'
  where name like '%' || (select v from ids where k = 'obj2') || '%';
set local role service_role;
select is((select count(*)::int from public.verification_cleanup_candidates()), 2, 'expired image and old orphan are returned');
select is((select public.mark_verification_attachments_expired(array(select attachment_id from public.verification_cleanup_candidates() where attachment_id is not null))),
  1, 'expired row marked');
select is((select public.mark_verification_attachments_expired(array(select id from public.task_attachments))), 0, 'marking again is a no-op (retry-safe; the live link is untouched)');
reset role;
select is((select count(*)::int from public.task_attachments where task_id = (select v from ids where k = 'stage')), 2, 'rows are kept as history after expiry');

-- ---------------------------------------------------------------------------
-- Work item delete guard
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok(format($$ delete from public.tasks where id = %L $$, (select v from ids where k = 'item')), 'P0001', null,
  'an item with attachments (history) cannot be deleted');
select lives_ok(format($$ update public.tasks set status = 'CANCELLED' where id = %L $$, (select v from ids where k = 'item')), 'it can be cancelled instead');
select lives_ok(format($$ delete from public.tasks where id = %L $$, (select v from ids where k = 'empty')), 'an untouched item can be deleted');
select is((select count(*)::int from public.tasks where id = (select v from ids where k = 'empty')), 0, 'untouched item is gone');

select * from finish();
rollback;
