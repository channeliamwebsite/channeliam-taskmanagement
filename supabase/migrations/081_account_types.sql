-- 081: administrative accounts are not employees.
--
-- SUPER_ADMIN and DEVELOPER are administrative accounts; ADMIN,
-- OPERATIONAL_MANAGER and INDIVIDUAL are employees. Until now most rules meant
-- "anyone but a super admin", which would have treated a Developer as an
-- employee, and super admins could still apply for leave.
--
--   * Administrative accounts cannot be given attendance, leave, a work
--     arrangement or tasks, have no CL credits, and are in no employee report.
--   * Developers cannot join a workspace or a project, which is what makes
--     tasks, clients, reports and colleagues readable. They read diagnostics
--     (job health, system_diagnostics, app_error_log) and bug reports only.
--   * An account gets its HR record when it becomes an employee. It used to
--     happen only when the account was created, so a former super admin had none
--     and was missing from every HR page.
--
--   * Super admins without an HR record get one, so their employee details can be
--     saved.
--
-- Changes no existing row: no account, HR record or history is edited or
-- deleted. Requires 080 to be committed first.

-- -----------------------------------------------------------------------------
-- Who is an employee
-- -----------------------------------------------------------------------------
create or replace function private.is_employee(p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles p where p.id = p_user and p.role not in ('SUPER_ADMIN', 'DEVELOPER'))
$$;
revoke all on function private.is_employee(uuid) from public, anon, authenticated;

create or replace function private.is_developer()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(private.current_user_role() = 'DEVELOPER', false)
$$;
revoke all on function private.is_developer() from public, anon;
grant execute on function private.is_developer() to authenticated;

-- -----------------------------------------------------------------------------
-- New attendance, leave, work arrangements and tasks are for employees.
-- On the tables, so every path (screen, function, scheduled job) is covered.
-- -----------------------------------------------------------------------------
create or replace function private.require_employee()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_employee(new.user_id) then
    raise exception 'Super Admin and Developer accounts are not employees: no attendance, leave or tasks.' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function private.require_employee() from public, anon, authenticated;

do $$
declare
  t text;
begin
  foreach t in array array['attendance_sessions', 'hr_leave_applications', 'hr_work_arrangements', 'task_assignees'] loop
    execute format('drop trigger if exists a_require_employee on public.%I', t);
    execute format('create trigger a_require_employee before insert on public.%I for each row execute function private.require_employee()', t);
  end loop;
end;
$$;

-- -----------------------------------------------------------------------------
-- Developers stay outside every workspace and project
-- -----------------------------------------------------------------------------
create or replace function private.refuse_developer_access()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.profiles p where p.id = new.user_id and p.role = 'DEVELOPER') then
    raise exception 'Developer accounts cannot be added to a workspace or project.' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function private.refuse_developer_access() from public, anon, authenticated;

drop trigger if exists a_refuse_developer on public.workspace_members;
create trigger a_refuse_developer before insert on public.workspace_members
  for each row execute function private.refuse_developer_access();
drop trigger if exists a_refuse_developer on public.project_collaborators;
create trigger a_refuse_developer before insert on public.project_collaborators
  for each row execute function private.refuse_developer_access();

create or replace function private.check_developer_role()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (select 1 from public.workspace_members m where m.user_id = new.id)
     or exists (select 1 from public.project_collaborators c where c.user_id = new.id) then
    raise exception 'Remove this account''s workspace and project access before making it a Developer. A Developer needs an account of its own.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function private.check_developer_role() from public, anon, authenticated;

drop trigger if exists check_developer_role on public.profiles;
create trigger check_developer_role before update of role on public.profiles
  for each row when (new.role = 'DEVELOPER' and old.role is distinct from new.role)
  execute function private.check_developer_role();

-- -----------------------------------------------------------------------------
-- An account that becomes an employee gets an HR record (and employee ID).
-- An existing record is kept as it is.
-- -----------------------------------------------------------------------------
drop trigger if exists create_hr_profile_on_role_change on public.profiles;
create trigger create_hr_profile_on_role_change after update of role on public.profiles
  for each row when (new.role not in ('SUPER_ADMIN', 'DEVELOPER') and old.role is distinct from new.role)
  execute function private.create_hr_profile();

-- Super admins keep their employee details (employee ID, joining date, contact,
-- identity) in an HR record too; it is in no list, attendance or report. Adds
-- the records that are missing, oldest account first.
do $$
declare
  p record;
begin
  for p in select id from public.profiles where role = 'SUPER_ADMIN' order by created_at, id loop
    if not exists (select 1 from public.hr_employee_profiles h where h.user_id = p.id) then
      insert into public.hr_employee_profiles (user_id) values (p.id);
    end if;
  end loop;
end;
$$;

-- -----------------------------------------------------------------------------
-- No leave balance, CL credits or report rows for administrative accounts
-- (each function is the previous version with only the account check changed)
-- -----------------------------------------------------------------------------
-- 079
create or replace function private.hr_cl_first_month(p_user uuid)
returns date
language sql stable security definer set search_path = ''
as $$
  select greatest(
    date_trunc('month', coalesce(h.joining_date, (p.created_at at time zone 'Asia/Kolkata')::date))::date,
    (select s.cl_credits_start_month from public.hr_settings s where s.id))
  from public.profiles p
  left join public.hr_employee_profiles h on h.user_id = p.id
  where p.id = p_user and private.is_employee(p.id)
$$;

-- 036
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
    where private.is_employee(v_user)
    order by p.leave_type;
end;
$$;

-- 078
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
    where p.role not in ('SUPER_ADMIN', 'DEVELOPER') and p.id <> v_uid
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

-- 066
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
    where p.is_active and p.role not in ('SUPER_ADMIN', 'DEVELOPER')
    order by p.full_name nulls last, p.id;
end;
$$;

-- 077: a recurring task skips an assignee who has become an administrator
-- instead of failing.
create or replace function private.can_be_assigned_in_project(p_project_id uuid, p_user_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  -- Same people private.validate_task_assignee (030) and a_require_employee (081) accept.
  select private.is_employee(p_user_id) and (exists (
    select 1 from public.projects pr
    where pr.id = p_project_id and private.is_active_workspace_member(pr.workspace_id, p_user_id)
  ) or exists (
    select 1 from public.project_collaborators pc
    join public.profiles p on p.id = pc.user_id and p.is_active
    where pc.project_id = p_project_id and pc.user_id = p_user_id
  ))
$$;

-- -----------------------------------------------------------------------------
-- Diagnostics for developers and super admins
-- -----------------------------------------------------------------------------
-- 054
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
  if not (private.is_super_admin() or private.is_developer()) then
    raise exception 'Only a super admin or a developer can view scheduled job health' using errcode = '42501';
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

drop policy if exists "bug_reports: developers read" on public.bug_reports;
create policy "bug_reports: developers read"
  on public.bug_reports for select to authenticated
  using ((select private.is_developer()));

-- Errors of the web app's server, one row per error, route and hour. Written
-- by the app (service role) without request data: no query strings, no form
-- values, no user.
create table if not exists public.app_error_log (
  id            bigint generated always as identity primary key,
  hour          timestamptz not null,
  route         text not null check (char_length(route) <= 200),
  kind          text not null check (char_length(kind) <= 40),
  code          text not null default '' check (char_length(code) <= 40),
  message       text not null check (char_length(message) <= 300),
  digest        text check (digest is null or char_length(digest) <= 100),
  occurrences   integer not null default 1,
  last_seen_at  timestamptz not null default now(),
  constraint app_error_log_once_an_hour unique (hour, route, kind, code, message)
);
comment on table public.app_error_log is
  'Server errors of the web app, grouped by hour (081). Kept 30 days. Written only by log_app_error.';
create index if not exists app_error_log_last_seen_idx on public.app_error_log (last_seen_at desc);

alter table public.app_error_log enable row level security;
revoke all on public.app_error_log from public, anon, authenticated;
grant select on public.app_error_log to authenticated;
drop policy if exists "app_error_log: developers and super admins read" on public.app_error_log;
create policy "app_error_log: developers and super admins read"
  on public.app_error_log for select to authenticated
  using ((select private.is_developer()) or (select private.is_company_admin()));

create or replace function public.log_app_error(p_route text, p_kind text, p_code text, p_message text, p_digest text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.app_error_log (hour, route, kind, code, message, digest)
  values (date_trunc('hour', now()), left(coalesce(p_route, '?'), 200), left(coalesce(p_kind, '?'), 40), left(coalesce(p_code, ''), 40),
          left(coalesce(nullif(btrim(p_message), ''), 'Unknown error'), 300), left(p_digest, 100))
  on conflict (hour, route, kind, code, message) do update
    set occurrences = public.app_error_log.occurrences + 1, last_seen_at = now(), digest = coalesce(excluded.digest, public.app_error_log.digest);
  delete from public.app_error_log where last_seen_at < now() - interval '30 days';
end;
$$;
revoke all on function public.log_app_error(text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.log_app_error(text, text, text, text, text) to service_role;

-- Technical state only: sizes and counts, never names, emails or HR data.
create or replace function public.system_diagnostics()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_level text;
begin
  if not (private.is_developer() or private.is_super_admin()) then
    raise exception 'Only a developer or a super admin can view system diagnostics' using errcode = '42501';
  end if;
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    execute 'select max(version) from supabase_migrations.schema_migrations' into v_level;
  end if;
  return jsonb_build_object(
    'migration', v_level,
    'database_bytes', pg_database_size(current_database()),
    'connections', (select count(*) from pg_stat_activity where datname = current_database()),
    'max_connections', current_setting('max_connections')::int,
    'tables', (select coalesce(jsonb_agg(jsonb_build_object('name', t.relname, 'rows', t.n_live_tup, 'bytes', t.bytes) order by t.bytes desc), '[]')
               from (select s.relname, s.n_live_tup, pg_total_relation_size(s.relid) as bytes
                     from pg_stat_user_tables s where s.schemaname = 'public' order by 3 desc limit 10) t),
    'checks', jsonb_build_object(
      'logins_without_profile', (select count(*) from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id)),
      'employees_without_hr_record', (select count(*) from public.profiles p
        where private.is_employee(p.id) and not exists (select 1 from public.hr_employee_profiles h where h.user_id = p.id)),
      'active_employees_without_workspace', (select count(*) from public.profiles p
        where p.is_active and private.is_employee(p.id) and not exists (select 1 from public.workspace_members m where m.user_id = p.id)),
      'open_tasks_without_assignee', (select count(*) from public.tasks t
        where t.status not in ('COMPLETED', 'CANCELLED') and not exists (select 1 from public.task_assignees a where a.task_id = t.id)),
      'attendance_open_since_an_earlier_day', (select count(*) from public.attendance_sessions s
        where s.check_out_at is null and s.work_date < (now() at time zone 'Asia/Kolkata')::date),
      'leave_emails_failed_7_days', (select count(*) from public.hr_leave_email_log l where l.status = 'FAILED' and l.created_at > now() - interval '7 days'),
      'browser_notification_devices_failing', (select count(*) from public.push_subscriptions s where s.failure_count > 0)));
end;
$$;
revoke all on function public.system_diagnostics() from public, anon;
grant execute on function public.system_diagnostics() to authenticated;
