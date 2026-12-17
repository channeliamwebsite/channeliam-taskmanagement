-- Rollback for 067_stage_owner_completion.sql: restores the 063 stage guard (only a managing
-- Admin / Operational Manager completes a production stage) and the 064 auto-handover, verbatim.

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
          or private.can_edit_or_delete_own_task(new.parent_task_id)) then
    perform private.handover_work_item(new.parent_task_id, false);
  end if;
  return null;
end;
$$;
revoke all on function private.auto_handover_after_stage() from public, anon, authenticated;
