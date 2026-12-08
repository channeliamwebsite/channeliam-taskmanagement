-- Migration 065: the Super Admin is strictly read-only for task collaboration.
-- It still reads comments, attachments and time, but can no longer comment,
-- attach files or log time (or edit/delete its own earlier rows). Admins,
-- Operational Managers and Individuals keep exactly their 002 rights.
-- Everything is rolled back.
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures (as postgres)
--   W department workspace: ad (admin), iv (individual, assignee of T)
--   om = Operational Manager, sa = Super Admin (members of nothing)
--   legacy rows written by the Super Admin before 065: one comment,
--   one attachment, one time entry
insert into auth.users (id, email, raw_user_meta_data) values
  ('e6000000-0000-4000-8000-000000000001', 'sa@sro.test', '{"full_name":"SA"}'),
  ('e6000000-0000-4000-8000-000000000002', 'om@sro.test', '{"full_name":"OM"}'),
  ('e6000000-0000-4000-8000-000000000003', 'ad@sro.test', '{"full_name":"AD"}'),
  ('e6000000-0000-4000-8000-000000000004', 'iv@sro.test', '{"full_name":"IV"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'e6000000-0000-4000-8000-000000000001';
update public.profiles set role = 'OPERATIONAL_MANAGER' where id = 'e6000000-0000-4000-8000-000000000002';
update public.profiles set role = 'ADMIN' where id = 'e6000000-0000-4000-8000-000000000003';
insert into public.workspaces (id, name, created_by) values
  ('e5000000-0000-4000-8000-000000000001', 'SRO', 'e6000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id) values
  ('e5000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000003'),
  ('e5000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000004');
insert into public.projects (id, workspace_id, name, created_by) values
  ('e4000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-000000000001', 'P', 'e6000000-0000-4000-8000-000000000003');
insert into public.tasks (id, project_id, title, created_by) values
  ('e3000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001', 'T', 'e6000000-0000-4000-8000-000000000003');
insert into public.task_assignees (task_id, user_id, is_primary) values
  ('e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000004', true);
insert into public.task_comments (id, task_id, user_id, comment) values
  ('e2000000-0000-4000-8000-000000000001', 'e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', 'Legacy SA comment');
insert into public.task_attachments (id, task_id, uploaded_by, file_name, file_url) values
  ('e2000000-0000-4000-8000-000000000002', 'e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', 'sa.txt', 'https://files.example.com/sa.txt');
insert into public.time_entries (id, task_id, user_id, started_at, ended_at) values
  ('e2000000-0000-4000-8000-000000000003', 'e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001',
   '2026-12-01 09:00+00', '2026-12-01 09:30+00');

set local role authenticated;

-- Super Admin: reads everything, writes nothing
set local request.jwt.claims to '{"sub":"e6000000-0000-4000-8000-000000000001","role":"authenticated"}';
select is((select count(*)::int from public.task_comments where task_id = 'e3000000-0000-4000-8000-000000000001'), 1,
  'the Super Admin still reads the task comments');
select is((select count(*)::int from public.task_attachments where task_id = 'e3000000-0000-4000-8000-000000000001'), 1,
  'the Super Admin still reads the task attachments');
select is((select count(*)::int from public.time_entries where task_id = 'e3000000-0000-4000-8000-000000000001'), 1,
  'the Super Admin still reads time on the task');
select throws_ok($$ insert into public.task_comments (task_id, user_id, comment)
  values ('e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', 'SA comment') $$,
  '42501', null, 'the Super Admin cannot post a comment');
select is_empty($$ update public.task_comments set comment = 'Edited' where id = 'e2000000-0000-4000-8000-000000000001' returning id $$,
  'the Super Admin cannot edit its earlier comment');
select is_empty($$ delete from public.task_comments where id = 'e2000000-0000-4000-8000-000000000001' returning id $$,
  'the Super Admin cannot delete its earlier comment');
select throws_ok($$ insert into public.task_attachments (task_id, uploaded_by, file_name, file_url)
  values ('e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', 'x.txt', 'https://files.example.com/x.txt') $$,
  '42501', null, 'the Super Admin cannot attach a file');
select is_empty($$ delete from public.task_attachments where id = 'e2000000-0000-4000-8000-000000000002' returning id $$,
  'the Super Admin cannot delete its earlier attachment');
select throws_ok($$ insert into public.time_entries (task_id, user_id, started_at, ended_at)
  values ('e3000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', '2026-12-02 09:00+00', '2026-12-02 10:00+00') $$,
  '42501', null, 'the Super Admin cannot log time');
select is_empty($$ update public.time_entries set description = 'x' where id = 'e2000000-0000-4000-8000-000000000003' returning id $$,
  'the Super Admin cannot edit its earlier time entry');
select is_empty($$ delete from public.time_entries where id = 'e2000000-0000-4000-8000-000000000003' returning id $$,
  'the Super Admin cannot delete its earlier time entry');

-- Individual (assignee): unchanged
set local request.jwt.claims to '{"sub":"e6000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($$ insert into public.task_comments (id, task_id, comment)
  values ('e2000000-0000-4000-8000-000000000011', 'e3000000-0000-4000-8000-000000000001', 'Individual comment') $$,
  'the individual comments on the assigned task');
select isnt_empty($$ update public.task_comments set comment = 'Individual comment, edited'
  where id = 'e2000000-0000-4000-8000-000000000011' returning id $$, 'the individual edits its own comment');
select lives_ok($$ insert into public.task_attachments (task_id, file_name, file_url)
  values ('e3000000-0000-4000-8000-000000000001', 'iv.txt', 'https://files.example.com/iv.txt') $$,
  'the individual attaches a file');
select lives_ok($$ insert into public.time_entries (task_id, started_at, ended_at)
  values ('e3000000-0000-4000-8000-000000000001', '2026-12-03 09:00+00', '2026-12-03 10:00+00') $$,
  'the individual logs time');
select isnt_empty($$ delete from public.task_comments where id = 'e2000000-0000-4000-8000-000000000011' returning id $$,
  'the individual deletes its own comment');

-- Admin (task creator): unchanged, including moderating others' comments
set local request.jwt.claims to '{"sub":"e6000000-0000-4000-8000-000000000003","role":"authenticated"}';
select lives_ok($$ insert into public.task_comments (task_id, comment)
  values ('e3000000-0000-4000-8000-000000000001', 'Admin comment') $$, 'the admin comments');
select isnt_empty($$ delete from public.task_comments where id = 'e2000000-0000-4000-8000-000000000001' returning id $$,
  'the admin still moderates comments on its task');

-- Operational Manager: unchanged
set local request.jwt.claims to '{"sub":"e6000000-0000-4000-8000-000000000002","role":"authenticated"}';
select lives_ok($$ insert into public.task_comments (task_id, comment)
  values ('e3000000-0000-4000-8000-000000000001', 'OM comment') $$, 'the Operational Manager comments');

select * from finish();
rollback;
