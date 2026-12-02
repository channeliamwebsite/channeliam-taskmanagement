-- =============================================================================
-- 060_scrub_task_references_on_delete.sql   (deletion behaviour change only:
-- no RLS, permission, role or schema/FK changes)
--
-- The last remaining deletion refusal: private.protect_task_history()
-- (027/050/056) raises "This task or one of its subtasks is named in a
-- daily report or meeting follow-up. Cancel it instead of deleting it."
-- whenever the task's subtree appears in one of four columns with no
-- foreign key to tasks: daily_reports.planned_task_ids, .linked_task_ids,
-- .morning_snapshot -> 'tasks', .evening_snapshot -> 'tasks' (jsonb arrays
-- of {id, ...} objects), or meeting_records.follow_up_task_ids.
--
-- Fix: instead of refusing the delete to avoid a dangling id, remove just
-- that id from wherever it's referenced -- the report or meeting record
-- itself, and every other field on it, is left exactly as it was. The
-- subtree walk, the trusted-call skip (no signed-in user -- workspace
-- teardown, where these referencing rows are themselves cascade-deleted by
-- their own workspace_id FK, so there is nothing to scrub) and the
-- cascade-descendant skip (pg_trigger_depth() > 1 / missing parent) are
-- all unchanged from 056 -- only the final branch changes, from raising to
-- cleaning up.
--
-- private.task_set_has_protected_references (050) is no longer called by
-- anything; dropped rather than left behind implying a protection that no
-- longer exists (the same reasoning 056 already used for
-- task_set_has_kept_history).
-- =============================================================================

create or replace function private.scrub_task_references(p_ids uuid[])
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_ids_text text[] := array(select x::text from unnest(p_ids) as x);
begin
  update public.daily_reports r set
    planned_task_ids = (select coalesce(array_agg(x), array[]::uuid[]) from unnest(r.planned_task_ids) x where not (x = any (p_ids))),
    linked_task_ids = (select coalesce(array_agg(x), array[]::uuid[]) from unnest(r.linked_task_ids) x where not (x = any (p_ids))),
    morning_snapshot = case when r.morning_snapshot ? 'tasks' then
      jsonb_set(r.morning_snapshot, '{tasks}',
        (select coalesce(jsonb_agg(elem), '[]'::jsonb) from jsonb_array_elements(r.morning_snapshot -> 'tasks') elem
         where not (elem ->> 'id' = any (v_ids_text))))
      else r.morning_snapshot end,
    evening_snapshot = case when r.evening_snapshot ? 'tasks' then
      jsonb_set(r.evening_snapshot, '{tasks}',
        (select coalesce(jsonb_agg(elem), '[]'::jsonb) from jsonb_array_elements(r.evening_snapshot -> 'tasks') elem
         where not (elem ->> 'id' = any (v_ids_text))))
      else r.evening_snapshot end,
    updated_at = now()
  where exists (
    select 1 from unnest(p_ids) as tid
    where tid = any (r.planned_task_ids)
       or tid = any (r.linked_task_ids)
       or r.evening_snapshot -> 'tasks' @> jsonb_build_array(jsonb_build_object('id', tid))
       or r.morning_snapshot -> 'tasks' @> jsonb_build_array(jsonb_build_object('id', tid))
  );

  update public.meeting_records m set
    follow_up_task_ids = (select coalesce(array_agg(x), array[]::uuid[]) from unnest(m.follow_up_task_ids) x where not (x = any (p_ids))),
    updated_at = now()
  where exists (select 1 from unnest(p_ids) as tid where tid = any (m.follow_up_task_ids));
end;
$$;

comment on function private.scrub_task_references(uuid[]) is
  'Called only from protect_task_history, right before a task subtree is deleted: removes those ids from daily_reports/meeting_records reference columns (no FK to tasks) so nothing dangling is left behind. Never deletes or otherwise modifies the report/meeting record itself.';

revoke all on function private.scrub_task_references(uuid[]) from public, anon, authenticated;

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
  -- why there are two independent signals): already covered by the scrub
  -- below, which ran once for the row this statement actually targeted.
  if pg_trigger_depth() > 1
     or (old.parent_task_id is not null and not exists (select 1 from public.tasks t where t.id = old.parent_task_id)) then
    return old;
  end if;

  -- The row the statement actually targeted: compute its complete subtree
  -- (itself plus every nested descendant, unlimited depth) once, before
  -- anything is deleted.
  with recursive subtree as (
    select old.id as id
    union all
    select t.id from public.tasks t join subtree s on t.parent_task_id = s.id
  )
  select coalesce(array_agg(id), array[]::uuid[]) into v_subtree from subtree;

  -- 060: a daily-report or meeting-follow-up reference no longer blocks the
  -- delete -- it's removed instead, so nothing is left dangling.
  perform private.scrub_task_references(v_subtree);

  return old;
end;
$$;

drop function if exists private.task_set_has_protected_references(uuid[]);
