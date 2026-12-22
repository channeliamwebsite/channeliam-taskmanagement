-- =============================================================================
-- 075: remove workflow verification and approval
--        Writing -> Creative -> Posting -> Completed
--
-- Decision 2026-12-21/22 (user): no approval or verification anywhere in the
-- workflow. Writing and Creative hand off when their owner submits (app side;
-- 067 already lets the owner complete their own stage). The workflow is
-- completed when the Posting employee records the last required publication.
-- Admins / Operational Managers can still send Writing or Creative back.
--
-- Changes (no row is deleted or rewritten, no policy or grant is widened):
--   1. private.validate_task_publishing (064): an item may complete once every
--      required publication is PUBLISHED (was: verified by a second person).
--   2. private.complete_published_work_item + trigger on tasks: when a stage of
--      a workflow item closes and nothing is left (every stage closed, every
--      required publication published), the item is completed, attributed to
--      the caller.
--   3. private.notify_task_status (004): no "Review requested" notice for a
--      workflow Writing / Creative stage (their IN_REVIEW is only the recorded
--      submission step of the automatic hand-off). Every other case (BLOCKED,
--      IN_REVIEW of ordinary tasks) is reproduced unchanged.
--   4. private.notify_workflow_handoff + trigger on tasks: in-app notices
--        - writing completed       -> the item's Creative owners
--        - creative completed      -> the item's publishers (unless the
--                                     handover just assigned them a stage)
--        - stage sent back         -> that stage's owner (Writing / Creative,
--                                     IN_REVIEW or COMPLETED -> IN_PROGRESS)
--        - workflow item completed -> every participant
--      Never to the person acting, never to inactive accounts.
--   5. No new verification: revoke execute on public.verify_publication and
--      the column grant update (verified_at) on task_publications from
--      authenticated, and a trigger refuses any change to verified_at by a
--      signed-in user (production also grants table-wide UPDATE, which a
--      column revoke does not cover). The function, the guard, 064's
--      complete_verified_work_item
--      and the verified_at / verified_by columns stay, so every verification
--      already recorded keeps its values and remains readable.
--
-- Kept: task_publications rows (published_at, published_url, published_by,
-- verified_at, verified_by), task_status_history (revisions), attachments and
-- 074 retention, RLS 002/045/074, the 063/067 completion guard, the 064
-- handover, HR, attendance, leave and geofencing.
-- Rollback: supabase/rollbacks/075_remove_workflow_verification.down.sql
-- =============================================================================

-- 1. Item completion needs every required publication published --------------
create or replace function private.validate_task_publishing()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'COMPLETED' and old.status is distinct from 'COMPLETED' then
    if new.stage_kind = 'PUBLISHING' and exists (
      select 1 from public.task_publications p where p.task_id = new.id and p.published_at is null
    ) then
      raise exception 'Record the actual publishing time before completing this publishing task' using errcode = '23514';
    end if;
    if new.workflow_type <> 'NONE' and exists (
      select 1 from public.task_publications p
      where p.work_item_id = new.id and p.is_required and p.published_at is null
    ) then
      raise exception 'Every required publication must be published before this item is completed' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.validate_task_publishing() from public, anon, authenticated;

-- 2. Automatic completion when the last stage closes ---------------------------
-- Only this one transition on the trusted path: status COMPLETED / progress 100
-- on the parent workflow item, when every stage is closed and every required
-- publication is published. The completion triggers (status history,
-- completed_at, activity) run as usual, attributed to the caller.
create or replace function private.complete_published_work_item()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.parent_task_id is not null and new.stage_kind is not null
     and new.status in ('COMPLETED', 'CANCELLED') and old.status not in ('COMPLETED', 'CANCELLED') then
    update public.tasks t set status = 'COMPLETED', progress = 100
    where t.id = new.parent_task_id and t.workflow_type <> 'NONE' and t.status not in ('COMPLETED', 'CANCELLED')
      and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.stage_kind is not null
                      and c.status not in ('COMPLETED', 'CANCELLED'))
      and exists (select 1 from public.task_publications p where p.work_item_id = t.id)
      and not exists (select 1 from public.task_publications p where p.work_item_id = t.id and p.is_required and p.published_at is null);
  end if;
  return null;
end;
$$;
revoke all on function private.complete_published_work_item() from public, anon, authenticated;

create trigger complete_published_work_item
  after update of status on public.tasks
  for each row execute function private.complete_published_work_item();

-- 3. No "Review requested" for an automatic hand-off ---------------------------
create or replace function private.notify_task_status()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_actor_name text;
begin
  if new.status not in ('BLOCKED', 'IN_REVIEW') or new.status is not distinct from old.status then
    return null;
  end if;
  -- 075: a workflow Writing / Creative submission hands off on its own.
  if new.status = 'IN_REVIEW' and new.parent_task_id is not null and new.stage_kind in ('WRITING', 'CREATIVE') then
    return null;
  end if;
  select coalesce(nullif(p.full_name, ''), p.email) into v_actor_name from public.profiles p where p.id = v_actor;
  insert into public.notifications (user_id, type, title, message, task_id, project_id)
  select r.user_id,
         'TASK_STATUS_CHANGED',
         case when new.status = 'BLOCKED' then 'Task blocked' else 'Review requested' end,
         format('%s marked "%s" as %s.', coalesce(v_actor_name, 'Someone'), new.title,
                case when new.status = 'BLOCKED' then 'blocked' else 'ready for review' end),
         new.id,
         new.project_id
  from (
    select new.created_by as user_id
    union
    select ta.assigned_by from public.task_assignees ta where ta.task_id = new.id
  ) r
  join public.profiles p on p.id = r.user_id and p.is_active
  where r.user_id is distinct from v_actor;
  return null;
end;
$$;
revoke all on function private.notify_task_status() from public, anon, authenticated;

-- 4. Hand-off, send-back and completion notices --------------------------------
create or replace function private.notify_workflow_handoff()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_actor_name text;
  v_item public.tasks%rowtype;
begin
  if new.status is not distinct from old.status then
    return null;
  end if;
  select coalesce(nullif(p.full_name, ''), p.email) into v_actor_name from public.profiles p where p.id = v_actor;
  v_actor_name := coalesce(v_actor_name, 'Someone');

  -- Workflow item completed: every participant.
  if new.parent_task_id is null and new.workflow_type <> 'NONE' and new.status = 'COMPLETED' then
    insert into public.notifications (user_id, type, title, message, task_id, project_id)
    select r.user_id, 'TASK_COMPLETED'::public.notification_type, 'Workflow completed',
           format('"%s" is published and completed.', new.title), new.id, new.project_id
    from (
      select new.created_by as user_id
      union select ta.user_id from public.task_assignees ta join public.tasks c on c.id = ta.task_id where c.parent_task_id = new.id
      union select p.assignee_id from public.task_publications p where p.work_item_id = new.id
    ) r
    join public.profiles pr on pr.id = r.user_id and pr.is_active
    where r.user_id is not null and r.user_id is distinct from v_actor;
    return null;
  end if;

  if new.parent_task_id is null or new.stage_kind not in ('WRITING', 'CREATIVE') then
    return null;
  end if;
  select * into v_item from public.tasks where id = new.parent_task_id;
  if not found or v_item.workflow_type = 'NONE' then
    return null;
  end if;

  -- Sent back for revision: the stage's own owner(s).
  if new.status = 'IN_PROGRESS' and old.status in ('IN_REVIEW', 'COMPLETED') then
    insert into public.notifications (user_id, type, title, message, task_id, project_id)
    select ta.user_id, 'TASK_STATUS_CHANGED'::public.notification_type, 'Sent back for revision',
           format('%s sent "%s" back for revision.', v_actor_name, new.title), new.id, new.project_id
    from public.task_assignees ta
    join public.profiles pr on pr.id = ta.user_id and pr.is_active
    where ta.task_id = new.id and ta.user_id is distinct from v_actor;
    return null;
  end if;

  if new.status <> 'COMPLETED' then
    return null;
  end if;

  if new.stage_kind = 'WRITING' then
    -- Writing ready: the item's Creative owners (open Creative stages).
    insert into public.notifications (user_id, type, title, message, task_id, project_id)
    select distinct ta.user_id, 'TASK_STATUS_CHANGED'::public.notification_type, 'Writing ready for design',
           format('%s shared the writing for "%s".', v_actor_name, v_item.title), v_item.id, v_item.project_id
    from public.tasks c
    join public.task_assignees ta on ta.task_id = c.id
    join public.profiles pr on pr.id = ta.user_id and pr.is_active
    where c.parent_task_id = v_item.id and c.stage_kind = 'CREATIVE' and c.status not in ('COMPLETED', 'CANCELLED')
      and ta.user_id is distinct from v_actor;
  else
    -- Design ready: the item's publishers, unless this transaction already told
    -- them (the publishing handover assigns them a stage and notifies them).
    insert into public.notifications (user_id, type, title, message, task_id, project_id)
    select distinct p.assignee_id, 'TASK_STATUS_CHANGED'::public.notification_type, 'Design ready to post',
           format('%s shared the final design for "%s".', v_actor_name, v_item.title), v_item.id, v_item.project_id
    from public.task_publications p
    join public.profiles pr on pr.id = p.assignee_id and pr.is_active
    where p.work_item_id = v_item.id and p.published_at is null and p.assignee_id is distinct from v_actor
      and not exists (
        select 1 from public.notifications n
        where n.user_id = p.assignee_id and n.created_at >= now()
          and n.task_id in (select c.id from public.tasks c where c.parent_task_id = v_item.id)
      );
  end if;
  return null;
end;
$$;
revoke all on function private.notify_workflow_handoff() from public, anon, authenticated;

create trigger notify_workflow_handoff
  after update of status on public.tasks
  for each row execute function private.notify_workflow_handoff();

-- 5. No new verification ---------------------------------------------------------
revoke execute on function public.verify_publication(uuid) from authenticated;
revoke update (verified_at) on public.task_publications from authenticated;

-- Fires before 064's guard_task_publication (triggers run in name order).
-- The trusted path (no signed-in user: migrations, service role) is unchanged.
create or replace function private.block_new_verification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is not null and new.verified_at is distinct from old.verified_at then
    raise exception 'Publishing is no longer verified: the workflow completes when it is published' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function private.block_new_verification() from public, anon, authenticated;

create trigger block_new_verification
  before update on public.task_publications
  for each row execute function private.block_new_verification();
