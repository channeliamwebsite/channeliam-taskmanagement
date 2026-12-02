-- =============================================================================
-- 058_fix_daily_recurring_generation.sql   (DAILY/WEEKDAYS over-generation +
-- priority-shifted due dates)
--
-- Two bugs in the occurrence generator (054, carried unchanged into 057),
-- both reported from real use on Team Today / My Day / Tasks:
--
--  1. DAILY and WEEKDAYS used the same p_horizon_days (default 7) lookahead
--     as WEEKLY/CUSTOM_WEEKDAYS. A "one per day" schedule needs none: the
--     very first cron tick after creating a DAILY schedule inserted 8 rows
--     at once (today through today+7), which is exactly what every reader
--     (Team Today, My Day, Tasks) correctly displayed -- the bug was that
--     those future rows existed in the database at all, not anything about
--     how they were queried or rendered.
--
--  2. due_date/due_at were computed as occurrence_date + scheduled_time +
--     PRIORITY_TARGET_HOURS[priority] (2h/6h/48h/120h) -- for MEDIUM/LOW this
--     pushed the real, stored due date 2-5 days past the occurrence's own
--     scheduled date. This duplicated, and disagreed with, the app's
--     existing informational "Target ..." badge (src/lib/data/tasks.ts
--     priorityTargetInfo/taskFlags, computed from created_at -- untouched by
--     this migration, already display-only for every task, recurring or
--     not): an occurrence ended up with two different priority-influenced
--     dates that matched neither each other nor its own scheduled day.
--
-- Fix (both changes live only inside the generator function body):
--
--  1. For DAILY and WEEKDAYS only, v_range_end is capped at current_date
--     regardless of p_horizon_days or the schedule's own end_date being
--     later. The loop is already current_date-anchored and idempotent on
--     every cron tick (15 min), so tomorrow's single row appears on its own
--     once current_date becomes tomorrow -- no new scheduling mechanism
--     needed. WEEKLY, CUSTOM_WEEKDAYS and ONE_TIME are untouched: they do
--     not exhibit this symptom (a 7-day window holds at most one or two of
--     their occurrences) and existing tests rely on their horizon lookahead.
--
--  2. For every recurrence type, due_date := occurrence_date (v_date) and
--     due_at := the occurrence's own scheduled instant -- no priority-hours
--     addition. v_target_hours and the priority case/when are removed
--     entirely; nothing else reads them.
--
-- recurring_occurrence_exclusions (057) is carried forward byte-for-byte --
-- same table, same trigger, same skip-check, same semantics, now simply
-- protecting a one-day window for DAILY/WEEKDAYS instead of a seven-day one.
-- A deleted occurrence (any recurrence type) still never regenerates.
-- =============================================================================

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
      -- NEW (058): today only, regardless of p_horizon_days or end_date
      -- being further out -- tomorrow's row is this same loop's problem
      -- tomorrow, not today's.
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

      -- NEW (058): due date is the occurrence's own scheduled day -- never
      -- shifted by priority. The Priority SLA "Target ..." badge stays a
      -- separate, informational, created_at-based display value (domain.ts
      -- priorityTarget/tasks.ts priorityTargetInfo), computed the same way
      -- for every task; this column is not where it lives.
      v_scheduled_at := (v_date::timestamp + v_schedule.scheduled_time) at time zone v_schedule.workspace_timezone;

      insert into public.tasks (
        project_id, workspace_id, title, description, status, priority, task_type,
        scheduled_date, scheduled_time, due_date, due_at, recurring_schedule_id, occurrence_date, created_by, progress
      ) values (
        v_schedule.project_id, v_schedule.workspace_id, v_schedule.title, v_schedule.description,
        'TODO', v_schedule.priority, v_schedule.task_type,
        v_date, v_schedule.scheduled_time, v_date, v_scheduled_at, v_schedule.id, v_date, v_schedule.created_by, 0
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

comment on function private.generate_recurring_task_occurrences(integer) is
  'Idempotent: safe to run on any schedule, any number of times (ON CONFLICT DO NOTHING on tasks_occurrence_unique, and skips any (schedule, date) recorded in recurring_occurrence_exclusions, 057). DAILY/WEEKDAYS generate today only (058); WEEKLY/CUSTOM_WEEKDAYS/ONE_TIME generate through p_horizon_days ahead (default 7). due_date/due_at always equal the occurrence''s own scheduled day/instant (058) -- never priority-shifted. Runs for every ACTIVE schedule whose creator can still create tasks in its workspace.';
