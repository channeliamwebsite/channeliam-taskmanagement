-- =============================================================================
-- 067: workflow stage owners can complete their own stage
--
-- Decision 2026-12-17 (user): an employee assigned to a production stage
-- (writing, creative, review, other) may mark THAT stage Completed, directly
-- or after submitting it for review. This reverses the 2026-12-08 rule in 063
-- that only an Admin or Operational Manager managing the item could complete a
-- production stage.
--
-- Changes (two function bodies; no table, policy, grant or trigger changes):
--   1. private.validate_task_workflow (063): a production stage may become
--      COMPLETED when the caller is
--        - an assignee of that stage (its owner), or
--        - an Admin / Operational Manager who manages the parent item (as before);
--      never a Super Admin (read-only). Everyone else is refused as before.
--      All other checks in the function are reproduced unchanged.
--   2. private.auto_handover_after_stage (064): when the owner completes the
--      last open production stage, the publishing handover now runs as it does
--      for a manager. Handover only carries out the plan the item's manager set
--      (destinations, publishers, schedule); the owner chooses nothing.
--
-- Unchanged: who can UPDATE a stage at all (RLS 002/045: assignees may change
-- status/progress only; no one else's stage), publishing stages (complete only
-- through mark_publication_published after published_at is set, 064), item
-- completion (every stage closed + every required publication verified),
-- publication verification (not by the publisher), ordinary tasks and
-- subtasks, Super Admin read-only, HR and attendance.
-- Rollback: supabase/rollbacks/067_stage_owner_completion.down.sql
-- =============================================================================

-- 1. Stage completion guard ----------------------------------------------------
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

  -- Stage completion (067): the stage's own assignee, or an Admin / Operational
  -- Manager who manages the work item. Never a Super Admin. Publishing stages
  -- complete through mark_publication_published (064); trusted server paths
  -- (no user) are not affected.
  if new.stage_kind is not null and new.stage_kind <> 'PUBLISHING'
     and new.status = 'COMPLETED'
     and (tg_op = 'INSERT' or old.status is distinct from 'COMPLETED')
     and (select auth.uid()) is not null
     and (
       coalesce(private.current_user_role()::text, '') = 'SUPER_ADMIN'
       or not (
         (tg_op = 'UPDATE' and exists (
            select 1 from public.task_assignees ta
            where ta.task_id = new.id and ta.user_id = (select auth.uid())))
         or (coalesce(private.current_user_role()::text, '') in ('ADMIN', 'OPERATIONAL_MANAGER')
             and (private.can_assign_task(new.parent_task_id) or private.can_edit_or_delete_own_task(new.parent_task_id)))
       )
     ) then
    raise exception 'Only the stage''s owner or the item''s Admin or Operational Manager can complete a stage' using errcode = '42501';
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

-- 2. Automatic handover after the last production stage --------------------------
create or replace function private.auto_handover_after_stage()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.stage_kind is not null and new.stage_kind <> 'PUBLISHING'
     and new.parent_task_id is not null
     and new.status = 'COMPLETED' and old.status is distinct from 'COMPLETED'
     and ((select auth.uid()) is null
          or private.can_assign_task(new.parent_task_id)
          or private.can_edit_or_delete_own_task(new.parent_task_id)
          -- 067: the stage's owner completed it (the guard above allowed it)
          or exists (select 1 from public.task_assignees ta
                     where ta.task_id = new.id and ta.user_id = (select auth.uid()))) then
    perform private.handover_work_item(new.parent_task_id, false);
  end if;
  return null;
end;
$$;
revoke all on function private.auto_handover_after_stage() from public, anon, authenticated;
