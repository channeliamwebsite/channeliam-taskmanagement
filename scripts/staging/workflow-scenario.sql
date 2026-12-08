-- =============================================================================
-- TaskManagement 2.0 -- STAGING ONLY end-to-end workflow scenario.
-- Run by scripts/staging/staging-db.ps1 -Step scenario (one transaction,
-- ON_ERROR_STOP): any failed check rolls back everything.
--
-- Every workflow step runs AS the real staging user (role authenticated +
-- JWT claims), so RLS, triggers and RPC permission checks apply exactly as
-- in the app. Only two things run as the trusted server path:
--   1. setup: Admin staff2 is added as a collaborator on the two QA projects
--      (in the app only an Operational Manager grants project access -- 065), so
--      there is a second publisher who is also an eligible verifier;
--   2. afterwards, timestamps are set to a known timeline so the turnaround
--      numbers can be checked by hand (the flow itself runs at "now").
--
-- People: QA Admin (coordinator, approver, verifier), QA Individual (writer,
-- designer, publisher), staff2 Admin (creative stage owner, publisher).
-- Data persists on staging, titled "[QA 2.0] ...".
-- =============================================================================
\set ON_ERROR_STOP 1
set client_min_messages = notice;

do $$ begin
  if exists (select 1 from public.tasks where title like '[QA 2.0]%') then
    raise exception 'The [QA 2.0] scenario already exists on staging';
  end if;
end $$;

-- ---------------------------------------------------------------- helpers
create function pg_temp.ok(p boolean, label text) returns void language plpgsql as $$
begin
  if p is distinct from true then raise exception 'FAIL: %', label; end if;
  raise notice 'PASS: %', label;
end $$;

-- act as a user: claims are transaction-local; caller then runs SET LOCAL ROLE authenticated
create function pg_temp.act(key text) returns void language plpgsql as $$
declare v text := current_setting(key);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', v, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', v, true);
end $$;

create function pg_temp.trusted() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;


-- set a task's status-history timestamps (rows in insertion order)
create function pg_temp.timeline(p_task uuid, p_times timestamptz[]) returns void language plpgsql as $$
declare r record; i int := 0;
begin
  if (select count(*) from public.task_status_history where task_id = p_task) <> array_length(p_times, 1) then
    raise exception 'FAIL: history rows for % = %, expected %', p_task,
      (select count(*) from public.task_status_history where task_id = p_task), array_length(p_times, 1);
  end if;
  for r in select id from public.task_status_history where task_id = p_task order by id loop
    i := i + 1;
    update public.task_status_history set changed_at = p_times[i] where id = r.id;
  end loop;
end $$;

-- ---------------------------------------------------------------- ids
select set_config('qa.admin',  (select id::text from public.profiles where email = 'qa-admin@channeliam-qa.test'), true),
       set_config('qa.ind',    (select id::text from public.profiles where email = 'qa-individual@channeliam-qa.test'), true),
       set_config('qa.staff2', (select id::text from public.profiles where email = 'staff2@staging.taskmanagement.test'), true),
       set_config('qa.sa',     (select id::text from public.profiles where email = 'qa-superadmin@channeliam-qa.test'), true),
       set_config('qa.p_news', (select pr.id::text from public.projects pr join public.workspaces w on w.id = pr.workspace_id
                                where w.name = 'QA Workspace' and pr.name = 'QA Website Project'), true),
       set_config('qa.p_cre',  (select pr.id::text from public.projects pr join public.workspaces w on w.id = pr.workspace_id
                                where w.name = 'QA Workspace' and pr.name = 'Project 1'), true),
       set_config('qa.d_news', (select id::text from public.departments where code = 'NEWS'), true),
       set_config('qa.d_cre',  (select id::text from public.departments where code = 'CREATIVE'), true);
select pg_temp.ok(current_setting('qa.admin')::uuid is not null and current_setting('qa.ind')::uuid is not null and current_setting('qa.staff2')::uuid is not null
                  and current_setting('qa.p_news')::uuid is not null and current_setting('qa.p_cre')::uuid is not null, 'staging accounts and projects found');

-- ---------------------------------------------------------------- setup (trusted)
insert into public.project_collaborators (project_id, user_id)
values (current_setting('qa.p_news')::uuid, current_setting('qa.staff2')::uuid), (current_setting('qa.p_cre')::uuid, current_setting('qa.staff2')::uuid)
on conflict do nothing;

-- =============================================================================
-- NEWS: Receipt -> Writing + Creative -> Approval -> Publishing (Website by
-- Individual, Instagram by staff2) -> Verification -> Completed
-- =============================================================================
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.news', public.create_work_item(
  current_setting('qa.p_news')::uuid, '[QA 2.0] News: Budget session live report', 'NEWS', current_setting('qa.admin')::uuid, current_setting('qa.d_news')::uuid,
  'Receipt from the news desk', 'HIGH', null,
  jsonb_build_array(
    jsonb_build_object('kind', 'WRITING', 'title', 'Write: budget session report', 'assignee_id', current_setting('qa.ind')::uuid),
    jsonb_build_object('kind', 'CREATIVE', 'title', 'Creative: budget infographic', 'assignee_id', current_setting('qa.staff2')::uuid)),
  jsonb_build_array(
    jsonb_build_object('destination', 'WEBSITE', 'assignee_id', current_setting('qa.ind')::uuid),
    jsonb_build_object('destination', 'INSTAGRAM', 'assignee_id', current_setting('qa.staff2')::uuid))
)::text, true);
reset role;

select set_config('qa.n_w', (select id::text from public.tasks where parent_task_id = current_setting('qa.news')::uuid and stage_kind = 'WRITING'), true),
       set_config('qa.n_c', (select id::text from public.tasks where parent_task_id = current_setting('qa.news')::uuid and stage_kind = 'CREATIVE'), true),
       set_config('qa.n_web', (select id::text from public.task_publications where work_item_id = current_setting('qa.news')::uuid and destination = 'WEBSITE'), true),
       set_config('qa.n_ig', (select id::text from public.task_publications where work_item_id = current_setting('qa.news')::uuid and destination = 'INSTAGRAM'), true);
select pg_temp.ok((select count(*) from public.tasks where parent_task_id = current_setting('qa.news')::uuid) = 2
                  and (select count(*) from public.task_publications where work_item_id = current_setting('qa.news')::uuid) = 2
                  and (select count(*) from public.task_publications where work_item_id = current_setting('qa.news')::uuid and task_id is not null) = 0,
                  'News: item received with 2 stages and 2 planned destinations, nothing handed over yet');

-- Writing: Individual starts and submits; QA Admin approves
select pg_temp.act('qa.ind'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where id = current_setting('qa.n_w')::uuid;
insert into public.time_entries (task_id, started_at, ended_at, description)
values (current_setting('qa.n_w')::uuid, '2026-12-02 11:00+05:30', '2026-12-02 12:30+05:30', '[QA 2.0] drafting');
update public.tasks set status = 'IN_REVIEW' where id = current_setting('qa.n_w')::uuid;
-- The Individual tries to approve their own submitted stage directly (the
-- same UPDATE the REST API would send): the database must refuse it.
do $$
begin
  update public.tasks set status = 'COMPLETED', progress = 100 where id = current_setting('qa.n_w')::uuid;
  raise exception 'FAIL: News: the Individual completed their own stage';
exception when insufficient_privilege then
  raise notice 'PASS: News: the Individual cannot approve their own submitted stage (%)', sqlerrm;
end $$;
reset role;
select pg_temp.ok((select status = 'IN_REVIEW' from public.tasks where id = current_setting('qa.n_w')::uuid), 'News: the stage is still awaiting review');
select pg_temp.act('qa.admin'); set local role authenticated;
insert into public.time_entries (task_id, started_at, ended_at, description)
values (current_setting('qa.news')::uuid, '2026-12-02 10:10+05:30', '2026-12-02 10:30+05:30', '[QA 2.0] desk triage on the item itself');
update public.tasks set status = 'COMPLETED' where id = current_setting('qa.n_w')::uuid;
reset role;
select pg_temp.ok((select count(*) from public.task_publications where work_item_id = current_setting('qa.news')::uuid and task_id is not null) = 0,
                  'News: no handover while the Creative stage is still open');

-- Creative stage: staff2 (collaborator) works; QA Admin approves -> automatic handover
select pg_temp.act('qa.staff2'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where id = current_setting('qa.n_c')::uuid;
update public.tasks set status = 'IN_REVIEW' where id = current_setting('qa.n_c')::uuid;
reset role;
select pg_temp.act('qa.admin'); set local role authenticated;
update public.tasks set status = 'COMPLETED' where id = current_setting('qa.n_c')::uuid;
reset role;
select pg_temp.ok((select count(*) from public.tasks where parent_task_id = current_setting('qa.news')::uuid and stage_kind = 'PUBLISHING') = 2,
                  'News: approval of the last stage handed over 2 publishing tasks automatically');
select pg_temp.ok(
  (select ta.user_id from public.task_publications p join public.task_assignees ta on ta.task_id = p.task_id and ta.is_primary where p.id = current_setting('qa.n_web')::uuid) = current_setting('qa.ind')::uuid
  and (select ta.user_id from public.task_publications p join public.task_assignees ta on ta.task_id = p.task_id and ta.is_primary where p.id = current_setting('qa.n_ig')::uuid) = current_setting('qa.staff2')::uuid,
  'News: Website publishing went to Individual, Instagram to staff2 (different publishers)');

-- Manual handover again (idempotent) and item completion before verification
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.r', public.handover_work_item(current_setting('qa.news')::uuid)::text, true);
do $$ begin
  update public.tasks set status = 'COMPLETED' where id = current_setting('qa.news')::uuid;
  perform set_config('qa.r2', 'completed', true);
exception when others then perform set_config('qa.r2', 'refused: ' || sqlerrm, true);
end $$;
reset role;
select pg_temp.ok(current_setting('qa.r') = '0' and (select count(*) from public.tasks where parent_task_id = current_setting('qa.news')::uuid and stage_kind = 'PUBLISHING') = 2,
                  'News: repeating the handover creates no duplicates (0 new, still 2)');
select pg_temp.ok(current_setting('qa.r2') like 'refused:%', 'News: item cannot complete before publishing is verified -- ' || current_setting('qa.r2'));

-- Publishing by the two publishers
select pg_temp.act('qa.ind'); set local role authenticated;
select public.mark_publication_published(current_setting('qa.n_web')::uuid, 'https://example.test/qa/budget-live');
reset role;
select pg_temp.act('qa.staff2'); set local role authenticated;
select public.mark_publication_published(current_setting('qa.n_ig')::uuid, 'https://instagram.example.test/p/qa-budget');
-- staff2 is an eligible verifier (Admin collaborator) but published Instagram
do $$ begin
  perform public.verify_publication(current_setting('qa.n_ig')::uuid);
  perform set_config('qa.r', 'verified', true);
exception when others then perform set_config('qa.r', 'refused: ' || sqlerrm, true);
end $$;
reset role;
select pg_temp.ok(current_setting('qa.r') like 'refused:%cannot verify their own%', 'News: staff2 cannot verify their own Instagram publication');
select pg_temp.ok((select verified_at is null from public.task_publications where id = current_setting('qa.n_ig')::uuid), 'News: Instagram stays pending verification');
select pg_temp.ok((select published_by = current_setting('qa.ind')::uuid from public.task_publications where id = current_setting('qa.n_web')::uuid)
                  and (select published_by = current_setting('qa.staff2')::uuid from public.task_publications where id = current_setting('qa.n_ig')::uuid),
                  'News: published_by recorded per destination');

-- Super Admin is read-only
select pg_temp.act('qa.sa'); set local role authenticated;
do $$ begin
  perform public.verify_publication(current_setting('qa.n_web')::uuid);
  perform set_config('qa.r', 'verified', true);
exception when others then perform set_config('qa.r', 'refused: ' || sqlerrm, true);
end $$;
reset role;
select pg_temp.ok(current_setting('qa.r') like 'refused:%', 'Super Admin cannot verify -- ' || current_setting('qa.r'));

-- QA Admin verifies Website: item still waits for Instagram
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.r', public.verify_publication(current_setting('qa.n_web')::uuid)::text, true);
reset role;
select pg_temp.ok((select status <> 'COMPLETED' from public.tasks where id = current_setting('qa.news')::uuid), 'News: one of two verified -> item still not completed');
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.r', public.verify_publication(current_setting('qa.n_ig')::uuid)::text, true);
reset role;
select pg_temp.ok((select status = 'COMPLETED' from public.tasks where id = current_setting('qa.news')::uuid)
                  and (select bool_and(verified_by = current_setting('qa.admin')::uuid) from public.task_publications where work_item_id = current_setting('qa.news')::uuid),
                  'News: last verification by QA Admin completed the item');

-- =============================================================================
-- CREATIVE: Request -> Assignment -> Production -> Review -> Revision ->
-- Approval -> Publishing (Instagram by staff2, Facebook by Individual) ->
-- Verification -> Completed
-- =============================================================================
select pg_temp.act('qa.admin'); set local role authenticated;
select set_config('qa.cre', public.create_work_item(
  current_setting('qa.p_cre')::uuid, '[QA 2.0] Creative: Diwali campaign carousel', 'CREATIVE', current_setting('qa.admin')::uuid, current_setting('qa.d_cre')::uuid,
  'Client request: 5-slide festive carousel', 'MEDIUM', null,
  jsonb_build_array(jsonb_build_object('kind', 'CREATIVE', 'title', 'Design: Diwali carousel', 'assignee_id', current_setting('qa.ind')::uuid)),
  jsonb_build_array(
    jsonb_build_object('destination', 'INSTAGRAM', 'assignee_id', current_setting('qa.staff2')::uuid),
    jsonb_build_object('destination', 'FACEBOOK', 'assignee_id', current_setting('qa.ind')::uuid))
)::text, true);
reset role;
select set_config('qa.c_d', (select id::text from public.tasks where parent_task_id = current_setting('qa.cre')::uuid and stage_kind = 'CREATIVE'), true),
       set_config('qa.c_ig', (select id::text from public.task_publications where work_item_id = current_setting('qa.cre')::uuid and destination = 'INSTAGRAM'), true),
       set_config('qa.c_fb', (select id::text from public.task_publications where work_item_id = current_setting('qa.cre')::uuid and destination = 'FACEBOOK'), true);

select pg_temp.act('qa.ind'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where id = current_setting('qa.c_d')::uuid;
update public.tasks set status = 'IN_REVIEW' where id = current_setting('qa.c_d')::uuid;
reset role;
-- review: changes requested (IN_REVIEW -> IN_PROGRESS, as requestChanges does)
select pg_temp.act('qa.admin'); set local role authenticated;
update public.tasks set status = 'IN_PROGRESS' where id = current_setting('qa.c_d')::uuid and status = 'IN_REVIEW';
reset role;
select pg_temp.ok((select count(*) from public.task_publications where work_item_id = current_setting('qa.cre')::uuid and task_id is not null) = 0,
                  'Creative: changes requested -> no handover');
select pg_temp.act('qa.ind'); set local role authenticated;
update public.tasks set status = 'IN_REVIEW' where id = current_setting('qa.c_d')::uuid;
reset role;
select pg_temp.act('qa.admin'); set local role authenticated;
update public.tasks set status = 'COMPLETED' where id = current_setting('qa.c_d')::uuid;
reset role;
select pg_temp.ok((select count(*) from public.task_status_history where task_id = current_setting('qa.c_d')::uuid and from_status = 'IN_REVIEW' and to_status = 'IN_PROGRESS') = 1,
                  'Creative: one revision recorded in status history');
select pg_temp.ok((select count(*) from public.tasks where parent_task_id = current_setting('qa.cre')::uuid and stage_kind = 'PUBLISHING') = 2,
                  'Creative: approval handed over Instagram and Facebook publishing');

select pg_temp.act('qa.ind'); set local role authenticated;
select public.mark_publication_published(current_setting('qa.c_fb')::uuid, 'https://facebook.example.test/qa-diwali');
do $$ begin
  perform public.verify_publication(current_setting('qa.c_fb')::uuid);
  perform set_config('qa.r', 'verified', true);
exception when others then perform set_config('qa.r', 'refused: ' || sqlerrm, true);
end $$;
-- cross-client: Individual sees their work from both clients
select set_config('qa.r2', (select count(distinct coalesce(pr.client_id::text, pr.client_name))::text from public.tasks t join public.projects pr on pr.id = t.project_id
                            join public.task_assignees ta on ta.task_id = t.id where ta.user_id = auth.uid()
                              and (t.parent_task_id = current_setting('qa.news')::uuid or t.parent_task_id = current_setting('qa.cre')::uuid)), true);
reset role;
select pg_temp.ok(current_setting('qa.r') like 'refused:%', 'Creative: Individual cannot verify their own Facebook publication -- ' || current_setting('qa.r'));
select pg_temp.ok(current_setting('qa.r2') = '2', 'Individual sees their stages/publishing across 2 clients (QA Client Ltd + Test Client)');

select pg_temp.act('qa.staff2'); set local role authenticated;
select public.mark_publication_published(current_setting('qa.c_ig')::uuid, 'https://instagram.example.test/p/qa-diwali');
reset role;
select pg_temp.act('qa.admin'); set local role authenticated;
select public.verify_publication(current_setting('qa.c_fb')::uuid);
reset role;
select pg_temp.ok((select status <> 'COMPLETED' from public.tasks where id = current_setting('qa.cre')::uuid), 'Creative: Facebook verified, Instagram not -> item still open');
select pg_temp.act('qa.admin'); set local role authenticated;
select public.verify_publication(current_setting('qa.c_ig')::uuid);
reset role;
select pg_temp.ok((select status = 'COMPLETED' from public.tasks where id = current_setting('qa.cre')::uuid), 'Creative: both verified -> item completed');

-- =============================================================================
-- Known timeline (trusted path): News from 2026-12-02 10:00 IST, Creative
-- from 2026-12-03 10:00 IST. Expected results are in the runner's report.
-- =============================================================================
select pg_temp.trusted();
-- News
update public.tasks set created_at = '2026-12-02 10:00+05:30' where id in (current_setting('qa.news')::uuid, current_setting('qa.n_w')::uuid, current_setting('qa.n_c')::uuid);
update public.task_assignees set assigned_at = '2026-12-02 10:00+05:30' where task_id in (current_setting('qa.news')::uuid, current_setting('qa.n_c')::uuid);
update public.task_assignees set assigned_at = '2026-12-02 10:30+05:30' where task_id = current_setting('qa.n_w')::uuid;
select pg_temp.timeline(current_setting('qa.n_w')::uuid, array['2026-12-02 10:00+05:30', '2026-12-02 11:00+05:30', '2026-12-02 13:00+05:30', '2026-12-02 14:00+05:30']::timestamptz[]);
select pg_temp.timeline(current_setting('qa.n_c')::uuid, array['2026-12-02 10:00+05:30', '2026-12-02 12:00+05:30', '2026-12-02 14:00+05:30', '2026-12-02 14:30+05:30']::timestamptz[]);
update public.tasks set completed_at = '2026-12-02 14:00+05:30' where id = current_setting('qa.n_w')::uuid;
update public.tasks set completed_at = '2026-12-02 14:30+05:30' where id = current_setting('qa.n_c')::uuid;
update public.tasks t set created_at = '2026-12-02 14:30+05:30' from public.task_publications p where p.task_id = t.id and p.work_item_id = current_setting('qa.news')::uuid;
update public.task_assignees ta set assigned_at = '2026-12-02 14:30+05:30' from public.task_publications p where p.task_id = ta.task_id and p.work_item_id = current_setting('qa.news')::uuid;
update public.task_publications set created_at = '2026-12-02 10:00+05:30', published_at = '2026-12-02 15:00+05:30', verified_at = '2026-12-02 15:30+05:30' where id = current_setting('qa.n_web')::uuid;
update public.task_publications set created_at = '2026-12-02 10:00+05:30', published_at = '2026-12-02 16:00+05:30', verified_at = '2026-12-02 16:30+05:30' where id = current_setting('qa.n_ig')::uuid;
select pg_temp.timeline((select task_id from public.task_publications where id = current_setting('qa.n_web')::uuid), array['2026-12-02 14:30+05:30', '2026-12-02 15:00+05:30']::timestamptz[]);
select pg_temp.timeline((select task_id from public.task_publications where id = current_setting('qa.n_ig')::uuid), array['2026-12-02 14:30+05:30', '2026-12-02 16:00+05:30']::timestamptz[]);
update public.tasks t set completed_at = p.published_at from public.task_publications p where p.task_id = t.id and p.work_item_id = current_setting('qa.news')::uuid;
select pg_temp.timeline(current_setting('qa.news')::uuid, array['2026-12-02 10:00+05:30', '2026-12-02 16:30+05:30']::timestamptz[]);
update public.tasks set completed_at = '2026-12-02 16:30+05:30' where id = current_setting('qa.news')::uuid;
-- Creative
update public.tasks set created_at = '2026-12-03 10:00+05:30' where id in (current_setting('qa.cre')::uuid, current_setting('qa.c_d')::uuid);
update public.task_assignees set assigned_at = '2026-12-03 10:00+05:30' where task_id = current_setting('qa.cre')::uuid;
update public.task_assignees set assigned_at = '2026-12-03 11:00+05:30' where task_id = current_setting('qa.c_d')::uuid;
select pg_temp.timeline(current_setting('qa.c_d')::uuid, array['2026-12-03 10:00+05:30', '2026-12-03 11:30+05:30', '2026-12-03 14:30+05:30',
                                                    '2026-12-03 15:30+05:30', '2026-12-03 17:30+05:30', '2026-12-03 18:00+05:30']::timestamptz[]);
update public.tasks set completed_at = '2026-12-03 18:00+05:30' where id = current_setting('qa.c_d')::uuid;
update public.tasks t set created_at = '2026-12-03 18:00+05:30' from public.task_publications p where p.task_id = t.id and p.work_item_id = current_setting('qa.cre')::uuid;
update public.task_assignees ta set assigned_at = '2026-12-03 18:00+05:30' from public.task_publications p where p.task_id = ta.task_id and p.work_item_id = current_setting('qa.cre')::uuid;
update public.task_publications set created_at = '2026-12-03 10:00+05:30', published_at = '2026-12-03 19:00+05:30', verified_at = '2026-12-03 19:30+05:30' where id = current_setting('qa.c_ig')::uuid;
update public.task_publications set created_at = '2026-12-03 10:00+05:30', published_at = '2026-12-03 18:45+05:30', verified_at = '2026-12-03 19:15+05:30' where id = current_setting('qa.c_fb')::uuid;
select pg_temp.timeline((select task_id from public.task_publications where id = current_setting('qa.c_ig')::uuid), array['2026-12-03 18:00+05:30', '2026-12-03 19:00+05:30']::timestamptz[]);
select pg_temp.timeline((select task_id from public.task_publications where id = current_setting('qa.c_fb')::uuid), array['2026-12-03 18:00+05:30', '2026-12-03 18:45+05:30']::timestamptz[]);
update public.tasks t set completed_at = p.published_at from public.task_publications p where p.task_id = t.id and p.work_item_id = current_setting('qa.cre')::uuid;
select pg_temp.timeline(current_setting('qa.cre')::uuid, array['2026-12-03 10:00+05:30', '2026-12-03 19:30+05:30']::timestamptz[]);
update public.tasks set completed_at = '2026-12-03 19:30+05:30' where id = current_setting('qa.cre')::uuid;

select pg_temp.ok((select count(*) from public.task_publications p where p.work_item_id in (current_setting('qa.news')::uuid, current_setting('qa.cre')::uuid)
                   and p.verified_at >= p.published_at and p.published_by <> p.verified_by) = 4, 'timeline set: 4 publications published then verified by someone else');

\echo == Scenario rows (for the UI check)
select '  ' || t.title || ' | ' || t.status || ' | ' || t.id from public.tasks t where t.id in (current_setting('qa.news')::uuid, current_setting('qa.cre')::uuid);
