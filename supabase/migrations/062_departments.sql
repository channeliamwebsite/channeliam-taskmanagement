-- =============================================================================
-- 062: departments (TaskManagement 2.0)
--
-- Departments describe PEOPLE and WORK. Workspaces stay the access boundary
-- and are not touched. Additive only:
--   * public.departments: three fixed rows. Their names are exactly the
--     existing profiles.team values, so nothing that reads team changes.
--   * profiles.department_id: filled from profiles.team (exact match). A
--     trigger keeps team and department_id in step in both directions, so
--     HR screens and Daily Updates (006: workflow targeting by team) keep
--     reading the same text. Writes keep going through the existing
--     `team` column grant (004); department_id gets NO client grant.
--   * tasks.department_id: the department responsible for a workflow item or
--     stage. Nullable; existing tasks stay NULL (analytics fall back to the
--     primary assignee's department).
-- RLS: departments readable by every signed-in user, no client writes.
-- Rollback: supabase/rollbacks/062_departments.down.sql
-- =============================================================================

create table public.departments (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique check (code in ('NEWS', 'CREATIVE', 'DIGITAL')),
  name       text not null unique check (char_length(trim(name)) between 1 and 100),
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

insert into public.departments (code, name, sort_order) values
  ('NEWS', 'News Desk', 1),
  ('CREATIVE', 'Creatives', 2),
  ('DIGITAL', 'Digital Marketing & Website', 3);

alter table public.departments enable row level security;
grant select on public.departments to authenticated;
create policy "departments: signed-in users can read"
  on public.departments for select to authenticated using ((select auth.uid()) is not null);

-- -----------------------------------------------------------------------------
-- profiles.department_id (+ two-way sync with team)
-- -----------------------------------------------------------------------------
alter table public.profiles
  add column department_id uuid references public.departments (id) on delete restrict;

update public.profiles p
set department_id = d.id
from public.departments d
where d.name = p.team and p.department_id is null;

create index profiles_department_id_idx on public.profiles (department_id) where department_id is not null;

create or replace function private.sync_profile_department()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.department_id is distinct from old.department_id then
    -- department chosen (trusted/server path): team follows it
    if new.department_id is not null then
      select d.name into new.team from public.departments d where d.id = new.department_id;
    end if;
  elsif tg_op = 'INSERT' and new.department_id is not null then
    select d.name into new.team from public.departments d where d.id = new.department_id;
  elsif tg_op = 'INSERT' or new.team is distinct from old.team then
    -- team edited through the existing path: department follows (NULL when the
    -- text matches no department -- never guessed)
    select d.id into new.department_id from public.departments d where d.name = new.team;
    if not found then
      new.department_id := null;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.sync_profile_department() from public, anon, authenticated;

create trigger sync_profile_department
  before insert or update of team, department_id on public.profiles
  for each row execute function private.sync_profile_department();

-- -----------------------------------------------------------------------------
-- tasks.department_id
-- -----------------------------------------------------------------------------
alter table public.tasks
  add column department_id uuid references public.departments (id) on delete restrict;

-- No client UPDATE grant here: set at creation (INSERT is already granted on
-- the whole row). 063 adds the column to the manage-or-status-only gate and
-- only then grants UPDATE, so an assignee can never change it.

create index tasks_department_id_idx on public.tasks (department_id) where department_id is not null;
