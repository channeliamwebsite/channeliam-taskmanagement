-- Rollback of 081: the previous functions return and the account checks go.
-- Deletes no account, HR record (including those 081 added) or history; the error log is dropped.
-- Stops while any account is a Developer: deactivate or change it first.
-- 080 stays: Postgres cannot remove an enum value, and it is unused.
begin;
do $$ begin
  if exists (select 1 from public.profiles where role::text = 'DEVELOPER') then
    raise exception 'A Developer account exists: change its role first';
  end if;
end $$;

create or replace function private.hr_cl_first_month(p_user uuid)
returns date
language sql stable security definer set search_path = ''
as $$
  select greatest(
    date_trunc('month', coalesce(h.joining_date, (p.created_at at time zone 'Asia/Kolkata')::date))::date,
    (select s.cl_credits_start_month from public.hr_settings s where s.id))
  from public.profiles p
  left join public.hr_employee_profiles h on h.user_id = p.id
  where p.id = p_user
$$;

create or replace function public.hr_leave_balance(p_user_id uuid default null, p_year integer default null)
returns table (leave_type public.hr_leave_type, allowance numeric, approved integer, pending integer, available numeric)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_user uuid := coalesce(p_user_id, (select auth.uid()));
  v_today date := private.hr_today();
  v_year integer := coalesce(p_year, extract(year from v_today)::int);
  v_credited integer;
begin
  if private.current_user_role() is null then
    raise exception 'Sign in with an active account' using errcode = '42501';
  end if;
  if v_user <> (select auth.uid()) and not private.is_super_admin() then
    raise exception 'You can only see your own leave balance' using errcode = '42501';
  end if;
  select count(*)::int into v_credited
  from private.hr_cl_allocate(v_user, array['APPROVED', 'PENDING']::public.hr_leave_status[], null, null, null, v_today) a
  where extract(year from a.credit_month) = v_year and a.credit_month <= v_today;

  return query
    select p.leave_type,
           case when p.leave_type = 'CL' then v_credited::numeric
                else private.hr_leave_allowance(v_user, p.leave_type, v_year) end,
           private.hr_leave_days(v_user, p.leave_type, v_year, 'APPROVED'),
           private.hr_leave_days(v_user, p.leave_type, v_year, 'PENDING'),
           case when p.leave_type = 'CL' then private.hr_cl_available(v_user, v_today)::numeric
                when p.uses_balance
                then private.hr_leave_allowance(v_user, p.leave_type, v_year)
                     - private.hr_leave_days(v_user, p.leave_type, v_year, 'APPROVED')
                     - private.hr_leave_days(v_user, p.leave_type, v_year, 'PENDING')
           end
    from public.hr_leave_policies p
    order by p.leave_type;
end;
$$;

create or replace function public.daily_report_submissions(p_from date, p_to date)
returns table (
  report_date date,
  user_id uuid,
  employee_name text,
  team text,
  manager_id uuid,
  manager_name text,
  morning_submitted_at timestamptz,
  evening_submitted_at timestamptz,
  status text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.user_role := private.current_user_role();
begin
  if v_uid is null or v_role is null then
    raise exception 'Not permitted' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 31 then
    raise exception 'Choose a period of up to 32 days' using errcode = '22023';
  end if;
  return query
  with submitted as (
    -- One line per person and day, whichever workspace the report was sent in.
    select r.user_id as uid, r.report_date as day,
           min(r.morning_submitted_at) as am, min(r.evening_submitted_at) as pm,
           (array_agg(r.reporting_manager_id) filter (where r.reporting_manager_id is not null))[1] as mgr
    from public.daily_reports r
    where r.report_date between p_from and p_to
      and (r.morning_submitted_at is not null or r.evening_submitted_at is not null)
    group by 1, 2
  ),
  people as (
    select p.id, coalesce(nullif(trim(p.full_name), ''), p.email) as name, p.team as dept, p.manager_id as mgr, p.is_active,
           (p.created_at at time zone 'Asia/Kolkata')::date as since
    from public.profiles p
    where p.role <> 'SUPER_ADMIN' and p.id <> v_uid
      and (
        v_role = 'SUPER_ADMIN'
        or p.manager_id = v_uid
        or (v_role = 'OPERATIONAL_MANAGER' and exists (
              select 1 from public.workspace_members m join public.workspaces w on w.id = m.workspace_id
              where m.user_id = p.id and not w.is_personal))
      )
  ),
  days as (
    select d::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d
    where d::date <= (now() at time zone 'Asia/Kolkata')::date
  )
  select d.day, e.id, e.name, e.dept, coalesce(s.mgr, e.mgr), coalesce(nullif(trim(m.full_name), ''), m.email),
         s.am, s.pm,
         case when s.am is not null and s.pm is not null then 'COMPLETE'
              when s.pm is not null then 'EVENING_ONLY'
              when s.am is not null then 'MORNING_ONLY'
              else 'NOT_SUBMITTED' end
  from people e
  cross join days d
  left join submitted s on s.uid = e.id and s.day = d.day
  left join public.profiles m on m.id = coalesce(s.mgr, e.mgr)
  -- Deactivated people are listed only for days they reported on.
  where s.uid is not null or (e.is_active and e.since <= d.day)
  order by d.day desc, e.name;
end;
$$;

create or replace function public.list_workflow_assignable_employees()
returns table (id uuid, full_name text, department_id uuid)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if coalesce(private.current_user_role()::text, '') not in ('ADMIN', 'OPERATIONAL_MANAGER')
     or not exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.is_active) then
    raise exception 'Only an Admin or an Operational Manager can list employees for a workflow' using errcode = '42501';
  end if;
  return query
    select p.id, p.full_name, p.department_id
    from public.profiles p
    where p.is_active and p.role <> 'SUPER_ADMIN'
    order by p.full_name nulls last, p.id;
end;
$$;

create or replace function private.can_be_assigned_in_project(p_project_id uuid, p_user_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  -- Same people private.validate_task_assignee (030) accepts.
  select exists (
    select 1 from public.projects pr
    where pr.id = p_project_id and private.is_active_workspace_member(pr.workspace_id, p_user_id)
  ) or exists (
    select 1 from public.project_collaborators pc
    join public.profiles p on p.id = pc.user_id and p.is_active
    where pc.project_id = p_project_id and pc.user_id = p_user_id
  )
$$;

create or replace function public.scheduled_job_health()
returns table (
  job_name text,
  schedule text,
  active boolean,
  last_run_at timestamptz,
  last_status text,
  last_message text,
  runs_24h integer,
  failures_24h integer
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_super_admin() then
    raise exception 'Only a super admin can view scheduled job health' using errcode = '42501';
  end if;
  if to_regclass('cron.job') is null or to_regclass('cron.job_run_details') is null then
    return;
  end if;
  return query execute $q$
    select j.jobname::text, j.schedule::text, j.active,
           last.start_time, last.status::text, left(last.return_message, 300),
           (select count(*)::integer from cron.job_run_details d
             where d.jobid = j.jobid and d.start_time > now() - interval '24 hours'),
           (select count(*)::integer from cron.job_run_details d
             where d.jobid = j.jobid and d.start_time > now() - interval '24 hours' and d.status = 'failed')
    from cron.job j
    left join lateral (
      select d.start_time, d.status, d.return_message
      from cron.job_run_details d
      where d.jobid = j.jobid
      order by d.start_time desc
      limit 1
    ) last on true
    where j.jobname in ('daily-task-reminders', 'daily-morning-reports', 'client-reports', 'evening-report-reminders', 'generate-recurring-task-occurrences')
    order by j.jobname
  $q$;
end;
$$;

drop function if exists public.system_diagnostics();
drop function if exists public.log_app_error(text, text, text, text, text);
drop table if exists public.app_error_log;
drop policy if exists "bug_reports: developers read" on public.bug_reports;
drop trigger if exists create_hr_profile_on_role_change on public.profiles;
drop trigger if exists check_developer_role on public.profiles;
drop trigger if exists a_refuse_developer on public.workspace_members;
drop trigger if exists a_refuse_developer on public.project_collaborators;
drop trigger if exists a_require_employee on public.attendance_sessions;
drop trigger if exists a_require_employee on public.hr_leave_applications;
drop trigger if exists a_require_employee on public.hr_work_arrangements;
drop trigger if exists a_require_employee on public.task_assignees;
drop function if exists private.check_developer_role();
drop function if exists private.refuse_developer_access();
drop function if exists private.require_employee();
drop function if exists private.is_developer();
drop function if exists private.is_employee(uuid);
delete from supabase_migrations.schema_migrations where version = '081';
commit;
