-- Rollback 062 (roll back 063 first). profiles.team was never changed by 062,
-- so HR and Daily Updates keep their values.
begin;
drop trigger if exists sync_profile_department on public.profiles;
drop function if exists private.sync_profile_department();
alter table public.tasks drop column if exists department_id;
alter table public.profiles drop column if exists department_id;
drop table if exists public.departments;
delete from supabase_migrations.schema_migrations where version = '062';
commit;
