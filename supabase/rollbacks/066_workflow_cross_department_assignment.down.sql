-- Rollback for 066_workflow_cross_department_assignment.sql
-- Restores create_workflow_task (063) and the collaborator revocation guard
-- (030) exactly, and drops the 066 trigger and functions.
-- Project access granted while 066 was live is NOT removed: those are real
-- grants (audited as COLLABORATOR_ADDED) that open assignments may depend on.
-- An Operational Manager can revoke them on the project's Access tab once the
-- person has no open assignments there.

begin;
drop trigger if exists grant_publisher_project_access on public.task_publications;
drop function if exists private.grant_publisher_project_access();
drop function if exists public.list_workflow_assignable_employees();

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

create or replace function private.protect_collaborator_assignments()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Removing the project or the person: nothing left to protect.
  if not exists (select 1 from public.projects where id = old.project_id)
     or not exists (select 1 from public.profiles where id = old.user_id) then
    return old;
  end if;
  if exists (
    select 1 from public.task_assignees ta
    join public.tasks t on t.id = ta.task_id
    where ta.user_id = old.user_id and t.project_id = old.project_id
      and t.status not in ('COMPLETED', 'CANCELLED')
  ) then
    raise exception 'This person still has open assignments in the project. Reassign or finish them first.' using errcode = '55000';
  end if;
  return old;
end;
$$;


drop function if exists private.grant_workflow_project_access(uuid, uuid);
commit;
