-- Rollback 074. Run the cleanup cron first if videos were uploaded: the
-- restored 073 bucket allows images only. Approved deliverables (expires_at
-- 'infinity') are given the 12-hour window so the 073 cleanup removes them.
drop trigger if exists time_superseded_submissions on public.tasks;
drop function if exists private.time_superseded_submissions();

update public.task_attachments set expires_at = now() + interval '12 hours'
where expires_at = 'infinity' and expired_at is null;
delete from public.task_attachments where kind = 'VIDEO';
alter table public.task_attachments drop constraint if exists task_attachments_video_shape;
alter table public.task_attachments drop constraint if exists task_attachments_kind_check;
alter table public.task_attachments add constraint task_attachments_kind_check check (kind in ('FILE', 'IMAGE', 'LINK'));

update storage.buckets
set file_size_limit = 10485760, allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
where id = 'verification-attachments';
drop policy if exists "verification-attachments: upload to own tasks" on storage.objects;
create policy "verification-attachments: upload to own tasks"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'verification-attachments'
              and (select private.current_user_role()) is distinct from 'SUPER_ADMIN'
              and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$'
              and (storage.foldername(name))[1] in (select t::text from private.accessible_task_ids() t));

drop policy if exists "verification-attachments: workflow participants read" on storage.objects;
drop policy if exists "task_publications: workflow participants read" on public.task_publications;
drop policy if exists "task_status_history: workflow participants read" on public.task_status_history;
drop policy if exists "task_attachments: workflow participants read" on public.task_attachments;
drop policy if exists "task_comments: workflow participants read" on public.task_comments;
drop policy if exists "task_assignees: workflow participants read" on public.task_assignees;
drop policy if exists "tasks: workflow participants read" on public.tasks;
drop function if exists private.workflow_shared_task_ids();

-- Finally re-run the add_verification_attachments definition from
-- 073_verification_attachments.sql (images only, plain retention).
