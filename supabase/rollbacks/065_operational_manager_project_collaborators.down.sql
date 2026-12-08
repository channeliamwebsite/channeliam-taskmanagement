-- Rollback 065: restores exactly the 030 project_collaborators policies (Super
-- Admin grants and revokes; Super Admins, workspace Admins and the person
-- read) and the 002 task_comments / task_attachments / time_entries write
-- policies. Data is kept -- including any grant an Operational Manager added.
begin;
drop policy if exists "project_collaborators: read" on public.project_collaborators;
create policy "project_collaborators: read"
  on public.project_collaborators for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.is_company_admin())
    or exists (
      select 1 from public.projects pr
      where pr.id = project_id
        and private.has_workspace_role(pr.workspace_id, array['ADMIN']::public.user_role[])
    )
  );

drop policy if exists "project_collaborators: operational managers grant" on public.project_collaborators;
drop policy if exists "project_collaborators: super admins grant" on public.project_collaborators;
create policy "project_collaborators: super admins grant"
  on public.project_collaborators for insert to authenticated
  with check (granted_by = (select auth.uid()) and (select private.is_company_admin()));

drop policy if exists "project_collaborators: operational managers revoke" on public.project_collaborators;
drop policy if exists "project_collaborators: super admins revoke" on public.project_collaborators;
create policy "project_collaborators: super admins revoke"
  on public.project_collaborators for delete to authenticated
  using ((select private.is_company_admin()));

drop policy if exists "task_comments: comment on accessible tasks" on public.task_comments;
create policy "task_comments: comment on accessible tasks"
  on public.task_comments for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "task_comments: authors can edit" on public.task_comments;
create policy "task_comments: authors can edit"
  on public.task_comments for update to authenticated
  using (user_id = (select auth.uid()) and task_id in (select private.accessible_task_ids()))
  with check (user_id = (select auth.uid()));

drop policy if exists "task_comments: authors and task managers can delete" on public.task_comments;
create policy "task_comments: authors and task managers can delete"
  on public.task_comments for delete to authenticated
  using (
    (user_id = (select auth.uid()) and task_id in (select private.accessible_task_ids()))
    or private.can_manage_task(task_id)
  );

drop policy if exists "task_attachments: upload on accessible tasks" on public.task_attachments;
create policy "task_attachments: upload on accessible tasks"
  on public.task_attachments for insert to authenticated
  with check (
    uploaded_by = (select auth.uid())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "task_attachments: uploaders and task managers can delete" on public.task_attachments;
create policy "task_attachments: uploaders and task managers can delete"
  on public.task_attachments for delete to authenticated
  using (
    (uploaded_by = (select auth.uid()) and task_id in (select private.accessible_task_ids()))
    or private.can_manage_task(task_id)
  );

drop policy if exists "time_entries: log time on accessible tasks" on public.time_entries;
create policy "time_entries: log time on accessible tasks"
  on public.time_entries for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and task_id in (select private.accessible_task_ids())
  );

drop policy if exists "time_entries: owners can update" on public.time_entries;
create policy "time_entries: owners can update"
  on public.time_entries for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "time_entries: owners can delete" on public.time_entries;
create policy "time_entries: owners can delete"
  on public.time_entries for delete to authenticated
  using (user_id = (select auth.uid()));

delete from supabase_migrations.schema_migrations where version = '065';
commit;
