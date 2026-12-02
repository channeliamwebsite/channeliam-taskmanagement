-- =============================================================================
-- 059_rolling_daily_generation.sql   (immediate first occurrence + daily
-- 9:00 AM IST cadence + start_date)
--
-- Three changes, all additive to 058's generator -- no behavior it already
-- has (DAILY/WEEKDAYS capped at today, due_date = occurrence_date, the 057
-- exclusion check, WEEKLY/CUSTOM_WEEKDAYS/ONE_TIME's horizon) is touched:
--
--  1. private.generate_recurring_task_occurrences gains an optional
--     p_schedule_id uuid default null filter. Every existing caller (the
--     cron job, retry_scheduled_job) omits it and processes every ACTIVE
--     schedule exactly as before; passing one restricts the run to that
--     single schedule, for the new "generate this one schedule's first
--     occurrence right now" path below.
--
--  2. public.generate_first_occurrence(p_schedule_id), modeled directly on
--     038's generate_client_reports_now: SECURITY DEFINER, checks the
--     caller owns the schedule (created_by = auth.uid()), then calls the
--     private generator scoped to just that schedule. createRecurringSchedule
--     calls this right after inserting a schedule, so its first occurrence
--     (any recurrence type -- not just DAILY) appears immediately instead of
--     waiting for the next cron tick.
--
--  3. tasks.start_date is now set to the occurrence's own day too (it was
--     left null before). scheduled_date and due_date already equalled
--     occurrence_date; this makes start_date consistent with both, so
--     start-date filters (Tasks page "Start from/Start to") also see
--     occurrences, which they could not before.
--
-- The cron job itself moves from every 15 minutes to once daily at 9:00 AM
-- IST (Asia/Kolkata has no DST, fixed UTC+5:30 -> 03:30 UTC), matching the
-- "daily at HH:MM India time" convention 038's client-reports job already
-- uses ('45 0 * * *', commented "06:15 India time"). No new catch-up
-- mechanism is needed for a missed run: the generator has no notion of
-- "did today already happen" -- it is idempotent and current_date-anchored,
-- so any later invocation that same day (pg_cron's own retry, or the
-- existing retry_scheduled_job('generate-recurring-task-occurrences'),
-- already wired to this job since 054) safely creates the missed occurrence
-- with no duplicates and no extra future days.
-- =============================================================================

-- Adding p_schedule_id changes the signature, so CREATE OR REPLACE would
-- create a second overload alongside the old (integer)-only one instead of
-- replacing it, leaving every existing one-argument call ambiguous between
-- the two. Drop the old signature first (same technique 056 used for a
-- removed function).
drop function if exists private.generate_recurring_task_occurrences(integer);

create or replace function private.generate_recurring_task_occurrences(p_horizon_days integer default 7, p_schedule_id uuid default null)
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
      and (p_schedule_id is null or rs.id = p_schedule_id)
  loop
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
    elsif v_schedule.recurrence_type in ('DAILY', 'WEEKDAYS') then
      -- 058: today only, regardless of p_horizon_days or end_date being
      -- further out -- tomorrow's row is this same loop's problem tomorrow.
      v_range_start := greatest(v_schedule.start_date, current_date);
      v_range_end := least(coalesce(v_schedule.end_date, current_date), current_date);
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

      -- 057: a date this schedule's generator already produced and whose
      -- occurrence was then explicitly deleted stays deleted -- never
      -- regenerated. Unchanged by this migration.
      if exists (
        select 1 from public.recurring_occurrence_exclusions e
        where e.recurring_schedule_id = v_schedule.id and e.occurrence_date = v_date
      ) then
        continue;
      end if;

      -- 058: due date is the occurrence's own scheduled day -- never shifted
      -- by priority (the informational "Target ..." SLA badge stays a
      -- separate, created_at-based display value, same as any other task).
      v_scheduled_at := (v_date::timestamp + v_schedule.scheduled_time) at time zone v_schedule.workspace_timezone;

      insert into public.tasks (
        project_id, workspace_id, title, description, status, priority, task_type,
        start_date, scheduled_date, scheduled_time, due_date, due_at, recurring_schedule_id, occurrence_date, created_by, progress
      ) values (
        v_schedule.project_id, v_schedule.workspace_id, v_schedule.title, v_schedule.description,
        'TODO', v_schedule.priority, v_schedule.task_type,
        v_date, v_date, v_schedule.scheduled_time, v_date, v_scheduled_at, v_schedule.id, v_date, v_schedule.created_by, 0
      )
      on conflict (recurring_schedule_id, occurrence_date) do nothing
      returning id into v_task_id;

      if v_task_id is not null then
        insert into public.task_assignees (task_id, user_id, assigned_by, is_primary)
        select v_task_id, u, v_schedule.created_by, u = coalesce(v_schedule.primary_assignee_id, v_schedule.assignee_ids[1])
        from unnest(v_schedule.assignee_ids) u;
        v_created := v_created + 1;
      end if;
    end loop;
  end loop;

  return v_created;
end;
$$;

comment on function private.generate_recurring_task_occurrences(integer, uuid) is
  'Idempotent: safe to run on any schedule, any number of times (ON CONFLICT DO NOTHING on tasks_occurrence_unique, and skips any (schedule, date) recorded in recurring_occurrence_exclusions, 057). DAILY/WEEKDAYS generate today only (058); WEEKLY/CUSTOM_WEEKDAYS/ONE_TIME generate through p_horizon_days ahead (default 7). start_date/due_date/due_at always equal the occurrence''s own scheduled day/instant (058, 059) -- never priority-shifted. p_schedule_id (059), when given, restricts the run to that one schedule (used by generate_first_occurrence); null (every existing caller) processes every ACTIVE schedule, as before. Runs for every ACTIVE schedule whose creator can still create tasks in its workspace.';

revoke all on function private.generate_recurring_task_occurrences(integer, uuid) from public, anon;

-- -----------------------------------------------------------------------------
-- Immediate first occurrence on creation.
-- -----------------------------------------------------------------------------
create or replace function public.generate_first_occurrence(p_schedule_id uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.recurring_schedules where id = p_schedule_id and created_by = (select auth.uid())
  ) then
    raise exception 'You cannot generate occurrences for this schedule' using errcode = '42501';
  end if;
  return private.generate_recurring_task_occurrences(p_schedule_id => p_schedule_id);
end;
$$;

comment on function public.generate_first_occurrence(uuid) is
  'Called by createRecurringSchedule right after insert: generates that one schedule''s first occurrence immediately (any recurrence type), instead of waiting for the next 9 AM IST cron tick. Same idempotent path as the scheduler (generate_recurring_task_occurrences, scoped to this schedule) -- safe to call more than once, and safe even if the regular cron also fires for it around the same time.';

revoke all on function public.generate_first_occurrence(uuid) from public, anon;
grant execute on function public.generate_first_occurrence(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- Cron: once daily at 9:00 AM IST (03:30 UTC, no DST) instead of every 15
-- minutes. cron.schedule() with an existing job name updates that job in
-- place (same mechanism 054 already registered it with).
-- -----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('generate-recurring-task-occurrences', '30 3 * * *', 'select private.generate_recurring_task_occurrences()');
  else
    raise notice 'pg_cron is not available; schedule "select private.generate_recurring_task_occurrences()" daily at 03:30 UTC (9:00 AM IST).';
  end if;
end;
$$;
