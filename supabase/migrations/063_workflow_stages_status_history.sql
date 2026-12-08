-- =============================================================================
-- 063: workflow stages + task status history (TaskManagement 2.0)
--
-- Tasks stay the only work item. Additive only:
--   * tasks.workflow_type (NOT NULL, default 'NONE'): a top-level task marked
--     NEWS / CREATIVE / DIGITAL is a workflow item. Every existing task is
--     NONE and behaves exactly as before.
--   * tasks.stage_kind (NULL by default): a child task with a stage kind is a
--     stage of a workflow item (WRITING, CREATIVE, REVIEW, PUBLISHING, OTHER).
--     Ordinary subtasks keep NULL and are untouched. Stage owner = the task's
--     primary assignee (already enforced: exactly one primary, 003/022).
--     Parallel stages = no task_dependencies row; sequential = existing
--     FINISH_TO_START dependencies. No new task statuses: "submitted" is
--     IN_REVIEW, "changes requested" is IN_REVIEW -> IN_PROGRESS.
--   * validate_task_workflow trigger (rules apply only to workflow rows):
--       - workflow items are top-level and never in a personal workspace;
--       - a stage's parent must be a workflow item; stages have no subtasks;
--       - a workflow item cannot be COMPLETED while a stage is open;
--       - a production stage is COMPLETED (approved) only by an Admin or
--         Operational Manager who manages the item -- never by an Individual,
--         including the stage's own owner;
--       - workflow_type / stage_kind / department_id may be changed only by
--         someone who can assign or fully edit the task (assignees cannot).
--   * public.task_status_history: one row per status change, written only by
--     trigger; read wherever the task is readable. Backfilled from the
--     existing STATUS_CHANGED activity logs (best effort).
--   * public.task_status_segments (security_invoker view): status intervals
--     used for waiting / revision / approval / turnaround calculations.
--   * public.create_workflow_task(): create_task + workflow columns, in one
--     transaction, as the caller (RLS and every existing trigger still apply).
-- Nothing in HR, recurring schedules, timers or notifications is changed.
-- Rollback: supabase/rollbacks/063_workflow_stages_status_history.down.sql
-- =============================================================================

create type public.workflow_type as enum ('NONE', 'NEWS', 'CREATIVE', 'DIGITAL');
create type public.workflow_stage_kind as enum ('WRITING', 'CREATIVE', 'REVIEW', 'PUBLISHING', 'OTHER');

alter table public.tasks
  add column workflow_type public.workflow_type not null default 'NONE',
  add column stage_kind public.workflow_stage_kind;

grant update (workflow_type, stage_kind, department_id) on public.tasks to authenticated;

create index tasks_workflow_items_idx on public.tasks (workspace_id, created_at desc) where workflow_type <> 'NONE';
create index tasks_stage_parent_idx on public.tasks (parent_task_id) where stage_kind is not null;

-- -----------------------------------------------------------------------------
-- Workflow rules
-- -----------------------------------------------------------------------------
create or replace function private.validate_task_workflow()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_parent record;
begin
  -- Structural columns: only people who can assign / fully edit the task.
  if tg_op = 'UPDATE'
     and pg_trigger_depth() = 1
     and (select auth.uid()) is not null
     and (new.workflow_type, new.stage_kind, new.department_id)
         is distinct from (old.workflow_type, old.stage_kind, old.department_id)
     and not (private.can_assign_task(old.id) or private.can_edit_or_delete_own_task(old.id)) then
    raise exception 'Only the task''s manager can change its workflow, stage or department' using errcode = '42501';
  end if;

  -- Stage approval: the owner submits a production stage (IN_REVIEW); only an
  -- Admin or Operational Manager who manages the work item may complete it.
  -- An Individual never completes a stage, even their own, whatever path the
  -- update comes from. Publishing stages complete through
  -- mark_publication_published (064); trusted server paths (no user) are not
  -- affected.
  if new.stage_kind is not null and new.stage_kind <> 'PUBLISHING'
     and new.status = 'COMPLETED'
     and (tg_op = 'INSERT' or old.status is distinct from 'COMPLETED')
     and (select auth.uid()) is not null
     and (private.current_user_role() is distinct from 'ADMIN'
          and private.current_user_role() is distinct from 'OPERATIONAL_MANAGER'
          or not (private.can_assign_task(new.parent_task_id) or private.can_edit_or_delete_own_task(new.parent_task_id))) then
    raise exception 'Only the item''s coordinator or an authorised Admin or Operational Manager can approve a stage' using errcode = '42501';
  end if;

  if new.workflow_type <> 'NONE' then
    if new.parent_task_id is not null or new.stage_kind is not null then
      raise exception 'A workflow item must be a top-level task' using errcode = '23514';
    end if;
    if exists (select 1 from public.workspaces w where w.id = new.workspace_id and w.is_personal) then
      raise exception 'Workflow items cannot be created in a personal workspace' using errcode = '23514';
    end if;
  end if;

  if new.parent_task_id is not null
     and (tg_op = 'INSERT'
          or new.parent_task_id is distinct from old.parent_task_id
          or new.stage_kind is distinct from old.stage_kind) then
    select t.workflow_type, t.stage_kind into v_parent from public.tasks t where t.id = new.parent_task_id;
    if v_parent.stage_kind is not null then
      raise exception 'A workflow stage cannot have subtasks' using errcode = '23514';
    end if;
    if new.stage_kind is not null and v_parent.workflow_type = 'NONE' then
      raise exception 'A stage must belong to a workflow item' using errcode = '23514';
    end if;
  elsif new.stage_kind is not null and new.parent_task_id is null then
    raise exception 'A stage must belong to a workflow item' using errcode = '23514';
  end if;

  if tg_op = 'UPDATE' and old.workflow_type <> 'NONE' and new.workflow_type = 'NONE'
     and exists (select 1 from public.tasks c where c.parent_task_id = old.id and c.stage_kind is not null) then
    raise exception 'Remove the stages before turning off the workflow' using errcode = '23514';
  end if;

  -- A workflow item completes only after every stage is completed or cancelled.
  if new.workflow_type <> 'NONE'
     and new.status = 'COMPLETED'
     and (tg_op = 'INSERT' or old.status is distinct from 'COMPLETED')
     and exists (
       select 1 from public.tasks c
       where c.parent_task_id = new.id and c.stage_kind is not null
         and c.status not in ('COMPLETED', 'CANCELLED')
     ) then
    raise exception 'Complete or cancel every stage before completing this item' using errcode = '23514';
  end if;

  return new;
end;
$$;
revoke all on function private.validate_task_workflow() from public, anon, authenticated;

-- Runs after validate_task (alphabetical), so new.workspace_id is already set.
create trigger validate_task_workflow
  before insert or update on public.tasks
  for each row execute function private.validate_task_workflow();

-- -----------------------------------------------------------------------------
-- Status history
-- -----------------------------------------------------------------------------
create table public.task_status_history (
  id          bigint generated always as identity primary key,
  task_id     uuid not null references public.tasks (id) on delete cascade,
  from_status public.task_status,
  to_status   public.task_status not null,
  changed_by  uuid references public.profiles (id) on delete set null,
  changed_at  timestamptz not null default now(),
  backfilled  boolean not null default false
);
create index task_status_history_task_idx on public.task_status_history (task_id, changed_at);
create index task_status_history_changed_at_idx on public.task_status_history (changed_at);

alter table public.task_status_history enable row level security;
grant select on public.task_status_history to authenticated;   -- no client writes
create policy "task_status_history: readable with the task"
  on public.task_status_history for select to authenticated
  using (exists (select 1 from public.tasks t where t.id = task_id));

create or replace function private.record_task_status()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.task_status_history (task_id, from_status, to_status, changed_by, changed_at)
    values (new.id, null, new.status, (select auth.uid()), coalesce(new.created_at, now()));
  elsif new.status is distinct from old.status then
    insert into public.task_status_history (task_id, from_status, to_status, changed_by)
    values (new.id, old.status, new.status, (select auth.uid()));
  end if;
  return null;
end;
$$;
revoke all on function private.record_task_status() from public, anon, authenticated;

create trigger record_task_status
  after insert or update of status on public.tasks
  for each row execute function private.record_task_status();

-- Backfill (best effort): a creation row per existing task, then every logged
-- status change. Tasks whose changes were never logged get only the creation
-- row with their current status.
insert into public.task_status_history (task_id, from_status, to_status, changed_by, changed_at, backfilled)
select t.id, null,
       coalesce(
         (select (l.old_value ->> 'status')::public.task_status
          from public.activity_logs l
          where l.task_id = t.id and l.action = 'STATUS_CHANGED' and l.old_value ? 'status'
          order by l.created_at, l.id limit 1),
         t.status),
       t.created_by, t.created_at, true
from public.tasks t;

insert into public.task_status_history (task_id, from_status, to_status, changed_by, changed_at, backfilled)
select l.task_id, (l.old_value ->> 'status')::public.task_status, (l.new_value ->> 'status')::public.task_status,
       l.user_id, l.created_at, true
from public.activity_logs l
join public.tasks t on t.id = l.task_id
where l.action = 'STATUS_CHANGED' and l.old_value ? 'status' and l.new_value ? 'status';

-- Status intervals (ended_at NULL = current status). security_invoker: the
-- caller's RLS on task_status_history applies.
create view public.task_status_segments
with (security_invoker = true) as
select h.task_id,
       h.to_status as status,
       h.changed_at as started_at,
       lead(h.changed_at) over (partition by h.task_id order by h.changed_at, h.id) as ended_at,
       h.from_status,
       h.changed_by
from public.task_status_history h;
grant select on public.task_status_segments to authenticated;

-- -----------------------------------------------------------------------------
-- create_workflow_task: create_task (unchanged) + the workflow columns
-- -----------------------------------------------------------------------------
create or replace function public.create_workflow_task(
  p_project_id uuid,
  p_title text,
  p_assignee_ids uuid[],
  p_workflow_type public.workflow_type default 'NONE',
  p_stage_kind public.workflow_stage_kind default null,
  p_department_id uuid default null,
  p_primary_assignee_id uuid default null,
  p_parent_task_id uuid default null,
  p_description text default null,
  p_priority public.priority_level default 'MEDIUM',
  p_due_date date default null
)
returns uuid
language plpgsql security invoker set search_path = ''
as $$
declare
  v_task uuid;
begin
  if private.current_user_role() = 'SUPER_ADMIN' then
    raise exception 'Super Admin is read-only' using errcode = '42501';
  end if;
  v_task := public.create_task(
    p_project_id => p_project_id, p_title => p_title, p_assignee_ids => p_assignee_ids,
    p_primary_assignee_id => p_primary_assignee_id, p_parent_task_id => p_parent_task_id,
    p_description => p_description, p_priority => p_priority, p_due_date => p_due_date);
  if p_workflow_type <> 'NONE' or p_stage_kind is not null or p_department_id is not null then
    update public.tasks
    set workflow_type = p_workflow_type, stage_kind = p_stage_kind, department_id = p_department_id
    where id = v_task;
    if not found then
      raise exception 'You don''t have permission to set up this workflow' using errcode = '42501';
    end if;
  end if;
  return v_task;
end;
$$;
revoke all on function public.create_workflow_task(uuid, text, uuid[], public.workflow_type, public.workflow_stage_kind, uuid, uuid, uuid, text, public.priority_level, date) from public, anon;
grant execute on function public.create_workflow_task(uuid, text, uuid[], public.workflow_type, public.workflow_stage_kind, uuid, uuid, uuid, text, public.priority_level, date) to authenticated;
