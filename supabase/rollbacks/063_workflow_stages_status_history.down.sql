-- Rollback 063 (roll back 064 first). Existing tasks are untouched; workflow
-- items/stages become ordinary tasks/subtasks. Status history is dropped.
begin;
drop function if exists public.create_workflow_task(uuid, text, uuid[], public.workflow_type, public.workflow_stage_kind, uuid, uuid, uuid, text, public.priority_level, date);
drop view if exists public.task_status_segments;
drop trigger if exists record_task_status on public.tasks;
drop function if exists private.record_task_status();
drop table if exists public.task_status_history;
drop trigger if exists validate_task_workflow on public.tasks;
drop function if exists private.validate_task_workflow();
revoke update (workflow_type, stage_kind, department_id) on public.tasks from authenticated;
drop index if exists public.tasks_workflow_items_idx;
drop index if exists public.tasks_stage_parent_idx;
alter table public.tasks drop column if exists stage_kind, drop column if exists workflow_type;
drop type if exists public.workflow_stage_kind;
drop type if exists public.workflow_type;
delete from supabase_migrations.schema_migrations where version = '063';
commit;
