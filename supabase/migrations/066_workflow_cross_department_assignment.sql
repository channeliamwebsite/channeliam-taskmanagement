-- =============================================================================
-- 066: cross-department workflow assignment through project access
--
-- Problem: an Admin or Operational Manager could not make an employee from
-- another department a workflow stage owner, coordinator or publisher. The
-- assignee check (003/030, private.validate_task_assignee) accepts only
-- members of the task's workspace or collaborators on its project, and only
-- an Operational Manager could grant project access (065), one person at a
-- time, from the project page. A cross-department publisher was accepted on
-- the plan but its publishing task was silently skipped at handover.
--
-- Fix (additive; no policy is widened, no helper used elsewhere changes):
--   1. private.grant_workflow_project_access(project, person): when the
--      caller is an active Admin or Operational Manager who may create tasks
--      in that project (private.can_create_task_in_project: Admin with Admin
--      rights in the project's workspace, Operational Manager anywhere), and
--      the person is an active employee (not a Super Admin) who is not a
--      member of the project's department workspace, the person is added to
--      project_collaborators for THAT project only. Never a workspace
--      membership. Idempotent (ON CONFLICT DO NOTHING keeps any existing
--      grant as it is, including who granted it). Every new grant is audited
--      by the existing 030 trigger (COLLABORATOR_ADDED, actor = the caller).
--      In every other case it does nothing, so the existing checks decide
--      exactly as before.
--   2. public.create_workflow_task calls it for each assignee, ONLY for
--      workflow rows (a workflow item's coordinator, or a stage owner).
--      Ordinary tasks (workflow_type NONE, no stage kind) never grant.
--   3. task_publications: after a publisher is set or changed, the same
--      helper runs for the work item's project, so the publishing task can be
--      created at handover.
--   4. Revocation (030 private.protect_collaborator_assignments) is also
--      refused while the person is the publisher of a publication that is not
--      yet published, on an item that is still open. Grants are never removed
--      automatically, so access that existed independently is never touched.
--   5. public.list_workflow_assignable_employees(): active employees (no
--      Super Admins) with id, full name and department only, for an active
--      Admin or Operational Manager; refused for everyone else. Admins cannot
--      read other departments' profiles (RLS), and this does not change that.
--
-- Unchanged: Super Admin stays read-only (create_workflow_task refuses it;
-- the helper never grants for it); Individuals cannot create workflow items;
-- normal task creation and assignment; every RLS policy; HR and attendance.
-- Rollback: supabase/rollbacks/066_workflow_cross_department_assignment.down.sql
-- =============================================================================

-- 1. Project access for a workflow assignee ---------------------------------
create or replace function private.grant_workflow_project_access(p_project_id uuid, p_user_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_ws uuid;
  v_personal boolean;
begin
  -- Trusted server paths (no user, e.g. handover) never grant.
  if v_uid is null or p_project_id is null or p_user_id is null then
    return;
  end if;
  if coalesce(private.current_user_role()::text, '') not in ('ADMIN', 'OPERATIONAL_MANAGER')
     or not exists (select 1 from public.profiles p where p.id = v_uid and p.is_active) then
    return;
  end if;
  if not private.can_create_task_in_project(p_project_id) then
    return;
  end if;
  select pr.workspace_id, w.is_personal into v_ws, v_personal
  from public.projects pr join public.workspaces w on w.id = pr.workspace_id
  where pr.id = p_project_id;
  if v_ws is null or v_personal then
    return;
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_user_id and p.is_active and p.role <> 'SUPER_ADMIN') then
    return;
  end if;
  -- Members need no grant.
  if exists (select 1 from public.workspace_members wm where wm.workspace_id = v_ws and wm.user_id = p_user_id) then
    return;
  end if;
  insert into public.project_collaborators (project_id, user_id, granted_by)
  values (p_project_id, p_user_id, v_uid)
  on conflict (project_id, user_id) do nothing;
end;
$$;
revoke all on function private.grant_workflow_project_access(uuid, uuid) from public, anon;
-- create_workflow_task runs as the caller (security invoker) and calls this.
grant execute on function private.grant_workflow_project_access(uuid, uuid) to authenticated;

-- 2. create_workflow_task (063), unchanged except the grant before create_task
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
  -- 066: workflow coordinators and stage owners from another department get
  -- access to this project only (ordinary tasks never grant).
  if p_workflow_type <> 'NONE' or p_stage_kind is not null then
    perform private.grant_workflow_project_access(p_project_id, u)
    from unnest(p_assignee_ids) u
    where u is not null;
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

-- 3. Publishers --------------------------------------------------------------
-- Runs after guard_task_publication (064) has accepted the row, so only an
-- item manager can have set or changed the publisher.
create or replace function private.grant_publisher_project_access()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    perform private.grant_workflow_project_access(
      (select t.project_id from public.tasks t where t.id = new.work_item_id), new.assignee_id);
  end if;
  return null;
end;
$$;
revoke all on function private.grant_publisher_project_access() from public, anon, authenticated;

drop trigger if exists grant_publisher_project_access on public.task_publications;
create trigger grant_publisher_project_access
  after insert or update of assignee_id on public.task_publications
  for each row execute function private.grant_publisher_project_access();

-- 4. Revocation guard (030), plus planned publishers -------------------------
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
  ) or exists (
    -- 066: still the planned publisher of an open item (task not created yet)
    select 1 from public.task_publications tp
    join public.tasks wi on wi.id = tp.work_item_id
    where tp.assignee_id = old.user_id and wi.project_id = old.project_id
      and tp.published_at is null
      and wi.status not in ('COMPLETED', 'CANCELLED')
  ) then
    raise exception 'This person still has open assignments in the project. Reassign or finish them first.' using errcode = '55000';
  end if;
  return old;
end;
$$;

-- 5. Restricted employee lookup ----------------------------------------------
create or replace function public.list_workflow_assignable_employees()
returns table (id uuid, full_name text, department_id uuid)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if coalesce(private.current_user_role()::text, '') not in ('ADMIN', 'OPERATIONAL_MANAGER')
     or not exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.is_active) then
    raise exception 'Only an Admin or an Operational Manager can list employees for a workflow' using errcode = '42501';
  end if;
  return query
    select p.id, p.full_name, p.department_id
    from public.profiles p
    where p.is_active and p.role <> 'SUPER_ADMIN'
    order by p.full_name nulls last, p.id;
end;
$$;
revoke all on function public.list_workflow_assignable_employees() from public, anon;
grant execute on function public.list_workflow_assignable_employees() to authenticated;
