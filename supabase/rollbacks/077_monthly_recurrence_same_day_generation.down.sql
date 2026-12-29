-- Rollback of 077 (monthly recurrence, same-day generation). Restores 059's
-- generator, generate_first_occurrence and 09:00 IST cron. Tasks already
-- created stay. Refuses to run while MONTHLY schedules exist (the old type
-- cannot hold them): decide about those first; nothing is deleted here.
begin;
do $$
begin
  if exists (select 1 from public.recurring_schedules where recurrence_type::text = 'MONTHLY') then
    raise exception 'MONTHLY schedules exist; 077 cannot be rolled back while they do';
  end if;
end;
$$;

drop trigger if exists set_recurring_schedule_workspace on public.recurring_schedules;
drop trigger if exists validate_recurring_schedule_assignees on public.recurring_schedules;
drop function if exists private.set_recurring_schedule_workspace();
drop function if exists private.validate_recurring_schedule_assignees();
drop function if exists private.generate_recurring_task_occurrences(integer, uuid, timestamptz);
drop function if exists private.can_be_assigned_in_project(uuid, uuid);

alter table public.recurring_schedules
  drop constraint recurring_schedules_days_required,
  drop constraint recurring_schedules_day_of_month_check;
alter table public.recurring_schedules drop column day_of_month;
alter type public.recurrence_type rename to recurrence_type_077;
create type public.recurrence_type as enum ('ONE_TIME', 'DAILY', 'WEEKDAYS', 'WEEKLY', 'CUSTOM_WEEKDAYS');
alter table public.recurring_schedules
  alter column recurrence_type type public.recurrence_type using recurrence_type::text::public.recurrence_type;
drop type public.recurrence_type_077;
alter table public.recurring_schedules add constraint recurring_schedules_days_required check (
  (recurrence_type in ('WEEKLY', 'CUSTOM_WEEKDAYS') and days_of_week is not null and array_length(days_of_week, 1) between 1 and 7)
  or (recurrence_type in ('DAILY', 'WEEKDAYS', 'ONE_TIME') and days_of_week is null)
);

-- From here on: 059, unchanged.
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
delete from supabase_migrations.schema_migrations where version = '077';
commit;
