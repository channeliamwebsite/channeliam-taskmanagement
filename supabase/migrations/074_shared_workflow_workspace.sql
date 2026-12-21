-- =============================================================================
-- 074 Shared workflow workspace (builds on 073; no new tables or buckets)
--
-- 1. Read access for workflow participants. Everyone assigned to a stage of a
--    work item, or named as publisher of one of its platforms, may READ the
--    whole item: the item, every stage, their assignees, comments, status
--    history, attachments and files, and the publications. This is added as
--    separate SELECT policies over a new private.workflow_shared_task_ids();
--    private.accessible_task_ids() and every INSERT/UPDATE/DELETE policy are
--    unchanged, so participants cannot write to each other's stages.
-- 2. Videos (MP4/WebM/MOV, at most 50 MB) for creative submissions in the
--    existing private verification-attachments bucket. Images stay 10 MB.
-- 3. Deliverable lifetime. A stage submission is kept while it awaits review
--    and permanently once approved; only a sent-back or cancelled submission
--    gets the 12-hour retention clock and is then removed by the existing
--    cleanup. Work-item reference images keep the 12-hour window.
-- No existing rows are changed.
-- =============================================================================

-- 1. ---------------------------------------------------------------------------
create or replace function private.workflow_shared_task_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  with recursive
  items as (
    select s.parent_task_id as id
    from public.task_assignees ta
    join public.tasks s on s.id = ta.task_id
    where ta.user_id = (select auth.uid()) and s.stage_kind is not null and s.parent_task_id is not null
    union
    select tp.work_item_id from public.task_publications tp where tp.assignee_id = (select auth.uid())
  ),
  tree as (
    select w.id
    from items i
    join public.tasks w on w.id = i.id
    where w.parent_task_id is null and w.workflow_type <> 'NONE'
      and w.workspace_id in (select private.my_workspace_ids())
    union
    select t.id from public.tasks t join tree on t.parent_task_id = tree.id
  )
  select id from tree where private.current_user_role() is not null
$$;
revoke all on function private.workflow_shared_task_ids() from public, anon;
grant execute on function private.workflow_shared_task_ids() to authenticated;
comment on function private.workflow_shared_task_ids() is
  'Read-only scope (074): every task of the work items where the caller owns a stage or is a platform publisher. Used only by SELECT policies.';

drop policy if exists "tasks: workflow participants read" on public.tasks;
create policy "tasks: workflow participants read" on public.tasks for select to authenticated
  using (id in (select private.workflow_shared_task_ids()));
drop policy if exists "task_assignees: workflow participants read" on public.task_assignees;
create policy "task_assignees: workflow participants read" on public.task_assignees for select to authenticated
  using (task_id in (select private.workflow_shared_task_ids()));
drop policy if exists "task_comments: workflow participants read" on public.task_comments;
create policy "task_comments: workflow participants read" on public.task_comments for select to authenticated
  using (task_id in (select private.workflow_shared_task_ids()));
drop policy if exists "task_attachments: workflow participants read" on public.task_attachments;
create policy "task_attachments: workflow participants read" on public.task_attachments for select to authenticated
  using (task_id in (select private.workflow_shared_task_ids()));
drop policy if exists "task_status_history: workflow participants read" on public.task_status_history;
create policy "task_status_history: workflow participants read" on public.task_status_history for select to authenticated
  using (task_id in (select private.workflow_shared_task_ids()));
drop policy if exists "task_publications: workflow participants read" on public.task_publications;
create policy "task_publications: workflow participants read" on public.task_publications for select to authenticated
  using (work_item_id in (select private.workflow_shared_task_ids()));
drop policy if exists "verification-attachments: workflow participants read" on storage.objects;
create policy "verification-attachments: workflow participants read" on storage.objects for select to authenticated
  using (bucket_id = 'verification-attachments'
         and (storage.foldername(name))[1] in (select t::text from private.workflow_shared_task_ids() t));

-- 2. ---------------------------------------------------------------------------
update storage.buckets
set file_size_limit = 52428800,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'video/mp4', 'video/webm', 'video/quicktime']
where id = 'verification-attachments';

drop policy if exists "verification-attachments: upload to own tasks" on storage.objects;
create policy "verification-attachments: upload to own tasks"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'verification-attachments'
              and (select private.current_user_role()) is distinct from 'SUPER_ADMIN'
              and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp|mp4|webm|mov)$'
              and (storage.foldername(name))[1] in (select t::text from private.accessible_task_ids() t));

alter table public.task_attachments drop constraint if exists task_attachments_kind_check;
alter table public.task_attachments
  add constraint task_attachments_kind_check check (kind in ('FILE', 'IMAGE', 'LINK', 'VIDEO')),
  add constraint task_attachments_video_shape check (kind <> 'VIDEO' or (storage_path is not null and expires_at is not null));

-- 3. (and 2.) the upload RPC, redefined with the same signature and grants ----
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
  v_is_stage boolean;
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
  -- 074: a stage submission is kept while it waits for review and, once
  -- approved, permanently (the shared deliverable); it gets the retention
  -- clock only when sent back or cancelled (trigger below). Reference
  -- material on the work item keeps the plain retention window.
  select t.stage_kind is not null into v_is_stage from public.tasks t where t.id = p_task;
  v_expires := case when coalesce(v_is_stage, false) then 'infinity'::timestamptz
                    else now() + make_interval(hours => p_retention_hours) end;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_kind := v_item ->> 'kind';
    v_name := nullif(btrim(coalesce(v_item ->> 'name', '')), '');
    v_desc := nullif(btrim(coalesce(v_item ->> 'description', '')), '');
    if v_desc is not null and char_length(v_desc) > 500 then
      raise exception 'Descriptions are limited to 500 characters' using errcode = '22023';
    end if;

    if v_kind in ('IMAGE', 'VIDEO') then
      v_path := v_item ->> 'path';
      if v_path is null or split_part(v_path, '/', 1) <> p_task::text
         or v_path !~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp|mp4|webm|mov)$' then
        raise exception 'Invalid file path' using errcode = '22023';
      end if;
      select o.metadata ->> 'mimetype' as mime, (o.metadata ->> 'size')::bigint as size into v_obj
      from storage.objects o
      where o.bucket_id = 'verification-attachments' and o.name = v_path and o.owner_id = v_uid::text;
      if not found then
        raise exception 'Uploaded file not found' using errcode = '22023';
      end if;
      if v_kind = 'IMAGE' and (v_obj.mime not in ('image/jpeg', 'image/png', 'image/webp') or v_obj.size is null or v_obj.size > 10485760) then
        raise exception 'Images must be JPG, PNG or WebP and at most 10 MB' using errcode = '22023';
      end if;
      if v_kind = 'VIDEO' and (v_obj.mime not in ('video/mp4', 'video/webm', 'video/quicktime') or v_obj.size is null or v_obj.size > 52428800) then
        raise exception 'Videos must be MP4, WebM or MOV and at most 50 MB' using errcode = '22023';
      end if;
      insert into public.task_attachments (task_id, uploaded_by, file_name, file_url, file_type, file_size,
                                           kind, storage_path, description, submission_id, expires_at)
      values (p_task, v_uid, left(coalesce(v_name, lower(v_kind)), 200), v_path, v_obj.mime, v_obj.size,
              v_kind, v_path, v_desc, p_submission, v_expires);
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

create or replace function private.time_superseded_submissions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Sent back (IN_REVIEW -> anything but COMPLETED) or cancelled: the pending
  -- submission is superseded and gets the normal 12-hour retention.
  if (old.status = 'IN_REVIEW' and new.status not in ('IN_REVIEW', 'COMPLETED')) or new.status = 'CANCELLED' then
    update public.task_attachments
    set expires_at = now() + interval '12 hours'
    where task_id = new.id and expires_at = 'infinity' and expired_at is null
      and (new.status = 'CANCELLED' or old.status = 'IN_REVIEW');
  end if;
  return null;
end;
$$;
revoke all on function private.time_superseded_submissions() from public, anon, authenticated;

drop trigger if exists time_superseded_submissions on public.tasks;
create trigger time_superseded_submissions
  after update of status on public.tasks
  for each row
  when (new.stage_kind is not null and old.status is distinct from new.status)
  execute function private.time_superseded_submissions();
