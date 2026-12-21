-- Rollback 073. Run the cleanup cron (or empty the bucket in the dashboard)
-- FIRST: Supabase does not let SQL delete storage files, and the bucket can be
-- dropped only when empty. Verification rows (kind IMAGE/LINK) are removed;
-- generic FILE rows are kept.
drop trigger if exists guard_work_item_delete on public.tasks;
drop function if exists private.guard_work_item_delete();
drop function if exists public.mark_verification_attachments_expired(uuid[]);
drop function if exists public.verification_cleanup_candidates(integer, integer);
drop function if exists public.add_verification_attachments(uuid, uuid, jsonb, integer);

drop policy if exists "verification-attachments: read with the task" on storage.objects;
drop policy if exists "verification-attachments: upload to own tasks" on storage.objects;
drop policy if exists "verification-attachments: uploader removes unused" on storage.objects;
delete from storage.buckets where id = 'verification-attachments'
  and not exists (select 1 from storage.objects where bucket_id = 'verification-attachments');

delete from public.task_attachments where kind in ('IMAGE', 'LINK');
revoke insert on public.task_attachments from authenticated;
grant insert on public.task_attachments to authenticated;

drop index if exists public.task_attachments_submission_idx;
drop index if exists public.task_attachments_expiry_idx;
alter table public.task_attachments
  drop constraint if exists task_attachments_link_https,
  drop constraint if exists task_attachments_image_shape,
  drop column if exists expired_at,
  drop column if exists expires_at,
  drop column if exists submission_id,
  drop column if exists description,
  drop column if exists storage_path,
  drop column if exists kind;
