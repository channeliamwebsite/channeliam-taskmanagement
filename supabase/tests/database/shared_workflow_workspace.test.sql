-- 074: shared workflow workspace -- participants read the whole item, write
-- rules unchanged, videos, deliverable lifetime. Run: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixtures (workspace SW1): ad ADMIN, wr writer, de designer, po posting
-- employee (publisher, no stage task yet), xx employee in the SAME workspace
-- with no part in the item. Test users get unused IM9xx codes (no sequence use).
create function pg_temp.rehearsal_code() returns text language sql volatile as $$
  select 'IM' || lpad(n::text, 3, '0') from generate_series(999, 100, -1) n
  where not exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad(n::text, 3, '0'))
  limit 1
$$;
alter table public.hr_employee_profiles alter column employee_code set default pg_temp.rehearsal_code();
insert into auth.users (id, email, raw_user_meta_data) values ('f3000000-0000-4000-8000-000000000001', 'ad@sw.test', '{"full_name":"AD"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f3000000-0000-4000-8000-000000000002', 'wr@sw.test', '{"full_name":"WR"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f3000000-0000-4000-8000-000000000003', 'de@sw.test', '{"full_name":"DE"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f3000000-0000-4000-8000-000000000004', 'po@sw.test', '{"full_name":"PO"}');
insert into auth.users (id, email, raw_user_meta_data) values ('f3000000-0000-4000-8000-000000000005', 'xx@sw.test', '{"full_name":"XX"}');
update public.profiles set role = 'ADMIN' where id = 'f3000000-0000-4000-8000-000000000001';
insert into public.workspaces (id, name, created_by) values ('f4000000-0000-4000-8000-000000000001', 'SW1', 'f3000000-0000-4000-8000-000000000001');
insert into public.workspace_members (workspace_id, user_id)
select 'f4000000-0000-4000-8000-000000000001', u from unnest(array[
  'f3000000-0000-4000-8000-000000000001', 'f3000000-0000-4000-8000-000000000002', 'f3000000-0000-4000-8000-000000000003',
  'f3000000-0000-4000-8000-000000000004', 'f3000000-0000-4000-8000-000000000005']::uuid[]) u
on conflict do nothing;
create temporary table ids (k text primary key, v uuid);
grant all on ids to authenticated, service_role;
insert into ids values ('project', (select id from public.projects where workspace_id = 'f4000000-0000-4000-8000-000000000001' and is_default));
create function pg_temp.id(text) returns uuid language sql stable as $$ select v from ids where k = $1 $$;
create function pg_temp.as_user(text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', $1, 'role', 'authenticated')::text, true)
$$;

set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000001');
insert into ids values ('item', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Launch post',
  p_assignee_ids => array['f3000000-0000-4000-8000-000000000001']::uuid[], p_workflow_type => 'CREATIVE'));
insert into ids values ('writing', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Caption',
  p_assignee_ids => array['f3000000-0000-4000-8000-000000000002']::uuid[], p_stage_kind => 'WRITING', p_parent_task_id => pg_temp.id('item')));
insert into ids values ('creative', public.create_workflow_task(p_project_id => pg_temp.id('project'), p_title => 'Reel',
  p_assignee_ids => array['f3000000-0000-4000-8000-000000000003']::uuid[], p_stage_kind => 'CREATIVE', p_parent_task_id => pg_temp.id('item')));
insert into public.task_publications (work_item_id, destination, assignee_id)
values (pg_temp.id('item'), 'INSTAGRAM', 'f3000000-0000-4000-8000-000000000004');
reset role;

-- ---------------------------------------------------------------------------
-- Read access: the whole item for participants, nothing for others
-- ---------------------------------------------------------------------------
set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000003');
select is((select count(*)::int from public.tasks where id in (pg_temp.id('item'), pg_temp.id('writing'), pg_temp.id('creative'))), 3,
  'the designer sees the item and both stages');
select is((select count(*)::int from public.task_assignees where task_id = pg_temp.id('writing')), 1, 'the designer sees who writes');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000004');
select is((select count(*)::int from public.tasks where id in (pg_temp.id('item'), pg_temp.id('writing'), pg_temp.id('creative'))), 3,
  'the posting employee (publisher, before handover) sees the whole item');
select is((select count(*)::int from public.task_publications where work_item_id = pg_temp.id('item')), 1, 'the posting employee sees the platforms');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000005');
select is((select count(*)::int from public.tasks where id in (pg_temp.id('item'), pg_temp.id('writing'), pg_temp.id('creative'))), 0,
  'an unrelated employee in the same workspace sees nothing');

-- ---------------------------------------------------------------------------
-- Writing: the writer's submission (a stage comment) reaches creative and posting
-- ---------------------------------------------------------------------------
select pg_temp.as_user('f3000000-0000-4000-8000-000000000002');
select lives_ok(format($$ insert into public.task_comments (task_id, user_id, comment) values (%L, %L, %L) $$,
  pg_temp.id('writing'), 'f3000000-0000-4000-8000-000000000002', 'Writing submission: {"headline":"H","caption":"C","body":""}'),
  'the writer submits writing on their stage');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000003');
select is((select count(*)::int from public.task_comments where task_id = pg_temp.id('writing')), 1, 'the designer reads the writing');
select throws_ok(format($$ insert into public.task_comments (task_id, user_id, comment) values (%L, %L, 'x') $$,
  pg_temp.id('writing'), 'f3000000-0000-4000-8000-000000000003'), '42501', null, 'the designer cannot write on the writing stage');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), '[{"kind":"LINK","url":"https://a.com"}]') $$,
  pg_temp.id('writing')), '42501', null, 'the designer cannot attach to the writing stage');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000004');
select is((select count(*)::int from public.task_comments where task_id = pg_temp.id('writing')), 1, 'the posting employee reads the writing');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000005');
select is((select count(*)::int from public.task_comments where task_id = pg_temp.id('writing')), 0, 'an unrelated employee cannot read it');
reset role;

-- ---------------------------------------------------------------------------
-- Creative: videos, kept while in review, kept once approved
-- ---------------------------------------------------------------------------
insert into ids values ('v1', gen_random_uuid()), ('v2', gen_random_uuid()), ('big', gen_random_uuid());
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('verification-attachments', pg_temp.id('creative') || '/' || pg_temp.id('v1') || '.mp4', 'f3000000-0000-4000-8000-000000000003', '{"mimetype":"video/mp4","size":20000000}'),
  ('verification-attachments', pg_temp.id('creative') || '/' || pg_temp.id('v2') || '.mp4', 'f3000000-0000-4000-8000-000000000003', '{"mimetype":"video/mp4","size":30000000}'),
  ('verification-attachments', pg_temp.id('creative') || '/' || pg_temp.id('big') || '.mp4', 'f3000000-0000-4000-8000-000000000003', '{"mimetype":"video/mp4","size":60000000}');
select is((select file_size_limit from storage.buckets where id = 'verification-attachments'), 52428800::bigint, 'bucket allows 50 MB');
select ok((select 'video/mp4' = any(allowed_mime_types) from storage.buckets where id = 'verification-attachments'), 'bucket allows MP4');
update public.tasks set status = 'IN_PROGRESS' where id = pg_temp.id('creative');

set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000003');
select lives_ok(format($$ insert into storage.objects (bucket_id, name, owner_id, metadata) values ('verification-attachments', %L, %L, '{"mimetype":"video/webm","size":10}') $$,
  pg_temp.id('creative') || '/' || gen_random_uuid() || '.webm', 'f3000000-0000-4000-8000-000000000003'), 'the designer may upload a video to their stage');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), %L::jsonb) $$, pg_temp.id('creative'),
  json_build_array(json_build_object('kind', 'VIDEO', 'path', pg_temp.id('creative') || '/' || pg_temp.id('big') || '.mp4'))), '22023', null, 'videos over 50 MB are rejected');
select throws_ok(format($$ select public.add_verification_attachments(%L, gen_random_uuid(), %L::jsonb) $$, pg_temp.id('creative'),
  json_build_array(json_build_object('kind', 'IMAGE', 'path', pg_temp.id('creative') || '/' || pg_temp.id('v1') || '.mp4'))), '22023', null, 'a video cannot pass as an image');
select is((select public.add_verification_attachments(pg_temp.id('creative'), gen_random_uuid(),
  json_build_array(json_build_object('kind', 'VIDEO', 'path', pg_temp.id('creative') || '/' || pg_temp.id('v1') || '.mp4', 'name', 'reel v1.mp4'))::jsonb)), 1, 'the designer submits a video');
select is((select expires_at::text from public.task_attachments where storage_path like '%' || pg_temp.id('v1') || '%'), 'infinity', 'a submission is kept while in review');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000004');
select is((select count(*)::int from public.task_attachments where task_id = pg_temp.id('creative')), 1, 'the posting employee sees the creative');
select is((select count(*)::int from storage.objects where name like pg_temp.id('creative') || '/' || pg_temp.id('v1') || '%'), 1, 'the posting employee can open the video file');
select pg_temp.as_user('f3000000-0000-4000-8000-000000000005');
select is((select count(*)::int from storage.objects where name like pg_temp.id('creative') || '/%'), 0, 'an unrelated employee cannot open the files');
reset role;

-- Review: send back, resubmit, approve.
update public.tasks set status = 'IN_REVIEW' where id = pg_temp.id('creative');
update public.tasks set status = 'IN_PROGRESS' where id = pg_temp.id('creative');
select ok((select expires_at between now() + interval '11 hours' and now() + interval '13 hours' from public.task_attachments where storage_path like '%' || pg_temp.id('v1') || '%'),
  'a sent-back submission gets the 12 h retention');
set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000003');
select is((select public.add_verification_attachments(pg_temp.id('creative'), gen_random_uuid(),
  json_build_array(json_build_object('kind', 'VIDEO', 'path', pg_temp.id('creative') || '/' || pg_temp.id('v2') || '.mp4', 'name', 'reel v2.mp4'))::jsonb)), 1, 'the designer resubmits');
reset role;
update public.tasks set status = 'IN_REVIEW' where id = pg_temp.id('creative');
update public.tasks set status = 'COMPLETED' where id = pg_temp.id('creative');
select is((select expires_at::text from public.task_attachments where storage_path like '%' || pg_temp.id('v2') || '%'), 'infinity', 'the approved creative is kept permanently');
select is((select count(*)::int from public.task_attachments where task_id = pg_temp.id('creative')), 2, 'both versions stay in the history');

-- Cleanup never touches the approved deliverable.
update public.task_attachments set expires_at = now() - interval '1 minute' where storage_path like '%' || pg_temp.id('v1') || '%';
set local role service_role;
select is((select count(*)::int from public.verification_cleanup_candidates() where storage_path like '%' || pg_temp.id('v2') || '%'), 0, 'cleanup skips the approved creative');
select is((select count(*)::int from public.verification_cleanup_candidates() where storage_path like '%' || pg_temp.id('v1') || '%'), 1, 'cleanup removes the superseded version');
reset role;

-- References on the item keep the plain retention window.
set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000001');
insert into ids values ('ref', gen_random_uuid());
reset role;
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('verification-attachments', pg_temp.id('item') || '/' || pg_temp.id('ref') || '.png', 'f3000000-0000-4000-8000-000000000001', '{"mimetype":"image/png","size":100}');
set local role authenticated;
select pg_temp.as_user('f3000000-0000-4000-8000-000000000001');
select is((select public.add_verification_attachments(pg_temp.id('item'), gen_random_uuid(),
  json_build_array(json_build_object('kind', 'IMAGE', 'path', pg_temp.id('item') || '/' || pg_temp.id('ref') || '.png'))::jsonb)), 1, 'admin adds a reference image');
select ok((select expires_at < now() + interval '13 hours' from public.task_attachments where storage_path like '%' || pg_temp.id('ref') || '%'), 'reference images keep the 12 h window');
reset role;

select * from finish();
rollback;
