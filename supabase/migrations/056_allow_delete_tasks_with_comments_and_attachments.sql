-- =============================================================================
-- 056_allow_delete_tasks_with_comments_and_attachments.sql   (deletion
-- behaviour change only: no RLS, permission, role or schema/FK changes)
--
-- A task (and its subtree, 050) may now be deleted even when it or a
-- descendant has comments, attachments or logged time. All three already
-- have `on delete cascade` foreign keys to tasks (001), so deleting them
-- along with the task orphans nothing -- the only reason 027/050 ever
-- refused this was to preserve that history for someone to read later, not
-- because the database couldn't remove it safely. Product decision: that
-- history is no longer worth blocking a deletion the task's creator wants.
--
-- Still refused, unchanged from 027/050: a task (or a descendant) named in a
-- daily report's planned_task_ids/linked_task_ids/snapshots or a meeting
-- record's follow_up_task_ids. Those are plain uuid/jsonb columns with no
-- foreign key, so deleting the task would leave a dangling id behind --
-- exactly the case 027 introduced this trigger to prevent, and the one case
-- in this feature's own "do not create orphaned records" instruction that
-- actually applies. Cancelling the task is still the way to retire it when
-- that's what's blocking.
--
-- private.task_set_has_kept_history (050) is no longer called by anything;
-- dropped rather than left behind as dead code implying a protection that no
-- longer exists. private.task_has_history (027) is unrelated -- already
-- superseded and unused since 050 replaced protect_task_history() to call
-- the _set_ variants instead -- and is left exactly as it was: removing it
-- is not required for this change, and leaving an already-dead, already-
-- granted function in place carries no risk.
-- =============================================================================

create or replace function private.protect_task_history()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_subtree uuid[];
begin
  -- Trusted calls without a signed-in user, and removal of the whole workspace (unchanged, 027).
  if (select auth.uid()) is null
     or not exists (select 1 from public.workspaces w where w.id = old.workspace_id) then
    return old;
  end if;

  -- A cascade descendant of this same DELETE statement (see 050's header for
  -- why there are two independent signals): already covered by the check
  -- below, which ran once for the row this statement actually targeted.
  if pg_trigger_depth() > 1
     or (old.parent_task_id is not null and not exists (select 1 from public.tasks t where t.id = old.parent_task_id)) then
    return old;
  end if;

  -- The row the statement actually targeted: validate its complete subtree
  -- (itself plus every nested descendant, unlimited depth) once, before
  -- anything is deleted. Comments, attachments and time entries are no
  -- longer checked here (056) -- only the two non-FK reference tables are.
  with recursive subtree as (
    select old.id as id
    union all
    select t.id from public.tasks t join subtree s on t.parent_task_id = s.id
  )
  select coalesce(array_agg(id), array[]::uuid[]) into v_subtree from subtree;

  if private.task_set_has_protected_references(v_subtree) then
    raise exception 'This task or one of its subtasks is named in a daily report or meeting follow-up. Cancel it instead of deleting it.'
      using errcode = '55000';
  end if;

  return old;
end;
$$;

drop function if exists private.task_set_has_kept_history(uuid[]);
