-- =============================================================================
-- 077: monthly recurrence, and occurrences that reach My Day on their own day
--
-- Extends the existing recurring-task engine (054, 057-059). Same tables, same
-- cron job, same UNIQUE (recurring_schedule_id, occurrence_date) guard, same
-- RLS policies. No row of recurring_schedules or tasks is changed or deleted.
--
-- 1. MONTHLY: a new recurrence type plus recurring_schedules.day_of_month
--    (1-31). A month without that date uses its last day (31 -> 30 April,
--    29 -> 28 February), so no month is ever skipped.
--    The enum is re-created rather than extended with ADD VALUE: a value added
--    by ADD VALUE cannot be used before commit, which would make a rolled-back
--    rehearsal impossible, and it can never be removed by a rollback.
--
-- 2. private.generate_recurring_task_occurrences:
--    * "today" is the workspace's own date (Asia/Kolkata by default), not
--      current_date. The database runs in UTC, so between 00:00 and 05:30 IST
--      current_date is still yesterday and a new schedule got no task.
--    * the default horizon is 0 days (was 7). WEEKLY occurrences used to be
--      created up to a week early: listed in My Tasks at once, but not in My
--      Day, and announced days ahead. Every type now appears in both on its
--      own day. A larger horizon can still be passed explicitly.
--    * one broken schedule no longer stops all the others. An assignee who was
--      deactivated or left the workspace made the insert fail, which aborted
--      the whole run for everybody. People who can no longer be assigned are
--      left out; a schedule with nobody left creates nothing; any other error
--      is a warning in the database log and the run continues.
--    * authorisation and timezone use the project's workspace: that is where
--      the task is created (validate_task derives it from the project).
--    * p_now exists for tests, as in send_daily_reminders (006).
--
-- 3. New schedules (two triggers): a new schedule takes its workspace from its
--    project and accepts only people who could be assigned an ordinary task
--    there (the 030 rule and message). Before, a schedule could be saved whose
--    tasks could never be created. The existing INSERT policy then checks that
--    workspace.
--
-- 4. generate_first_occurrence: also for whoever may manage the schedule (the
--    054 UPDATE policy), so resuming on a scheduled day creates that day's task.
--
-- 5. Cron: 07:00 and 09:00 IST (was 09:00 only). Tasks are there before the
--    09:00 morning report and digest; the second, idempotent run is a catch-up.
--
-- Apply BEFORE deploying the app version that offers Monthly.
-- Rollback: supabase/rollbacks/077_monthly_recurrence_same_day_generation.down.sql
-- =============================================================================

-- 1. MONTHLY ------------------------------------------------------------------
alter table public.recurring_schedules drop constraint recurring_schedules_days_required;

alter type public.recurrence_type rename to recurrence_type_before_077;
create type public.recurrence_type as enum ('ONE_TIME', 'DAILY', 'WEEKDAYS', 'WEEKLY', 'CUSTOM_WEEKDAYS', 'MONTHLY');
alter table public.recurring_schedules
  alter column recurrence_type type public.recurrence_type using recurrence_type::text::public.recurrence_type;
drop type public.recurrence_type_before_077;

alter table public.recurring_schedules
  add column day_of_month smallint,
  add constraint recurring_schedules_days_required check (
    (recurrence_type in ('WEEKLY', 'CUSTOM_WEEKDAYS') and days_of_week is not null and array_length(days_of_week, 1) between 1 and 7)
    or (recurrence_type in ('DAILY', 'WEEKDAYS', 'ONE_TIME', 'MONTHLY') and days_of_week is null)
  ),
  add constraint recurring_schedules_day_of_month_check check (
    (recurrence_type = 'MONTHLY' and day_of_month is not null and day_of_month between 1 and 31)
    or (recurrence_type <> 'MONTHLY' and day_of_month is null)
  );

comment on column public.recurring_schedules.day_of_month is
  'MONTHLY only: day of the month, 1-31. A month without that date uses its last day.';

grant update (day_of_month) on public.recurring_schedules to authenticated;

-- 2. Generator ----------------------------------------------------------------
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
revoke all on function private.can_be_assigned_in_project(uuid, uuid) from public, anon, authenticated;

-- New signature: drop the old one so no ambiguous overload remains (as in 059).
drop function if exists private.generate_recurring_task_occurrences(integer, uuid);

create or replace function private.generate_recurring_task_occurrences(
  p_horizon_days integer default 0,
  p_schedule_id uuid default null,
  p_now timestamptz default now()
)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_schedule record;
  v_today date;
  v_range_start date;
  v_range_end date;
  v_date date;
  v_due boolean;
  v_assignees uuid[];
  v_primary uuid;
  v_task_id uuid;
  v_created integer := 0;
  v_schedule_created integer;
begin
  if p_horizon_days is null or p_horizon_days < 0 or p_horizon_days > 90 then
    raise exception 'p_horizon_days must be between 0 and 90' using errcode = '22023';
  end if;

  for v_schedule in
    with due as (
      select rs as schedule, pr.workspace_id
      from public.recurring_schedules rs
      join public.projects pr on pr.id = rs.project_id
      where rs.status = 'ACTIVE'
        and (p_schedule_id is null or rs.id = p_schedule_id)
    ),
    -- Once per workspace: validating a timezone name reads the whole catalogue.
    zones as materialized (
      select w.workspace_id, private.workspace_timezone(w.workspace_id) as tz
      from (select distinct workspace_id from due) w
    )
    select (due.schedule).*, due.workspace_id as task_workspace_id, zones.tz
    from due
    join zones on zones.workspace_id = due.workspace_id
    order by (due.schedule).created_at, (due.schedule).id
  loop
    v_schedule_created := 0;
    -- Its own block: an error in one schedule undoes only that schedule.
    begin
      -- 054: the creator must still be allowed to create tasks here.
      if not exists (
        select 1 from public.profiles p
        where p.id = v_schedule.created_by
          and p.is_active
          and (
            p.role = 'OPERATIONAL_MANAGER'
            or (
              p.role = 'ADMIN'
              and exists (
                select 1 from public.workspace_members wm
                where wm.workspace_id = v_schedule.task_workspace_id and wm.user_id = p.id
              )
            )
          )
      ) then
        continue;
      end if;

      select array_agg(u.id order by u.ord) into v_assignees
      from unnest(v_schedule.assignee_ids) with ordinality as u(id, ord)
      where private.can_be_assigned_in_project(v_schedule.project_id, u.id);
      if v_assignees is null then
        raise warning 'Recurring schedule % has no assignee who can be assigned; nothing created', v_schedule.id;
        continue;
      end if;
      v_primary := case when v_schedule.primary_assignee_id = any (v_assignees)
        then v_schedule.primary_assignee_id else v_assignees[1] end;

      v_today := (p_now at time zone v_schedule.tz)::date;
      if v_schedule.recurrence_type = 'ONE_TIME' then
        v_range_start := v_schedule.start_date;
        v_range_end := v_schedule.start_date;
      else
        -- Never backfills. DAILY / WEEKDAYS: today only, whatever the horizon (058).
        v_range_start := greatest(v_schedule.start_date, v_today);
        v_range_end := case when v_schedule.recurrence_type in ('DAILY', 'WEEKDAYS')
          then v_today else v_today + p_horizon_days end;
        v_range_end := least(coalesce(v_schedule.end_date, v_range_end), v_range_end);
      end if;

      for v_date in select d::date from generate_series(v_range_start, v_range_end, interval '1 day') as d
      loop
        v_due := case v_schedule.recurrence_type
          when 'ONE_TIME' then true
          when 'DAILY' then true
          when 'WEEKDAYS' then extract(isodow from v_date) between 1 and 5
          when 'MONTHLY' then extract(day from v_date) = least(
            v_schedule.day_of_month,
            extract(day from date_trunc('month', v_date::timestamp) + interval '1 month' - interval '1 day'))
          else extract(isodow from v_date)::smallint = any (v_schedule.days_of_week)
        end;
        if not v_due then
          continue;
        end if;

        -- 057: a deleted occurrence is never created again.
        if exists (
          select 1 from public.recurring_occurrence_exclusions e
          where e.recurring_schedule_id = v_schedule.id and e.occurrence_date = v_date
        ) then
          continue;
        end if;

        -- 058/059: every date of the task is the occurrence's own day.
        insert into public.tasks (
          project_id, workspace_id, title, description, status, priority, task_type,
          start_date, scheduled_date, scheduled_time, due_date, due_at,
          recurring_schedule_id, occurrence_date, created_by, progress
        ) values (
          v_schedule.project_id, v_schedule.task_workspace_id, v_schedule.title, v_schedule.description,
          'TODO', v_schedule.priority, v_schedule.task_type,
          v_date, v_date, v_schedule.scheduled_time, v_date,
          (v_date::timestamp + v_schedule.scheduled_time) at time zone v_schedule.tz,
          v_schedule.id, v_date, v_schedule.created_by, 0
        )
        on conflict (recurring_schedule_id, occurrence_date) do nothing
        returning id into v_task_id;

        if v_task_id is not null then
          insert into public.task_assignees (task_id, user_id, assigned_by, is_primary)
          select v_task_id, u, v_schedule.created_by, u = v_primary
          from unnest(v_assignees) u;
          v_schedule_created := v_schedule_created + 1;
        end if;
      end loop;

      v_created := v_created + v_schedule_created;
    exception when others then
      raise warning 'Recurring schedule % failed: % (%)', v_schedule.id, sqlerrm, sqlstate;
    end;
  end loop;

  return v_created;
end;
$$;

comment on function private.generate_recurring_task_occurrences(integer, uuid, timestamptz) is
  'Turns every ACTIVE recurring schedule into ordinary tasks for today in the workspace''s own timezone (plus p_horizon_days, default 0, except DAILY/WEEKDAYS). Idempotent: UNIQUE (recurring_schedule_id, occurrence_date) and recurring_occurrence_exclusions. A failing schedule is logged as a warning and does not stop the others.';

revoke all on function private.generate_recurring_task_occurrences(integer, uuid, timestamptz) from public, anon, authenticated;

-- 3. New schedules -------------------------------------------------------------
create or replace function private.set_recurring_schedule_workspace()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  select pr.workspace_id into new.workspace_id from public.projects pr where pr.id = new.project_id;
  if new.workspace_id is null then
    raise exception 'Project not found' using errcode = '23503';
  end if;
  return new;
end;
$$;

create or replace function private.validate_recurring_schedule_assignees()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if exists (
    select 1 from unnest(new.assignee_ids) u
    where u is null or not private.can_be_assigned_in_project(new.project_id, u)
  ) then
    raise exception 'Assignee must be an active member of the task''s workspace' using errcode = '23514';
  end if;
  return null;
end;
$$;
revoke all on function private.set_recurring_schedule_workspace(), private.validate_recurring_schedule_assignees()
from public, anon, authenticated;

create trigger set_recurring_schedule_workspace
  before insert on public.recurring_schedules
  for each row execute function private.set_recurring_schedule_workspace();
-- AFTER, so the RLS policies decide first who may save a schedule at all.
create trigger validate_recurring_schedule_assignees
  after insert or update of assignee_ids on public.recurring_schedules
  for each row execute function private.validate_recurring_schedule_assignees();

-- 4. Immediate generation (create, resume) --------------------------------------
create or replace function public.generate_first_occurrence(p_schedule_id uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.recurring_schedules rs
    where rs.id = p_schedule_id
      and (rs.created_by = (select auth.uid()) or private.can_create_project(rs.workspace_id))
  ) then
    raise exception 'You cannot generate occurrences for this schedule' using errcode = '42501';
  end if;
  return private.generate_recurring_task_occurrences(p_schedule_id => p_schedule_id);
end;
$$;

comment on function public.generate_first_occurrence(uuid) is
  'Called after a schedule is created or resumed: creates today''s occurrence if today is a scheduled day, without waiting for the next cron run. Same idempotent path as the scheduler.';

-- 5. Cron: 07:00 and 09:00 IST (01:30 and 03:30 UTC, no DST) ---------------------
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('generate-recurring-task-occurrences', '30 1,3 * * *', 'select private.generate_recurring_task_occurrences()');
  else
    raise notice 'pg_cron is not available; schedule "select private.generate_recurring_task_occurrences()" at 01:30 and 03:30 UTC.';
  end if;
end;
$$;
