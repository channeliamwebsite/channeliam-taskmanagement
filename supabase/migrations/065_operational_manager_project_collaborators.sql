-- =============================================================================
-- 065: Operational Managers manage project collaborators; Super Admin becomes
-- strictly read-only for task collaboration (TaskManagement 2.0).
--
-- Why a migration: these are changes to existing production permissions
-- (030 and 002), so they are their own small, separately reversible
-- migration rather than part of 062-064.
--
-- 1. project_collaborators (030). Grant and revoke move from the Super Admin
--    to the Operational Manager:
--      * grant (INSERT) / revoke (DELETE): an active Operational Manager, for
--        projects of a department (non-personal) workspace only
--        (private.is_operational_manager_in_department, 047). granted_by must
--        be the caller, and nobody grants themselves access.
--      * the Super Admin can no longer grant or revoke (read-only), and
--        Admins and Individuals still cannot.
--      * read (SELECT): unchanged for the person, the Super Admin and
--        workspace Admins; additionally the Operational Manager for the same
--        projects, so the Access tab can list and revoke grants.
--    The policies are renamed to match. Every 030 trigger still applies --
--    only active employees, never members of the project's workspace, no
--    revoking while open assignments remain, every change audited.
--
-- 2. Task collaboration writes (002). 046 made the Super Admin
--    monitoring-only for tasks, but private.accessible_task_ids() includes
--    every task for the Super Admin (025, company-wide read), so the 002
--    write policies that rely on it still let a Super Admin comment on,
--    attach files to and log time on any task. Each of those policies gets
--    "not private.is_company_admin()"; every other branch is unchanged, so no
--    other role loses anything:
--      task_comments    insert / update / delete-own
--      task_attachments insert / delete-own
--      time_entries     insert / update / delete-own
--
-- Unchanged on purpose: every read path; HR (leave, holidays, employee
-- profiles, attendance) where the Super Admin is the HR authority; company
-- administration (workspaces, members, employees, meetings, client reports);
-- notifications (personal mark-read).
-- Rollback: supabase/rollbacks/065_operational_manager_project_collaborators.down.sql
-- =============================================================================

-- 1. project_collaborators --------------------------------------------------
drop policy if exists "project_collaborators: read" on public.project_collaborators;
create policy "project_collaborators: read"
  on public.project_collaborators for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.is_company_admin())
    or exists (
      select 1 from public.projects pr
      where pr.id = project_id
        and (private.has_workspace_role(pr.workspace_id, array['ADMIN']::public.user_role[])
             or private.is_operational_manager_in_department(pr.workspace_id))
    )
  );

drop policy if exists "project_collaborators: super admins grant" on public.project_collaborators;
drop policy if exists "project_collaborators: operational managers grant" on public.project_collaborators;
create policy "project_collaborators: operational managers grant"
  on public.project_collaborators for insert to authenticated
  with check (
    granted_by = (select auth.uid())
    and user_id <> (select auth.uid())
    and exists (select 1 from public.projects pr
                where pr.id = project_id and private.is_operational_manager_in_department(pr.workspace_id))
  );

drop policy if exists "project_collaborators: super admins revoke" on public.project_collaborators;
drop policy if exists "project_collaborators: operational managers revoke" on public.project_collaborators;
create policy "project_collaborators: operational managers revoke"
  on public.project_collaborators for delete to authenticated
  using (
    exists (select 1 from public.projects pr
            where pr.id = project_id and private.is_operational_manager_in_department(pr.workspace_id))
  );

-- 2. Task collaboration writes: the 002 policies, plus the Super Admin exclusion
drop policy if exists "task_comments: comment on accessible tasks" on public.task_comments;
create policy "task_comments: comment on accessible tasks"
  on public.task_comments for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and not (select private.is_company_admin())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "task_comments: authors can edit" on public.task_comments;
create policy "task_comments: authors can edit"
  on public.task_comments for update to authenticated
  using (user_id = (select auth.uid()) and not (select private.is_company_admin())
         and task_id in (select private.accessible_task_ids()))
  with check (user_id = (select auth.uid()) and not (select private.is_company_admin()));

drop policy if exists "task_comments: authors and task managers can delete" on public.task_comments;
create policy "task_comments: authors and task managers can delete"
  on public.task_comments for delete to authenticated
  using (
    (user_id = (select auth.uid()) and not (select private.is_company_admin())
     and task_id in (select private.accessible_task_ids()))
    or private.can_manage_task(task_id)
  );

drop policy if exists "task_attachments: upload on accessible tasks" on public.task_attachments;
create policy "task_attachments: upload on accessible tasks"
  on public.task_attachments for insert to authenticated
  with check (
    uploaded_by = (select auth.uid())
    and not (select private.is_company_admin())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "task_attachments: uploaders and task managers can delete" on public.task_attachments;
create policy "task_attachments: uploaders and task managers can delete"
  on public.task_attachments for delete to authenticated
  using (
    (uploaded_by = (select auth.uid()) and not (select private.is_company_admin())
     and task_id in (select private.accessible_task_ids()))
    or private.can_manage_task(task_id)
  );

drop policy if exists "time_entries: log time on accessible tasks" on public.time_entries;
create policy "time_entries: log time on accessible tasks"
  on public.time_entries for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and not (select private.is_company_admin())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "time_entries: owners can update" on public.time_entries;
create policy "time_entries: owners can update"
  on public.time_entries for update to authenticated
  using (user_id = (select auth.uid()) and not (select private.is_company_admin()))
  with check (user_id = (select auth.uid()) and not (select private.is_company_admin()));

drop policy if exists "time_entries: owners can delete" on public.time_entries;
create policy "time_entries: owners can delete"
  on public.time_entries for delete to authenticated
  using (user_id = (select auth.uid()) and not (select private.is_company_admin()));
