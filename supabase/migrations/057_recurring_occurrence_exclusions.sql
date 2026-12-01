-- =============================================================================
-- 057_recurring_occurrence_exclusions.sql   (permanent per-date deletion for
-- recurring occurrences)
--
-- Gap closed: deleting a generated occurrence (an ordinary public.tasks row,
-- 054) only removes that row. 054's duplicate guard (ON CONFLICT ON
-- (recurring_schedule_id, occurrence_date) DO NOTHING) only stops the
-- generator from inserting a SECOND row for a date that still has one -- it
-- does nothing once that row is gone, so the next run, seeing no row for
-- that date, generates a fresh one. This migration adds a durable record of
-- "this date was deliberately removed" that the generator consults before
-- inserting, so a deleted occurrence stays deleted.
--
-- Design (approved; see the design-review discussion in this session):
--
--  * recurring_occurrence_exclusions is a new, tiny, write-mostly table --
--    not a soft-delete flag on tasks itself. tasks rows keep meaning exactly
--    what they do today (and remain deletable along with their comments/
--    attachments/time entries per 056); nothing that already reads tasks
--    needs to change or start filtering anything out.
--
--  * Recorded by a new AFTER DELETE trigger on public.tasks, separate from
--    056's protect_task_history (which only validates and blocks; this one
--    only records, never blocks) -- same separation-of-concerns 017 already
--    uses for log_task_deleted alongside the same table's other triggers.
--    Deliberately fires for EVERY deleted occurrence row, direct target or
--    FK-cascade descendant alike (unlike protect_task_history/
--    log_task_deleted, which skip cascade rows for unrelated reasons --
--    avoiding redundant subtree validation, avoiding audit-log spam): every
--    occurrence actually removed from the table must stop being
--    regenerated, regardless of how its deletion was triggered.
--
--  * Skipped entirely when there is no signed-in user (auth.uid() is null):
--    the only such path is the trusted whole-workspace teardown (023/027),
--    where the owning recurring_schedules row is being removed in the same
--    operation -- there is nothing to exclude future generation from, and
--    any exclusion row inserted in that instant would itself be cascaded
--    away (below) before the statement finishes. This mirrors every other
--    "trusted call" check in this schema (e.g. 056's protect_task_history).
--
--  * recurring_schedule_id references recurring_schedules ON DELETE CASCADE
--    (not restrict, unlike tasks.recurring_schedule_id): a schedule itself
--    is never deleted by the app (054 -- no DELETE grant, retired via
--    status = 'STOPPED'), so in practice this only resolves during the
--    trusted workspace-teardown path above, where it self-cleans.
--
--  * occurrence_date is copied verbatim from the deleted row's own
--    occurrence_date -- no recomputation, no timezone conversion. The
--    generator compares it against v_date, the same plain, already
--    workspace-local `date` value 054 already uses for its own
--    tasks_occurrence_unique check -- both sides are timezone-naive `date`
--    values, so there is no TZ math for a bug to hide in.
--
--  * UNIQUE (recurring_schedule_id, occurrence_date): deleting the same
--    occurrence twice (impossible for one row, but bulk deletion or a
--    cascade could in principle attempt the same pair once already excluded
--    by an earlier, unrelated delete) is a no-op via ON CONFLICT DO NOTHING
--    in the trigger, not an error.
--
--  * Zero application code changes: deleteTask and bulkDeleteTasks
--    (src/lib/actions/tasks.ts) are untouched. The exclusion is recorded
--    entirely by the trigger, in the same statement and transaction as the
--    delete -- atomic with it, and rolled back with it if any BEFORE DELETE
--    trigger (056) aborts the statement.
--
--  * The generator (private.generate_recurring_task_occurrences) is
--    reproduced byte-for-byte from 054 except for one added `continue` in
--    its existing per-day loop. Nothing else about generation -- recurrence
--    types, horizon, due-date math, assignee inserts -- changes.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- recurring_occurrence_exclusions
-- -----------------------------------------------------------------------------
create table public.recurring_occurrence_exclusions (
  id                    uuid primary key default gen_random_uuid(),
  recurring_schedule_id uuid not null references public.recurring_schedules (id) on delete cascade,
  occurrence_date       date not null,
  deleted_at            timestamptz not null default now(),
  deleted_by            uuid references public.profiles (id) on delete set null,
  constraint recurring_occurrence_exclusions_unique unique (recurring_schedule_id, occurrence_date)
);

comment on table public.recurring_occurrence_exclusions is
  'One row per (schedule, date) whose generated occurrence was deliberately deleted. Consulted by private.generate_recurring_task_occurrences so that date is never regenerated. Written only by private.record_occurrence_exclusion (AFTER DELETE on public.tasks); nothing in the app reads or writes this table directly.';
comment on column public.recurring_occurrence_exclusions.occurrence_date is
  'Copied verbatim from the deleted task''s own occurrence_date -- no recomputation, same workspace-local calendar date the generator already compares against.';

-- Private, generator/trigger-only: no policy, no grant to authenticated/anon.
-- Both the trigger (below) and the generator (054) run SECURITY DEFINER as
-- the function owner, so RLS is irrelevant to them either way; this just
-- ensures no future ordinary-role code path can read or write it by mistake.
alter table public.recurring_occurrence_exclusions enable row level security;

-- -----------------------------------------------------------------------------
-- Recording trigger: fires for every occurrence row actually deleted.
-- -----------------------------------------------------------------------------
create or replace function private.record_occurrence_exclusion()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Trusted call with no signed-in user (service role; the only such path is
  -- whole-workspace teardown, 023/027) -- the schedule itself is being
  -- removed in the same operation, so there is nothing to exclude future
  -- generation from.
  if (select auth.uid()) is null then
    return old;
  end if;

  insert into public.recurring_occurrence_exclusions (recurring_schedule_id, occurrence_date, deleted_by)
  values (old.recurring_schedule_id, old.occurrence_date, (select auth.uid()))
  on conflict (recurring_schedule_id, occurrence_date) do nothing;

  return old;
end;
$$;

comment on function private.record_occurrence_exclusion() is
  'AFTER DELETE on public.tasks: records a permanent exclusion for every deleted recurring occurrence (direct or cascaded), so private.generate_recurring_task_occurrences never recreates it. Records nothing for a trusted call with no signed-in user (whole-workspace teardown).';

create trigger record_occurrence_exclusion
  after delete on public.tasks
  for each row
  when (old.recurring_schedule_id is not null)
  execute function private.record_occurrence_exclusion();

-- -----------------------------------------------------------------------------
-- Occurrence generator: byte-for-byte unchanged from 054 except for the one
-- added exclusion check inside the existing per-day loop.
-- -----------------------------------------------------------------------------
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

      -- NEW (057): a date this schedule's generator already produced and
      -- whose occurrence was then explicitly deleted stays deleted -- never
      -- regenerated. Everything else in this loop is unchanged from 054.
      if exists (
        select 1 from public.recurring_occurrence_exclusions e
        where e.recurring_schedule_id = v_schedule.id and e.occurrence_date = v_date
      ) then
        continue;
      end if;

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
        v_created := v_created + 1;
      end if;
    end loop;
  end loop;

  return v_created;
end;
$$;

comment on function private.generate_recurring_task_occurrences(integer) is
  'Idempotent: safe to run on any schedule, any number of times (ON CONFLICT DO NOTHING on tasks_occurrence_unique, and skips any (schedule, date) recorded in recurring_occurrence_exclusions, 057). Generates from today through p_horizon_days ahead (default 7) for every ACTIVE schedule whose creator can still create tasks in its workspace.';
