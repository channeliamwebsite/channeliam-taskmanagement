-- Rollback 064. Removes only what 064 added. Publishing TASKS created by
-- handover are ordinary child tasks and are kept (their stage_kind stays
-- PUBLISHING until 063 is rolled back). Publication rows are dropped.
begin;
drop function if exists public.verify_publication(uuid);
drop trigger if exists complete_verified_work_item on public.task_publications;
drop function if exists private.complete_verified_work_item();
drop function if exists public.mark_publication_published(uuid, text, timestamptz);
drop function if exists public.create_work_item(uuid, text, public.workflow_type, uuid, uuid, text, public.priority_level, date, jsonb, jsonb);
drop trigger if exists auto_handover_after_stage on public.tasks;
drop function if exists private.auto_handover_after_stage();
drop function if exists public.handover_work_item(uuid);
drop function if exists private.handover_work_item(uuid, boolean);
drop trigger if exists validate_task_publishing on public.tasks;
drop function if exists private.validate_task_publishing();
drop table if exists public.task_publications;
drop function if exists private.guard_task_publication();
drop function if exists private.can_verify_publication(uuid);
drop type if exists public.publish_destination;
delete from supabase_migrations.schema_migrations where version = '064';
commit;
