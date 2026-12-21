-- =============================================================================
-- 073: temporary verification attachments + work item delete guard
-- =============================================================================
-- Reuses public.task_attachments (001) -- no second attachment system:
--   * new columns: kind (FILE | IMAGE | LINK), storage_path, description,
--     submission_id, expires_at, expired_at. Existing rows stay kind FILE.
--   * images live in the PRIVATE bucket verification-attachments
--     (10 MB, JPEG/PNG/WebP), path "<task id>/<uuid>.<ext>". Storage RLS
--     follows task access (private.accessible_task_ids, 030/047).
--   * rows are written only through public.add_verification_attachments,
--     which checks the caller's task access, that they own the uploaded
--     object, its MIME type and size, and that links are https.
--   * expiry (default 12 h) is cleaned hourly by /api/cron/verification-cleanup
--     (service role) using the two service-role-only helpers below; rows are
--     kept and marked expired so verification history survives.
-- Work items (root tasks with workflow_type <> NONE) can no longer be deleted
-- once they carry history; the app offers Cancel (archive) instead.
-- Rollback: supabase/rollbacks/073_verification_attachments.down.sql
-- =============================================================================

alter table public.task_attachments
  add column kind text not null default 'FILE' check (kind in ('FILE', 'IMAGE', 'LINK')),
  add column storage_path text unique,
  add column description text check (description is null or char_length(description) <= 500),
  add column submission_id uuid,
  add column expires_at timestamptz,
  add column expired_at timestamptz;

alter table public.task_attachments
  add constraint task_attachments_image_shape check (kind <> 'IMAGE' or (storage_path is not null and expires_at is not null)),
  add constraint task_attachments_link_https check (kind <> 'LINK' or file_url ~* '^https://[^[:space:]]+$');

create index task_attachments_expiry_idx on public.task_attachments (expires_at)
  where expired_at is null and storage_path is not null;
create index task_attachments_submission_idx on public.task_attachments (task_id, submission_id)
  where submission_id is not null;

-- Clients may still insert generic file rows (001 columns only); the new
-- columns are written only by the RPC below.
revoke insert on public.task_attachments from authenticated;
grant insert (task_id, uploaded_by, file_name, file_url, file_type, file_size) on public.task_attachments to authenticated;

-- -----------------------------------------------------------------------------
-- Private bucket + storage policies
-- -----------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('verification-attachments', 'verification-attachments', false, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "verification-attachments: read with the task" on storage.objects;
create policy "verification-attachments: read with the task"
  on storage.objects for select to authenticated
  using (bucket_id = 'verification-attachments'
         and (storage.foldername(name))[1] in (select t::text from private.accessible_task_ids() t));

drop policy if exists "verification-attachments: upload to own tasks" on storage.objects;
create policy "verification-attachments: upload to own tasks"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'verification-attachments'
              and (select private.current_user_role()) is distinct from 'SUPER_ADMIN'
              and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$'
              and (storage.foldername(name))[1] in (select t::text from private.accessible_task_ids() t));

-- The uploader may remove an object only while no attachment row uses it
-- (removing an image before submitting, or undoing a failed submission).
drop policy if exists "verification-attachments: uploader removes unused" on storage.objects;
create policy "verification-attachments: uploader removes unused"
  on storage.objects for delete to authenticated
  using (bucket_id = 'verification-attachments'
         and owner_id = (select auth.uid())::text
         and not exists (select 1 from public.task_attachments a where a.storage_path = name));

-- -----------------------------------------------------------------------------
-- Submit: validate and record images and links for one verification submission
-- p_items: [{"kind":"IMAGE","path":"<task>/<uuid>.png","name":"a.png","description":"..."},
--           {"kind":"LINK","url":"https://...","name":"Title","description":"..."}]
-- -----------------------------------------------------------------------------
create or replace function public.add_verification_attachments(
  p_task uuid, p_submission uuid, p_items jsonb, p_retention_hours integer default 12)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_role text := private.current_user_role();
  v_item jsonb;
  v_kind text;
  v_path text;
  v_url text;
  v_name text;
  v_desc text;
  v_obj record;
  v_expires timestamptz;
  v_count integer := 0;
begin
  if v_uid is null or v_role is null or v_role = 'SUPER_ADMIN' then
    raise exception 'Not permitted' using errcode = '42501';
  end if;
  if p_task is null or p_task not in (select private.accessible_task_ids()) then
    raise exception 'Not permitted' using errcode = '42501';
  end if;
  -- Uploader identity: an assignee of the task, or a coordinator.
  if not exists (select 1 from public.task_assignees where task_id = p_task and user_id = v_uid)
     and v_role not in ('ADMIN', 'OPERATIONAL_MANAGER') then
    raise exception 'Only the people working on this task can attach files' using errcode = '42501';
  end if;
  if p_submission is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 20 then
    raise exception 'Attach between 1 and 20 items' using errcode = '22023';
  end if;
  if p_retention_hours is null or p_retention_hours not between 1 and 168 then
    raise exception 'Retention must be between 1 and 168 hours' using errcode = '22023';
  end if;
  v_expires := now() + make_interval(hours => p_retention_hours);

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_kind := v_item ->> 'kind';
    v_name := nullif(btrim(coalesce(v_item ->> 'name', '')), '');
    v_desc := nullif(btrim(coalesce(v_item ->> 'description', '')), '');
    if v_desc is not null and char_length(v_desc) > 500 then
      raise exception 'Descriptions are limited to 500 characters' using errcode = '22023';
    end if;

    if v_kind = 'IMAGE' then
      v_path := v_item ->> 'path';
      if v_path is null or split_part(v_path, '/', 1) <> p_task::text
         or v_path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$' then
        raise exception 'Invalid image path' using errcode = '22023';
      end if;
      select o.metadata ->> 'mimetype' as mime, (o.metadata ->> 'size')::bigint as size into v_obj
      from storage.objects o
      where o.bucket_id = 'verification-attachments' and o.name = v_path and o.owner_id = v_uid::text;
      if not found then
        raise exception 'Uploaded image not found' using errcode = '22023';
      end if;
      if v_obj.mime not in ('image/jpeg', 'image/png', 'image/webp') or v_obj.size is null or v_obj.size > 10485760 then
        raise exception 'Images must be JPG, PNG or WebP and at most 10 MB' using errcode = '22023';
      end if;
      insert into public.task_attachments (task_id, uploaded_by, file_name, file_url, file_type, file_size,
                                           kind, storage_path, description, submission_id, expires_at)
      values (p_task, v_uid, left(coalesce(v_name, 'image'), 200), v_path, v_obj.mime, v_obj.size,
              'IMAGE', v_path, v_desc, p_submission, v_expires);
    elsif v_kind = 'LINK' then
      v_url := btrim(coalesce(v_item ->> 'url', ''));
      if char_length(v_url) > 2000 or v_url !~* '^https://[^[:space:]]+$' then
        raise exception 'Links must be valid https:// URLs' using errcode = '22023';
      end if;
      insert into public.task_attachments (task_id, uploaded_by, file_name, file_url, kind, description, submission_id)
      values (p_task, v_uid, left(coalesce(v_name, v_url), 200), v_url, 'LINK', v_desc, p_submission);
    else
      raise exception 'Unknown attachment kind' using errcode = '22023';
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.add_verification_attachments(uuid, uuid, jsonb, integer) from public, anon;
grant execute on function public.add_verification_attachments(uuid, uuid, jsonb, integer) to authenticated;

-- -----------------------------------------------------------------------------
-- Cleanup helpers (service role only; called by the hourly cron route)
-- Candidates: expired rows not yet cleaned, plus orphaned objects (task
-- deleted, or uploaded but never submitted) older than the retention window.
-- An object referenced by a live (unexpired) row is never returned.
-- -----------------------------------------------------------------------------
create or replace function public.verification_cleanup_candidates(p_orphan_hours integer default 12, p_limit integer default 500)
returns table (attachment_id uuid, storage_path text)
language sql
stable
security definer
set search_path = ''
as $$
  (select a.id, a.storage_path
   from public.task_attachments a
   where a.storage_path is not null and a.expired_at is null and a.expires_at <= now()
   order by a.expires_at
   limit greatest(1, least(p_limit, 1000)))
  union all
  (select null::uuid, o.name
   from storage.objects o
   where o.bucket_id = 'verification-attachments'
     and o.created_at <= now() - make_interval(hours => greatest(p_orphan_hours, 1))
     and not exists (select 1 from public.task_attachments a where a.storage_path = o.name)
   order by o.created_at
   limit greatest(1, least(p_limit, 1000)));
$$;

create or replace function public.mark_verification_attachments_expired(p_ids uuid[])
returns integer
language sql
security definer
set search_path = ''
as $$
  with done as (
    update public.task_attachments set expired_at = now()
    where id = any(p_ids) and expired_at is null and expires_at <= now()
    returning 1)
  select count(*)::integer from done;
$$;

revoke all on function public.verification_cleanup_candidates(integer, integer) from public, anon, authenticated;
revoke all on function public.mark_verification_attachments_expired(uuid[]) from public, anon, authenticated;
grant execute on function public.verification_cleanup_candidates(integer, integer) to service_role;
grant execute on function public.mark_verification_attachments_expired(uuid[]) to service_role;

-- -----------------------------------------------------------------------------
-- Work item delete guard: a root workflow item with history (any stage moved
-- past TODO, a status change, a publication published, comments or
-- attachments) cannot be deleted directly; cancel it instead. Cascaded
-- deletes (e.g. a workspace removed by 056 rules) are not blocked here.
-- -----------------------------------------------------------------------------
create or replace function private.guard_work_item_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.workflow_type = 'NONE' or old.parent_task_id is not null or pg_trigger_depth() > 1 then
    return old;
  end if;
  if exists (select 1 from public.tasks c where c.parent_task_id = old.id and c.status <> 'TODO')
     or exists (select 1 from public.task_status_history h
                where h.from_status is not null
                  and (h.task_id = old.id or h.task_id in (select c.id from public.tasks c where c.parent_task_id = old.id)))
     or exists (select 1 from public.task_publications p where p.work_item_id = old.id and p.published_at is not null)
     or exists (select 1 from public.task_comments m
                where m.task_id = old.id or m.task_id in (select c.id from public.tasks c where c.parent_task_id = old.id))
     or exists (select 1 from public.task_attachments a
                where a.task_id = old.id or a.task_id in (select c.id from public.tasks c where c.parent_task_id = old.id)) then
    raise exception 'This workflow item has work history and cannot be deleted. Cancel it instead.' using errcode = 'P0001';
  end if;
  return old;
end;
$$;
revoke all on function private.guard_work_item_delete() from public, anon, authenticated;

drop trigger if exists guard_work_item_delete on public.tasks;
create trigger guard_work_item_delete
  before delete on public.tasks
  for each row execute function private.guard_work_item_delete();
