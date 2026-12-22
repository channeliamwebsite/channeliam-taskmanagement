-- Rollback of 075 (remove workflow verification). Restores 064's
-- validate_task_publishing, 004's notify_task_status and the verification
-- grants, and removes the hand-off triggers. Rows created while 075 was live
-- stay (notifications, completed items, status history, publications).
begin;
grant execute on function public.verify_publication(uuid) to authenticated;
grant update (verified_at) on public.task_publications to authenticated;
drop trigger if exists block_new_verification on public.task_publications;
drop function if exists private.block_new_verification();
drop trigger if exists notify_workflow_handoff on public.tasks;
drop function if exists private.notify_workflow_handoff();
drop trigger if exists complete_published_work_item on public.tasks;
drop function if exists private.complete_published_work_item();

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
      where p.work_item_id = new.id and p.is_required and p.verified_at is null
    ) then
      raise exception 'Every required publication must be verified before this item is completed' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.validate_task_publishing() from public, anon, authenticated;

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

delete from supabase_migrations.schema_migrations where version = '075';
commit;
