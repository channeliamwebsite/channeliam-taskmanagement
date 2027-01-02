-- Local copy only (production-081.ps1, verify-backup.ps1): acts as an
-- administrative account, a converted employee and a new Developer, and stops at
-- the first rule that does not hold. Everything is rolled back.
\set ON_ERROR_STOP on
set client_min_messages = warning;
begin;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
-- More privileges than production gives: what a Developer cannot see here is kept by row security alone.
grant usage on schema public, private, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public, private, auth to authenticated;

create temp table who (k text primary key, id uuid);
grant select on who to authenticated;
insert into auth.users values ('0dedede0-0000-4000-8000-000000000001');
insert into public.profiles (id, email, full_name) values ('0dedede0-0000-4000-8000-000000000001', 'developer@rehearsal.test', 'Rehearsal Developer') on conflict (id) do nothing;
update public.profiles set role = 'DEVELOPER' where id = '0dedede0-0000-4000-8000-000000000001';
insert into who values ('dev', '0dedede0-0000-4000-8000-000000000001');
insert into who select 'sa', id from public.profiles where role = 'SUPER_ADMIN' and is_active order by created_at limit 1;
insert into who select 'emp' || row_number() over (order by p.created_at), p.id from public.profiles p
  where p.role = 'INDIVIDUAL' and exists (select 1 from public.activity_logs l where l.target_user_id = p.id and l.action = 'EMPLOYEE_ROLE_CHANGED' and l.created_at > now() - interval '10 minutes'
    and l.new_value ->> 'role' = 'INDIVIDUAL');

create function pg_temp.act(p text) returns void language sql as $$ select set_config('test.uid', coalesce((select id::text from who where k = p), ''), true) $$;
create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$ begin if ok is not true then raise exception 'CHECK FAILED: %', what; end if; end $$;
create function pg_temp.refused(q text, pattern text, what text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm !~* pattern then raise exception 'CHECK FAILED: % (other error: %)', what, sqlerrm; end if;
    return;
  end;
  raise exception 'CHECK FAILED: % was allowed', what;
end $$;
-- A working day next month with nobody's leave, for the leave checks.
create function pg_temp.workday() returns date language sql as $$
  select d::date from generate_series(date_trunc('month', now() + interval '1 month') + interval '9 days', now() + interval '70 days', interval '1 day') d
  where private.hr_working_days(d::date, d::date) = 1 order by d limit 1 $$;
grant execute on all functions in schema pg_temp to authenticated;

select pg_temp.check((select count(*) from who where k like 'emp%') = 1, 'one account was converted');

-- Converted employees: normal employee functions, no administration.
do $$ declare e text; begin
  foreach e in array array['emp1'] loop
    perform pg_temp.act(e);
    perform pg_temp.check(not private.is_super_admin() and not private.is_company_admin(), e || ' is not a super admin');
    perform pg_temp.check((public.attendance_check_in_requirement((select workspace_id from public.workspace_members where user_id = (select id from who where k = e) limit 1)) ->> 'can_check_in')::boolean, e || ' can check in');
    perform pg_temp.check((select count(*) from public.hr_leave_balance()) > 0, e || ' has a leave balance');
    perform pg_temp.check(public.hr_apply_leave('CL', pg_temp.workday(), pg_temp.workday(), 'Rehearsal') is not null, e || ' can apply for leave');
    perform pg_temp.refused('select public.hr_record_leave((select id from who where k = ''sa''), ''CL'', current_date, current_date, ''Rehearsal'')', 'only a super admin', e || ' recording leave');
    perform pg_temp.refused('update public.profiles set role = ''SUPER_ADMIN'' where id = (select id from who where k = ''' || e || ''')', 'only a super admin', e || ' taking the role back');
  end loop;
end $$;

-- Super admin: administration as before, no employee records of their own.
select pg_temp.act('sa');
select pg_temp.check(private.is_super_admin(), 'the super admin keeps the role');
select public.hr_decide_leave((select a.id from public.hr_leave_applications a where a.user_id = (select id from who where k = 'emp1') and a.reason = 'Rehearsal'), true);
select pg_temp.check((select count(*) from public.hr_leave_balance()) = 0, 'a super admin has no leave balance');
select pg_temp.check(not exists (select 1 from public.profiles p where p.role = 'SUPER_ADMIN' and not exists (select 1 from public.hr_employee_profiles h where h.user_id = p.id and h.employee_code is not null)), 'every super admin has an employee record');
-- Every super admin, signed in with row security: all workspaces, tasks, clients and HR records, and can save employee details.
do $$ declare x record; v_all bigint[]; v_seen bigint[]; n bigint; q text := 'select array[(select count(*) from public.workspaces where not is_personal), (select count(*) from public.projects p join public.workspaces w on w.id = p.workspace_id and not w.is_personal), (select count(*) from public.tasks t join public.workspaces w on w.id = t.workspace_id and not w.is_personal), (select count(*) from public.clients), (select count(*) from public.profiles), (select count(*) from public.hr_employee_profiles), (select count(*) from public.attendance_sessions), (select count(*) from public.hr_leave_applications)]'; begin
  execute q into v_all;
  for x in select id from public.profiles where role = 'SUPER_ADMIN' and is_active loop
    perform set_config('test.uid', x.id::text, true);
    set local role authenticated;
    execute q into v_seen;
    update public.hr_employee_profiles set joining_date = '2026-01-01' where user_id = x.id; get diagnostics n = row_count;
    reset role;
    perform pg_temp.check(v_seen = v_all, format('a super admin sees everything (%s of %s)', v_seen, v_all));
    perform pg_temp.check(n = 1, 'a super admin can save their own employee details');
  end loop;
end $$;
select pg_temp.act('sa');
select pg_temp.check((select count(*) from public.hr_cl_credits()) = 0, 'a super admin has no CL credits');
select pg_temp.refused('select public.hr_apply_leave(''LWP'', pg_temp.workday(), pg_temp.workday(), ''Rehearsal'')', 'not employees', 'a super admin applying for leave');
select pg_temp.check((select count(distinct user_id) from public.daily_report_submissions(current_date - 1, current_date) s join public.profiles p on p.id = s.user_id where p.role::text in ('SUPER_ADMIN', 'DEVELOPER')) = 0, 'administrative accounts are in no report list');
select pg_temp.check((select count(*) from public.daily_report_submissions(current_date - 1, current_date) where user_id in (select id from who where k like 'emp%')) > 0, 'converted employees are in the report list');
select pg_temp.check(public.system_diagnostics() ->> 'migration' = '081', 'diagnostics work');

-- Guards on the tables, whoever writes.
select pg_temp.act('');
do $$ declare a text; begin
  foreach a in array array['sa', 'dev'] loop
    perform pg_temp.refused('insert into public.task_assignees (task_id, user_id) select t.id, w.id from public.tasks t, who w where w.k = ''' || a || ''' limit 1', 'not employees', a || ' given a task');
    perform pg_temp.refused('insert into public.attendance_sessions (user_id, workspace_id, work_date) select w.id, s.id, current_date from public.workspaces s, who w where w.k = ''' || a || ''' limit 1', 'not employees', a || ' given attendance');
    perform pg_temp.refused('insert into public.hr_work_arrangements (user_id, work_mode, effective_from) select id, ''OFFICE'', current_date from who where k = ''' || a || '''', 'not employees', a || ' given a work arrangement');
  end loop;
end $$;
select pg_temp.refused('insert into public.workspace_members (workspace_id, user_id) select s.id, w.id from public.workspaces s, who w where w.k = ''dev'' limit 1', 'cannot be added', 'a Developer joining a workspace');
select pg_temp.refused('update public.profiles set role = ''DEVELOPER'' where id = (select id from who where k = ''emp1'')', 'workspace and project access', 'turning an employee into a Developer');

-- Developer: every table, through row security.
select public.log_app_error('/rehearsal', 'render', '', 'Rehearsal');
select pg_temp.act('dev');
set local role authenticated;
do $$ declare t text; n bigint; seen text := ''; begin
  for t in select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' loop
    execute format('select count(*) from public.%I', t) into n;
    if n > 0 then seen := seen || t || '(' || n || ') '; end if;
    if n > 0 and t not in ('app_error_log', 'bug_reports', 'departments', 'hr_settings', 'hr_leave_policies', 'hr_public_holidays', 'hr_company_wfh_days', 'hr_geofence_policy')
       and not (t in ('profiles', 'hr_employee_profiles', 'notifications') and n = 1) then
      raise exception 'CHECK FAILED: a Developer can read % rows of %', n, t;
    end if;
  end loop;
  raise notice 'Developer reads: %', seen;
  update public.profiles set job_title = 'x' where id <> (select id from who where k = 'dev');
  get diagnostics n = row_count; perform pg_temp.check(n = 0, 'a Developer cannot edit other people');
  update public.bug_reports set status = 'CLOSED'; get diagnostics n = row_count; perform pg_temp.check(n = 0, 'a Developer cannot change bug reports');
  delete from public.app_error_log; get diagnostics n = row_count; perform pg_temp.check(n = 0, 'a Developer cannot delete errors');
end $$;
select pg_temp.check(public.system_diagnostics() ->> 'migration' = '081', 'a Developer can read diagnostics');
select public.scheduled_job_health();
select pg_temp.check((select count(*) from public.hr_leave_balance()) = 0, 'a Developer has no leave balance');
select pg_temp.refused('select public.hr_apply_leave(''LWP'', pg_temp.workday(), pg_temp.workday(), ''Rehearsal'')', 'not employees', 'a Developer applying for leave');
select pg_temp.refused('select public.hr_decide_leave((select gen_random_uuid()), true)', 'only a super admin', 'a Developer deciding leave');
select pg_temp.refused('select public.retry_scheduled_job(''client-reports'')', 'super admin', 'a Developer running a job');
select pg_temp.refused('update public.profiles set role = ''SUPER_ADMIN'' where id = (select id from who where k = ''dev'')', 'only a super admin', 'a Developer changing roles');
reset role;

-- Somebody without either role.
select pg_temp.act('emp1');
select pg_temp.refused('select public.system_diagnostics()', 'only a developer', 'an employee reading diagnostics');
rollback;
select 'ALL PERMISSION CHECKS PASSED';
