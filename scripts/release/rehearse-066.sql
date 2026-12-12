-- Production rehearsal for 066 (run by apply-production-066.ps1 AFTER 066 is
-- applied). Everything happens in ONE transaction that is ALWAYS rolled back:
-- no task, grant, notification or audit row survives. Result lines start with
-- "RH|" and read: RH|<n>|<check>|PASS / FAIL / SKIP|<detail>.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

-- Real people and a real project, picked read-only (nothing about them changes).
select coalesce(x.user_id::text, '') as admin_id, coalesce(x.proj::text, '') as proj_id, coalesce(x.ws::text, '') as ws_id
from (select 1) d left join lateral (
  select wm.user_id, pr.id as proj, pr.workspace_id as ws
  from public.workspace_members wm
  join public.profiles p on p.id = wm.user_id and p.is_active and p.role = 'ADMIN'
  join public.workspaces w on w.id = wm.workspace_id and not w.is_personal
  join public.projects pr on pr.workspace_id = w.id and pr.status::text not in ('ARCHIVED', 'COMPLETED')
  order by pr.is_default desc, p.id, pr.id limit 1) x on true \gset
select coalesce((select p.id::text from public.profiles p
  where p.is_active and p.role = 'INDIVIDUAL'
    and not exists (select 1 from public.workspace_members wm where wm.workspace_id = nullif(:'ws_id', '')::uuid and wm.user_id = p.id)
    and not exists (select 1 from public.project_collaborators pc where pc.project_id = nullif(:'proj_id', '')::uuid and pc.user_id = p.id)
  order by p.id limit 1), '') as emp_id \gset
select coalesce((select id::text from public.profiles where is_active and role = 'OPERATIONAL_MANAGER' order by id limit 1), '') as om_id \gset
select coalesce((select id::text from public.profiles where is_active and role = 'SUPER_ADMIN' order by id limit 1), '') as sa_id \gset
select (:'admin_id' <> '' and :'emp_id' <> '') as can_admin, (:'om_id' <> '') as can_om, (:'sa_id' <> '') as can_sa \gset

create temporary table rh (n serial, name text, status text, detail text);
grant all on rh to authenticated;
grant usage on sequence rh_n_seq to authenticated;
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'OK';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $f$;
grant execute on function pg_temp.try(text) to authenticated;
create function pg_temp.claims(uid text) returns text language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true)
$f$;

\if :can_admin
  set local role authenticated;
  select pg_temp.claims(:'admin_id') is not null as x \gset
  insert into rh (name, status, detail) select 'Admin: employee lookup works', case when count(*) > 0 then 'PASS' else 'FAIL' end, count(*) || ' employees'
    from public.list_workflow_assignable_employees();
  -- Ordinary task: another department is still refused (checked before any grant).
  insert into rh (name, status, detail) select 'Admin: ordinary task, other department still refused',
    case when r like '23514%' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try(format($q$select public.create_task(p_project_id => %L, p_title => 'Rehearsal ordinary (rolled back)', p_assignee_ids => array[%L]::uuid[])$q$,
      :'proj_id', :'emp_id')) as r) s;
  insert into rh (name, status, detail) select 'Admin: workflow with cross-department stage owner and publisher',
    case when r = 'OK' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try(format($q$select public.create_work_item(p_project_id => %L, p_title => 'Rehearsal item (rolled back)', p_workflow_type => 'NEWS',
      p_owner_id => %L, p_stages => jsonb_build_array(jsonb_build_object('title', 'Rehearsal stage', 'kind', 'CREATIVE', 'assignee_id', %L)),
      p_publications => jsonb_build_array(jsonb_build_object('destination', 'WEBSITE', 'assignee_id', %L)))$q$,
      :'proj_id', :'admin_id', :'emp_id', :'emp_id')) as r) s;
  reset role;
  insert into rh (name, status, detail) select 'Grant: this project only, Admin as granter',
    case when count(*) = 1 and bool_and(granted_by = :'admin_id'::uuid) then 'PASS' else 'FAIL' end, count(*) || ' grant(s)'
    from public.project_collaborators where project_id = :'proj_id'::uuid and user_id = :'emp_id'::uuid;
  insert into rh (name, status, detail) select 'Grant: no workspace membership added',
    case when count(*) = 0 then 'PASS' else 'FAIL' end, count(*) || ' membership row(s)'
    from public.workspace_members where workspace_id = :'ws_id'::uuid and user_id = :'emp_id'::uuid;
  insert into rh (name, status, detail) select 'Audit: COLLABORATOR_ADDED, actor = Admin, target = employee',
    case when count(*) = 1 then 'PASS' else 'FAIL' end, count(*) || ' entry(ies)'
    from public.activity_logs where action = 'COLLABORATOR_ADDED' and project_id = :'proj_id'::uuid
      and target_user_id = :'emp_id'::uuid and user_id = :'admin_id'::uuid;
  set local role authenticated;
  select pg_temp.claims(:'emp_id') is not null as x \gset
  insert into rh (name, status, detail) select 'Stage owner: sees their stage',
    case when count(*) = 1 then 'PASS' else 'FAIL' end, count(*) || ' visible'
    from public.tasks where title = 'Rehearsal stage';
  insert into rh (name, status, detail) select 'Individual: employee lookup refused',
    case when r like '42501%' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try('select public.list_workflow_assignable_employees()') as r) s;
  insert into rh (name, status, detail) select 'Individual: cannot create a workflow',
    case when r like '42501%' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try(format($q$select public.create_work_item(p_project_id => %L, p_title => 'Rehearsal individual (rolled back)', p_workflow_type => 'NEWS', p_owner_id => %L)$q$,
      :'proj_id', :'emp_id')) as r) s;
  reset role;
\else
  insert into rh (name, status, detail) values ('Admin / cross-department rehearsal', 'SKIP', 'no active Admin with a project, or no Individual outside that department');
\endif

\if :can_om
  set local role authenticated;
  select pg_temp.claims(:'om_id') is not null as x \gset
  insert into rh (name, status, detail) select 'OM: employee lookup works', case when count(*) > 0 then 'PASS' else 'FAIL' end, count(*) || ' employees'
    from public.list_workflow_assignable_employees();
  \if :can_admin
    insert into rh (name, status, detail) select 'OM: workflow with the same cross-department owner',
      case when r = 'OK' then 'PASS' else 'FAIL' end, r
      from (select pg_temp.try(format($q$select public.create_work_item(p_project_id => %L, p_title => 'Rehearsal OM item (rolled back)', p_workflow_type => 'NEWS',
        p_owner_id => %L, p_stages => jsonb_build_array(jsonb_build_object('title', 'Rehearsal OM stage', 'kind', 'CREATIVE', 'assignee_id', %L)))$q$,
        :'proj_id', :'om_id', :'emp_id')) as r) s;
    reset role;
    insert into rh (name, status, detail) select 'Grant: idempotent (still one grant, one audit entry)',
      case when (select count(*) from public.project_collaborators where project_id = :'proj_id'::uuid and user_id = :'emp_id'::uuid) = 1
            and (select count(*) from public.activity_logs where action = 'COLLABORATOR_ADDED' and project_id = :'proj_id'::uuid and target_user_id = :'emp_id'::uuid) = 1
           then 'PASS' else 'FAIL' end, ''
      ;
  \endif
  reset role;
\else
  insert into rh (name, status, detail) values ('OM rehearsal', 'SKIP', 'no active Operational Manager');
\endif

\if :can_sa
  set local role authenticated;
  select pg_temp.claims(:'sa_id') is not null as x \gset
  insert into rh (name, status, detail) select 'Super Admin: employee lookup refused',
    case when r like '42501%' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try('select public.list_workflow_assignable_employees()') as r) s;
  insert into rh (name, status, detail) select 'Super Admin: still read-only',
    case when r like '42501%' then 'PASS' else 'FAIL' end, r
    from (select pg_temp.try(format($q$select public.create_workflow_task(p_project_id => %L, p_title => 'Rehearsal SA (rolled back)', p_assignee_ids => array[%L]::uuid[], p_workflow_type => 'NEWS')$q$,
      nullif(:'proj_id', ''), :'sa_id')) as r) s;
  reset role;
\endif

select 'RH|' || n || '|' || name || '|' || status || '|' || replace(coalesce(detail, ''), '|', '/') from rh order by n;
rollback;
