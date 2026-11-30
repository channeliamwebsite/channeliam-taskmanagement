-- =============================================================================
-- 054_recurring_task_occurrences.sql   (database foundation + occurrence engine)
--
-- Step 1 of the daily-recurring-tasks feature: configuration table, the two
-- new columns on tasks that make an occurrence independently trackable and
-- duplicate-proof, and a scheduled-job generator -- no UI, no new page.
--
-- Design decisions (see also the architecture audit in this session):
--
--  * Occurrences are ordinary public.tasks rows, not a parallel table. Every
--    existing feature that already reads tasks (My Day, Task Board, Team
--    Today, daily reports, dashboards, notifications) sees them for free,
--    with zero changes to any of that code. "Completing Monday's occurrence
--    must never complete Tuesday's" is automatic: they are different rows.
--    Submission/verification reuses the existing IN_REVIEW -> approve_task
--    (COMPLETED) lifecycle -- no new status columns are added.
--
--  * tasks.recurring_schedule_id + tasks.occurrence_date (new columns) carry
--    a UNIQUE (recurring_schedule_id, occurrence_date) constraint. That
--    constraint, not application logic, is what makes the generator safe to
--    run twice: a repeat INSERT for the same (schedule, day) always hits
--    ON CONFLICT DO NOTHING. NULL recurring_schedule_id (every pre-existing
--    and every manually-created task) is unconstrained by this pair, exactly
--    as needed.
--
--  * tasks.scheduled_time (new, time, nullable) is the time-of-day, stored
--    separately from the existing scheduled_date/due_date (both date,
--    unchanged). tasks.due_at (new, timestamptz, nullable) is the computed,
--    hour-precision due instant for an occurrence; the existing due_date
--    (date) is also populated from it (workspace-local calendar date) so
--    every existing due-date reader (isOverdue, formatDate, sort order...)
--    keeps working unchanged for occurrences too. Neither column is granted
--    for UPDATE to authenticated (see the grant list below, unchanged from
--    002/005) -- both are generator-only, by construction, which is also
--    what makes a manual edit to an occurrence's own due_date permanent:
--    the generator only ever INSERTs, it never UPDATEs an existing row, so
--    there is nothing left to overwrite it. Likewise, editing a
--    recurring_schedules row never touches a task already generated from it
--    -- occurrences are snapshotted at generation time, not computed live.
--
--  * Priority target hours mirror src/lib/domain.ts's PRIORITY_TARGET_HOURS
--    (URGENT 2 / HIGH 6 / MEDIUM 48 / LOW 120) exactly, inlined in SQL since
--    the generator runs with no application runtime available. Keep the two
--    in sync if that mapping ever changes.
--
--  * The generator (private.generate_recurring_task_occurrences) is
--    SECURITY DEFINER -- it must be, since pg_cron has no authenticated
--    session -- but it never trusts a live auth.uid(). Authorization is
--    checked twice, by construction: once when the schedule itself is
--    created (RLS, below, using the exact same private.can_create_project
--    check an ordinary task/project create already uses -- no new
--    authorization rule is introduced), and again on every generator run,
--    re-verifying the schedule's created_by is still active and still holds
--    a role that may create tasks in that workspace (a schedule outlives the
--    session that made it; a since-deactivated or since-demoted creator must
--    not go on generating tasks silently). A schedule can never reach into a
--    workspace its creator was never authorized for in the first place.
--
--  * No DELETE grant on recurring_schedules (status moves to STOPPED
--    instead) and no UPDATE grant on workspace_id/project_id/created_by
--    (column-level grants only -- same technique 042 already uses for
--    workspaces.created_by/is_personal) -- a schedule can never be
--    re-pointed at a workspace/project its editor doesn't control.
--
--  * Registered in the existing scheduled-job system (037/038/039): same
--    cron.schedule() mechanism, same scheduled_job_health()/
--    retry_scheduled_job() functions extended in place (both already
--    evolved this way across 038/039 -- this is not a new pattern), same
--    "idempotent, safe to retry" contract. No second scheduler.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Types
-- -----------------------------------------------------------------------------
create type public.recurrence_type as enum ('ONE_TIME', 'DAILY', 'WEEKDAYS', 'WEEKLY', 'CUSTOM_WEEKDAYS');

create type public.recurring_schedule_status as enum ('ACTIVE', 'PAUSED', 'STOPPED');

-- -----------------------------------------------------------------------------
-- recurring_schedules (configuration only; never a task itself)
-- -----------------------------------------------------------------------------
create table public.recurring_schedules (
  id                  uuid primary key default gen_random_uuid(),
  workspace_id        uuid not null references public.workspaces (id) on delete cascade,
  -- Resolved once at creation time (General project when none chosen), same
  -- rule create_task already applies -- never re-resolved on each generation
  -- run, so a later change to a workspace's default project doesn't retarget
  -- an existing schedule.
  project_id          uuid not null references public.projects (id) on delete restrict,
  title               text not null check (char_length(trim(title)) between 1 and 500),
  description         text,
  priority            public.priority_level not null default 'MEDIUM',
  task_type           public.task_type not null default 'TASK',
  recurrence_type     public.recurrence_type not null,
  -- ISO day-of-week (1 = Monday .. 7 = Sunday, matching extract(isodow from ...)).
  -- Required for WEEKLY (exactly the days chosen -- typically one) and
  -- CUSTOM_WEEKDAYS (any subset); must be null for ONE_TIME/DAILY/WEEKDAYS,
  -- whose day set is implicit (see the generator).
  days_of_week        smallint[],
  start_date          date not null,
  -- Null = runs indefinitely (until paused/stopped). For ONE_TIME, ignored:
  -- exactly one occurrence is generated, on start_date.
  end_date            date,
  scheduled_time      time not null,
  -- Mirrors create_task's own p_assignee_ids/p_primary_assignee_id shape --
  -- not a separate junction table, so there is nothing new to keep in sync
  -- with task_assignees beyond the generator's own insert.
  assignee_ids        uuid[] not null,
  primary_assignee_id uuid,
  status              public.recurring_schedule_status not null default 'ACTIVE',
  created_by          uuid not null references public.profiles (id) on delete restrict,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  constraint recurring_schedules_dates_check check (end_date is null or end_date >= start_date),
  constraint recurring_schedules_days_required check (
    (recurrence_type in ('WEEKLY', 'CUSTOM_WEEKDAYS') and days_of_week is not null and array_length(days_of_week, 1) between 1 and 7)
    or (recurrence_type in ('DAILY', 'WEEKDAYS', 'ONE_TIME') and days_of_week is null)
  ),
  constraint recurring_schedules_days_valid check (days_of_week is null or days_of_week <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[]),
  constraint recurring_schedules_assignees_check check (array_length(assignee_ids, 1) between 1 and 50),
  constraint recurring_schedules_primary_check check (primary_assignee_id is null or primary_assignee_id = any (assignee_ids))
);

comment on table public.recurring_schedules is
  'Recurring task configuration. Never a task itself -- public.generate_recurring_task_occurrences() turns an ACTIVE schedule into independent public.tasks rows, one per scheduled calendar day.';
comment on column public.recurring_schedules.days_of_week is 'ISO day-of-week, 1=Monday..7=Sunday. Required for WEEKLY/CUSTOM_WEEKDAYS only.';

create index recurring_schedules_workspace_idx on public.recurring_schedules (workspace_id);
create index recurring_schedules_active_idx on public.recurring_schedules (status) where status = 'ACTIVE';

alter table public.recurring_schedules enable row level security;

-- Same shape as workspaces/projects/tasks read policies (047): company-wide
-- for Super Admin (monitoring-only, read never implies write here either),
-- ordinary membership for everyone else, plus Operational Manager's
-- department-wide read (047) for workspaces it does not belong to.
create policy "recurring_schedules: read accessible"
  on public.recurring_schedules for select to authenticated
  using (
    private.is_company_admin()
    or private.is_workspace_member(workspace_id)
    or private.is_operational_manager_in_department(workspace_id)
  );

-- Exactly the existing "may this caller create a task/project in this
-- workspace" rule (044) -- no new authorization logic. Super Admin has no
-- branch in can_create_project (046, monitoring-only), so it is excluded
-- here the same way it is excluded from task/project creation.
create policy "recurring_schedules: authorised creators can insert"
  on public.recurring_schedules for insert to authenticated
  with check (created_by = (select auth.uid()) and private.can_create_project(workspace_id));

-- Anyone who could have created a schedule in this workspace may also
-- pause/resume/stop or edit any schedule there (same "manage, not just
-- own" shape as can_manage_task for ordinary tasks). workspace_id/
-- project_id/created_by are not reachable via UPDATE at all (column grants
-- below), so this check only ever matters for the row's current workspace.
create policy "recurring_schedules: authorised managers can update"
  on public.recurring_schedules for update to authenticated
  using (private.can_create_project(workspace_id))
  with check (private.can_create_project(workspace_id));

-- No DELETE policy and no delete grant below: a schedule is retired by
-- setting status = 'STOPPED', never by removing the row (its generated
-- occurrences must keep a parent to point to).
grant select, insert on public.recurring_schedules to authenticated;
grant update (
  title, description, priority, task_type, recurrence_type, days_of_week,
  start_date, end_date, scheduled_time, assignee_ids, primary_assignee_id, status, updated_at
) on public.recurring_schedules to authenticated;

-- "active accounts only" restrictive policy, same shape as 032 added for
-- notifications/daily_reports/attendance_sessions.
create policy "recurring_schedules: active accounts only"
  on public.recurring_schedules as restrictive for all to authenticated
  using ((select private.current_user_role()) is not null)
  with check ((select private.current_user_role()) is not null);

-- -----------------------------------------------------------------------------
-- tasks: the occurrence link, independent of start_date/scheduled_date/due_date
-- -----------------------------------------------------------------------------
alter table public.tasks
  add column recurring_schedule_id uuid references public.recurring_schedules (id) on delete restrict,
  add column occurrence_date date,
  add column scheduled_time time,
  add column due_at timestamptz;

comment on column public.tasks.recurring_schedule_id is 'Set only on a generated occurrence; null for every manually-created task.';
comment on column public.tasks.occurrence_date is 'The calendar day this occurrence was generated for. Paired with recurring_schedule_id by a UNIQUE constraint -- the actual duplicate-prevention mechanism (ON CONFLICT DO NOTHING in the generator).';
comment on column public.tasks.scheduled_time is 'Time-of-day for a generated occurrence, stored separately from the existing scheduled_date (date-only). Null for every manually-created task.';
comment on column public.tasks.due_at is 'Hour-precision due instant for a generated occurrence (scheduled_date + scheduled_time, in the workspace''s timezone, plus the priority''s target hours). due_date (existing, date-only) is also populated from this, in the same timezone, so every existing due-date reader keeps working unchanged.';

alter table public.tasks
  add constraint tasks_occurrence_pair_check check ((recurring_schedule_id is null) = (occurrence_date is null)),
  add constraint tasks_occurrence_unique unique (recurring_schedule_id, occurrence_date);

create index tasks_recurring_schedule_idx on public.tasks (recurring_schedule_id) where recurring_schedule_id is not null;

-- Deliberately NOT added to the 002/005 column-level UPDATE grant: these four
-- columns are generator-only, by construction. That is also what makes a
-- manual edit to an already-generated occurrence's existing due_date/
-- scheduled_date permanent -- the generator only INSERTs, never UPDATEs an
-- existing row, so there is nothing to overwrite it later.

-- -----------------------------------------------------------------------------
-- Occurrence generator
-- -----------------------------------------------------------------------------

-- Horizon-bounded, idempotent, SECURITY DEFINER (no authenticated session
-- exists in a pg_cron run). Never backfills before today, even if a
-- schedule's start_date is in the past -- only today forward, up to
-- p_horizon_days ahead; re-activating a PAUSED schedule needs no special
-- "resume" bookkeeping for the same reason, the next run simply picks up
-- from today again.
create or replace function private.generate_recurring_task_occurrences(p_horizon_days integer default 7)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_schedule record;
  v_effective_days smallint[];
  v_range_start date;
  v_range_end date;
  v_date date;
  v_dow smallint;
  v_scheduled_at timestamptz;
  v_due_at timestamptz;
  v_due_date date;
  v_target_hours integer;
  v_task_id uuid;
  v_created integer := 0;
  v_authorized boolean;
begin
  if p_horizon_days is null or p_horizon_days < 0 or p_horizon_days > 90 then
    raise exception 'p_horizon_days must be between 0 and 90' using errcode = '22023';
  end if;

  for v_schedule in
    select rs.*, w.timezone as workspace_timezone
    from public.recurring_schedules rs
    join public.workspaces w on w.id = rs.workspace_id
    where rs.status = 'ACTIVE'
  loop
    -- Re-verify, on every run, that the creator may still create tasks in
    -- this workspace (see the header comment): a stale or since-revoked
    -- creator must not go on generating tasks. Mirrors private.
    -- can_create_project's ADMIN/OPERATIONAL_MANAGER branches, parameterised
    -- by the schedule's own created_by instead of an implicit auth.uid().
    select exists (
      select 1 from public.profiles p
      where p.id = v_schedule.created_by
        and p.is_active
        and (
          p.role = 'OPERATIONAL_MANAGER'
          or (
            p.role = 'ADMIN'
            and exists (
              select 1 from public.workspace_members wm
              where wm.workspace_id = v_schedule.workspace_id and wm.user_id = p.id
            )
          )
        )
    ) into v_authorized;

    if not v_authorized then
      continue;
    end if;

    v_effective_days := case v_schedule.recurrence_type
      when 'DAILY' then array[1, 2, 3, 4, 5, 6, 7]::smallint[]
      when 'WEEKDAYS' then array[1, 2, 3, 4, 5]::smallint[]
      else v_schedule.days_of_week
    end;

    if v_schedule.recurrence_type = 'ONE_TIME' then
      v_range_start := v_schedule.start_date;
      v_range_end := v_schedule.start_date;
    else
      v_range_start := greatest(v_schedule.start_date, current_date);
      v_range_end := least(coalesce(v_schedule.end_date, current_date + p_horizon_days), current_date + p_horizon_days);
    end if;

    if v_range_start > v_range_end then
      continue;
    end if;

    for v_date in select d::date from generate_series(v_range_start, v_range_end, interval '1 day') as d
    loop
      if v_schedule.recurrence_type <> 'ONE_TIME' then
        v_dow := extract(isodow from v_date)::smallint;
        if not (v_dow = any (v_effective_days)) then
          continue;
        end if;
      end if;

      -- Due date FOUNDATION: calculated from THIS occurrence's own scheduled
      -- date + time (workspace-local), never from the schedule's creation
      -- time or start_date. Mirrors src/lib/domain.ts's PRIORITY_TARGET_HOURS
      -- exactly -- keep the two in sync.
      v_target_hours := case v_schedule.priority
        when 'URGENT' then 2
        when 'HIGH' then 6
        when 'MEDIUM' then 48
        when 'LOW' then 120
      end;
      v_scheduled_at := (v_date::timestamp + v_schedule.scheduled_time) at time zone v_schedule.workspace_timezone;
      v_due_at := v_scheduled_at + (v_target_hours * interval '1 hour');
      v_due_date := (v_due_at at time zone v_schedule.workspace_timezone)::date;

      insert into public.tasks (
        project_id, workspace_id, title, description, status, priority, task_type,
        scheduled_date, scheduled_time, due_date, due_at, recurring_schedule_id, occurrence_date, created_by, progress
      ) values (
        v_schedule.project_id, v_schedule.workspace_id, v_schedule.title, v_schedule.description,
        'TODO', v_schedule.priority, v_schedule.task_type,
        v_date, v_schedule.scheduled_time, v_due_date, v_due_at, v_schedule.id, v_date, v_schedule.created_by, 0
      )
      on conflict (recurring_schedule_id, occurrence_date) do nothing
      returning id into v_task_id;

      if v_task_id is not null then
        insert into public.task_assignees (task_id, user_id, assigned_by, is_primary)
        select v_task_id, u, v_schedule.created_by, u = coalesce(v_schedule.primary_assignee_id, v_schedule.assignee_ids[1])
        from unnest(v_schedule.assignee_ids) u;
        -- Existing AFTER INSERT trigger on task_assignees (003,
        -- notify_task_assigned) fires here unchanged -- no new notification
        -- code.
        v_created := v_created + 1;
      end if;
    end loop;
  end loop;

  return v_created;
end;
$$;

comment on function private.generate_recurring_task_occurrences(integer) is
  'Idempotent: safe to run on any schedule, any number of times (ON CONFLICT DO NOTHING on tasks_occurrence_unique). Generates from today through p_horizon_days ahead (default 7) for every ACTIVE schedule whose creator can still create tasks in its workspace.';

revoke all on function private.generate_recurring_task_occurrences(integer) from public, anon;

-- -----------------------------------------------------------------------------
-- Scheduled-job registration (037/038/039's existing infrastructure -- no
-- second scheduler). Every 15 minutes, same cadence as daily-morning-reports.
-- -----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('generate-recurring-task-occurrences', '*/15 * * * *', 'select private.generate_recurring_task_occurrences()');
  else
    raise notice 'pg_cron is not available; schedule "select private.generate_recurring_task_occurrences()" every 15 minutes.';
  end if;
end;
$$;

-- scheduled_job_health() and retry_scheduled_job(), extended in place with
-- the new job -- the same way 038 and 039 already extended 037's originals
-- (not a new convention).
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

create or replace function public.retry_scheduled_job(p_job text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_result integer;
begin
  if not private.is_super_admin() then
    raise exception 'Only a super admin can run scheduled jobs' using errcode = '42501';
  end if;
  case p_job
    when 'daily-task-reminders' then
      v_result := private.send_daily_reminders();
    when 'daily-morning-reports' then
      v_result := private.generate_morning_reports();
    when 'client-reports' then
      v_result := private.generate_client_reports();
    when 'evening-report-reminders' then
      v_result := private.send_evening_report_reminders();
    when 'generate-recurring-task-occurrences' then
      v_result := private.generate_recurring_task_occurrences();
    else
      raise exception 'Unknown scheduled job' using errcode = '22023';
  end case;
  return coalesce(v_result, 0);
end;
$$;

comment on function public.retry_scheduled_job(text) is
  'Super admins: run one of the app''s idempotent scheduled jobs now (normal mode, never forced).';

revoke all on function public.scheduled_job_health() from public, anon;
grant execute on function public.scheduled_job_health() to authenticated;
revoke all on function public.retry_scheduled_job(text) from public, anon;
grant execute on function public.retry_scheduled_job(text) to authenticated;
