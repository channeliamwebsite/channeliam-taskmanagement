-- =============================================================================
-- 064: publishing (TaskManagement 2.0). Requires 063.
--
-- Publishing is its own accountable activity:
--   * public.task_publications: one row per (workflow item, destination):
--     WEBSITE / INSTAGRAM / FACEBOOK, required flag, planned assignee,
--     scheduled time, actual publishing time + who published + URL, and
--     verification (who + when) recorded separately.
--   * Handover: when the last production stage of a workflow item is
--     approved/completed, a PUBLISHING stage task is created for every
--     publication that has none yet (owner = planned assignee). Idempotent:
--     the work item row is locked, only rows with task_id IS NULL are handed
--     over, task_id is UNIQUE. Managers can also hand over manually.
--   * Rules:
--       - a publishing task can be COMPLETED only after published_at is set;
--       - a workflow item can be COMPLETED only after every REQUIRED
--         publication is verified -- and it is completed automatically when
--         the last required one is verified (whoever created the item);
--       - verification: Operational Manager, or an Admin with access to the
--         item's workspace/project -- never the person who published it (the
--         row stays pending). published_by / verified_by are set from
--         auth.uid(), never from client input.
--   * Super Admin: read only (RLS excludes every write; RPCs refuse).
-- Rollback: supabase/rollbacks/064_publishing.down.sql
-- =============================================================================

create type public.publish_destination as enum ('WEBSITE', 'INSTAGRAM', 'FACEBOOK');

create table public.task_publications (
  id            uuid primary key default gen_random_uuid(),
  work_item_id  uuid not null references public.tasks (id) on delete cascade,
  destination   public.publish_destination not null,
  is_required   boolean not null default true,
  assignee_id   uuid references public.profiles (id) on delete set null,
  task_id       uuid unique references public.tasks (id) on delete set null,
  scheduled_at  timestamptz,
  published_at  timestamptz,
  published_by  uuid references public.profiles (id) on delete set null,
  published_url text check (published_url is null or char_length(published_url) <= 2000),
  verified_at   timestamptz,
  verified_by   uuid references public.profiles (id) on delete set null,
  created_by    uuid default auth.uid() references public.profiles (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint task_publications_one_per_destination unique (work_item_id, destination),
  constraint task_publications_verified_pair check ((verified_at is null) = (verified_by is null)),
  constraint task_publications_verified_after_published check (verified_at is null or published_at is not null),
  constraint task_publications_not_self_verified check (verified_by is null or verified_by is distinct from published_by)
);
create index task_publications_scheduled_idx on public.task_publications (scheduled_at) where published_at is null;
create index task_publications_pending_verification_idx on public.task_publications (published_at) where verified_at is null and published_at is not null;

alter table public.task_publications enable row level security;
grant select, insert, delete on public.task_publications to authenticated;
grant update (is_required, assignee_id, scheduled_at, published_at, published_url, verified_at) on public.task_publications to authenticated;

create policy "task_publications: readable with the work item"
  on public.task_publications for select to authenticated
  using (exists (select 1 from public.tasks t where t.id = work_item_id)
         or (task_id is not null and exists (select 1 from public.tasks t where t.id = task_id)));
create policy "task_publications: managers add"
  on public.task_publications for insert to authenticated
  with check (not private.is_company_admin()
              and (private.can_assign_task(work_item_id) or private.can_edit_or_delete_own_task(work_item_id)));
create policy "task_publications: managers and publishers update"
  on public.task_publications for update to authenticated
  using (not private.is_company_admin()
         and (exists (select 1 from public.tasks t where t.id = work_item_id)
              or (task_id is not null and exists (select 1 from public.tasks t where t.id = task_id))))
  with check (not private.is_company_admin());
create policy "task_publications: managers remove before handover"
  on public.task_publications for delete to authenticated
  using (task_id is null and not private.is_company_admin()
         and (private.can_assign_task(work_item_id) or private.can_edit_or_delete_own_task(work_item_id)));

-- -----------------------------------------------------------------------------
-- Who may change what on a publication
-- -----------------------------------------------------------------------------
create or replace function private.can_verify_publication(p_work_item uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.tasks t
    where t.id = p_work_item and (
      private.is_operational_manager_in_department(t.workspace_id)
      or (
        private.current_user_role() = 'ADMIN'
        and (
          private.is_workspace_member(t.workspace_id)
          or exists (select 1 from public.project_collaborators pc
                     where pc.project_id = t.project_id and pc.user_id = (select auth.uid()))
        )
      )
    )
  )
$$;
revoke all on function private.can_verify_publication(uuid) from public, anon, authenticated;

create or replace function private.guard_task_publication()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_manager boolean;
  v_publisher boolean;
begin
  if tg_op = 'INSERT' then
    if not exists (select 1 from public.tasks t where t.id = new.work_item_id and t.workflow_type <> 'NONE') then
      raise exception 'Publishing belongs to a workflow item' using errcode = '23514';
    end if;
    if v_uid is not null then
      new.created_by := v_uid;
      new.task_id := null;
      new.published_at := null; new.published_by := null; new.published_url := null;
      new.verified_at := null; new.verified_by := null;
    end if;
    return new;
  end if;

  new.updated_at := now();
  if new.work_item_id is distinct from old.work_item_id or new.destination is distinct from old.destination then
    raise exception 'Destination and work item cannot be changed' using errcode = '23514';
  end if;
  if v_uid is null then
    return new; -- trusted server path (handover)
  end if;
  if new.task_id is distinct from old.task_id then
    raise exception 'The publishing task is linked automatically' using errcode = '42501';
  end if;

  v_manager := private.can_assign_task(old.work_item_id) or private.can_edit_or_delete_own_task(old.work_item_id);
  v_publisher := old.task_id is not null and exists (
    select 1 from public.task_assignees ta where ta.task_id = old.task_id and ta.user_id = v_uid);

  if (new.is_required, new.assignee_id, new.scheduled_at) is distinct from (old.is_required, old.assignee_id, old.scheduled_at)
     and not v_manager then
    raise exception 'Only the item''s manager can change the plan' using errcode = '42501';
  end if;

  if (new.published_at, new.published_url) is distinct from (old.published_at, old.published_url) then
    if not (v_manager or v_publisher) then
      raise exception 'Only the publisher or the item''s manager can record publishing' using errcode = '42501';
    end if;
    if old.verified_at is not null then
      raise exception 'This publication is already verified' using errcode = '23514';
    end if;
    if new.published_at is null then
      new.published_by := null;
    elsif old.published_at is null then
      new.published_by := v_uid;
    end if;
  end if;

  if new.verified_at is distinct from old.verified_at then
    if not private.can_verify_publication(old.work_item_id) then
      raise exception 'Only an Operational Manager or an Admin of this workspace can verify publishing' using errcode = '42501';
    end if;
    if new.verified_at is not null then
      if new.published_at is null then
        raise exception 'Record the publishing before verifying it' using errcode = '23514';
      end if;
      if new.published_by = v_uid then
        raise exception 'The person who published cannot verify their own publication' using errcode = '42501';
      end if;
      new.verified_by := v_uid;
      new.verified_at := now();
    else
      new.verified_by := null;
    end if;
  elsif new.verified_by is distinct from old.verified_by then
    new.verified_by := old.verified_by;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_task_publication() from public, anon, authenticated;

create trigger guard_task_publication
  before insert or update on public.task_publications
  for each row execute function private.guard_task_publication();

-- -----------------------------------------------------------------------------
-- Completion rules on tasks
-- -----------------------------------------------------------------------------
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

create trigger validate_task_publishing
  before update of status on public.tasks
  for each row execute function private.validate_task_publishing();

-- -----------------------------------------------------------------------------
-- Handover (idempotent)
-- -----------------------------------------------------------------------------
create or replace function private.handover_work_item(p_work_item uuid, p_force boolean)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_item public.tasks%rowtype;
  v_pub record;
  v_actor uuid := (select auth.uid());
  v_owner uuid;
  v_task uuid;
  v_count integer := 0;
  v_claims text := current_setting('request.jwt.claims', true);
  v_sub text := current_setting('request.jwt.claim.sub', true);
begin
  select * into v_item from public.tasks where id = p_work_item for update;
  if not found or v_item.workflow_type = 'NONE' then
    return 0;
  end if;
  if not p_force and exists (
    select 1 from public.tasks c
    where c.parent_task_id = p_work_item and c.stage_kind is not null and c.stage_kind <> 'PUBLISHING'
      and c.status not in ('COMPLETED', 'CANCELLED')
  ) then
    return 0;
  end if;

  for v_pub in
    select * from public.task_publications
    where work_item_id = p_work_item and task_id is null
    order by destination
  loop
    v_owner := coalesce(
      v_pub.assignee_id,
      (select ta.user_id from public.task_assignees ta where ta.task_id = p_work_item and ta.is_primary),
      v_item.created_by);
    begin
      -- The permission check was done by the caller of this function; the
      -- subtask guard (018/044) only knows "manages the parent", so it is
      -- skipped for these inserts by running them without a user context.
      perform set_config('request.jwt.claims', '', true);
      perform set_config('request.jwt.claim.sub', '', true);

      insert into public.tasks (project_id, parent_task_id, title, priority, due_date,
                                stage_kind, department_id, status, created_by)
      values (v_item.project_id, p_work_item,
              'Publish (' || initcap(v_pub.destination::text) || '): ' || left(v_item.title, 450),
              v_item.priority, (v_pub.scheduled_at at time zone 'Asia/Kolkata')::date,
              'PUBLISHING', (select p.department_id from public.profiles p where p.id = v_owner),
              'TODO', coalesce(v_actor, v_item.created_by))
      returning id into v_task;

      insert into public.task_assignees (task_id, user_id, assigned_by, is_primary)
      values (v_task, v_owner, coalesce(v_actor, v_item.created_by), true);

      update public.task_publications set task_id = v_task where id = v_pub.id;

      perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
      perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
      v_count := v_count + 1;
    exception when others then
      perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
      perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
      raise warning 'Publishing handover skipped for % (%): %', p_work_item, v_pub.destination, sqlerrm;
    end;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.handover_work_item(uuid, boolean) from public, anon, authenticated;

-- Manual handover by a manager (also the fallback when the last stage was
-- completed by someone who cannot manage the item).
create or replace function public.handover_work_item(p_work_item uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if (select auth.uid()) is null or private.is_company_admin()
     or not (private.can_assign_task(p_work_item) or private.can_edit_or_delete_own_task(p_work_item)) then
    raise exception 'You don''t have permission to hand over this item' using errcode = '42501';
  end if;
  return private.handover_work_item(p_work_item, true);
end;
$$;
revoke all on function public.handover_work_item(uuid) from public, anon;
grant execute on function public.handover_work_item(uuid) to authenticated;

-- Automatic handover after the last production stage is approved/completed.
create or replace function private.auto_handover_after_stage()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.stage_kind is not null and new.stage_kind <> 'PUBLISHING'
     and new.parent_task_id is not null
     and new.status = 'COMPLETED' and old.status is distinct from 'COMPLETED'
     and ((select auth.uid()) is null
          or private.can_assign_task(new.parent_task_id)
          or private.can_edit_or_delete_own_task(new.parent_task_id)) then
    perform private.handover_work_item(new.parent_task_id, false);
  end if;
  return null;
end;
$$;
revoke all on function private.auto_handover_after_stage() from public, anon, authenticated;

create trigger auto_handover_after_stage
  after update of status on public.tasks
  for each row execute function private.auto_handover_after_stage();

-- -----------------------------------------------------------------------------
-- RPCs used by the app (security invoker unless noted)
-- -----------------------------------------------------------------------------
-- Creates a workflow item, its stages and its publications in ONE transaction.
-- p_stages:       [{"title","kind","assignee_id","department_id","due_date"}]
-- p_publications: [{"destination","assignee_id","scheduled_at","is_required"}]
create or replace function public.create_work_item(
  p_project_id uuid,
  p_title text,
  p_workflow_type public.workflow_type,
  p_owner_id uuid,
  p_department_id uuid default null,
  p_description text default null,
  p_priority public.priority_level default 'MEDIUM',
  p_due_date date default null,
  p_stages jsonb default '[]'::jsonb,
  p_publications jsonb default '[]'::jsonb
)
returns uuid
language plpgsql security invoker set search_path = ''
as $$
declare
  v_item uuid;
  v_stage jsonb;
  v_pub jsonb;
begin
  if p_workflow_type = 'NONE' then
    raise exception 'Choose News, Creative or Digital' using errcode = '23514';
  end if;
  v_item := public.create_workflow_task(
    p_project_id => p_project_id, p_title => p_title, p_assignee_ids => array[p_owner_id],
    p_workflow_type => p_workflow_type, p_department_id => p_department_id,
    p_primary_assignee_id => p_owner_id, p_description => p_description,
    p_priority => p_priority, p_due_date => p_due_date);

  for v_stage in select * from jsonb_array_elements(coalesce(p_stages, '[]'::jsonb)) loop
    perform public.create_workflow_task(
      p_project_id => p_project_id,
      p_title => v_stage ->> 'title',
      p_assignee_ids => array[(v_stage ->> 'assignee_id')::uuid],
      p_stage_kind => (v_stage ->> 'kind')::public.workflow_stage_kind,
      p_department_id => nullif(v_stage ->> 'department_id', '')::uuid,
      p_primary_assignee_id => (v_stage ->> 'assignee_id')::uuid,
      p_parent_task_id => v_item,
      p_priority => p_priority,
      p_due_date => coalesce(nullif(v_stage ->> 'due_date', '')::date, p_due_date));
  end loop;

  for v_pub in select * from jsonb_array_elements(coalesce(p_publications, '[]'::jsonb)) loop
    insert into public.task_publications (work_item_id, destination, assignee_id, scheduled_at, is_required)
    values (v_item, (v_pub ->> 'destination')::public.publish_destination,
            nullif(v_pub ->> 'assignee_id', '')::uuid,
            nullif(v_pub ->> 'scheduled_at', '')::timestamptz,
            coalesce((v_pub ->> 'is_required')::boolean, true));
  end loop;

  -- Nothing to produce first: publishing starts immediately.
  if jsonb_array_length(coalesce(p_stages, '[]'::jsonb)) = 0 and jsonb_array_length(coalesce(p_publications, '[]'::jsonb)) > 0 then
    perform public.handover_work_item(v_item);
  end if;
  return v_item;
end;
$$;
revoke all on function public.create_work_item(uuid, text, public.workflow_type, uuid, uuid, text, public.priority_level, date, jsonb, jsonb) from public, anon;
grant execute on function public.create_work_item(uuid, text, public.workflow_type, uuid, uuid, text, public.priority_level, date, jsonb, jsonb) to authenticated;

-- Publisher (or manager) records the actual publishing and completes the
-- publishing task in one step.
create or replace function public.mark_publication_published(p_publication uuid, p_url text default null, p_published_at timestamptz default null)
returns void
language plpgsql security invoker set search_path = ''
as $$
declare
  v_task uuid;
begin
  update public.task_publications
  set published_at = coalesce(p_published_at, now()), published_url = nullif(trim(p_url), '')
  where id = p_publication and published_at is null
  returning task_id into v_task;
  if not found then
    raise exception 'This publication is not available or already recorded' using errcode = '42501';
  end if;
  if v_task is not null then
    update public.tasks set status = 'COMPLETED', progress = 100
    where id = v_task and status <> 'COMPLETED';
  end if;
end;
$$;
revoke all on function public.mark_publication_published(uuid, text, timestamptz) from public, anon;
grant execute on function public.mark_publication_published(uuid, text, timestamptz) to authenticated;

-- Automatic completion: when a verification is recorded (guard_task_publication
-- has already checked that the caller may verify: an Operational Manager or an
-- authorised Admin, never the publisher) and it was the last open requirement,
-- the workflow item is completed -- whoever created it, so an Operational
-- Manager verifying an Admin's item no longer leaves it open. Only this one
-- transition is done on the trusted path: status COMPLETED / progress 100 on
-- the verified item, when every stage is closed and every required
-- publication verified. Nothing else is written; the completion triggers
-- (status history, completed_at, activity) run as usual, attributed to the
-- verifier.
create or replace function private.complete_verified_work_item()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.verified_at is not null and old.verified_at is null then
    update public.tasks t set status = 'COMPLETED', progress = 100
    where t.id = new.work_item_id and t.status not in ('COMPLETED', 'CANCELLED')
      and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.stage_kind is not null
                      and c.status not in ('COMPLETED', 'CANCELLED'))
      and not exists (select 1 from public.task_publications p where p.work_item_id = t.id and p.is_required and p.verified_at is null);
  end if;
  return null;
end;
$$;
revoke all on function private.complete_verified_work_item() from public, anon, authenticated;

create trigger complete_verified_work_item
  after update of verified_at on public.task_publications
  for each row execute function private.complete_verified_work_item();

-- Verifier (Operational Manager / Admin, never the publisher) verifies. Returns
-- true when that completed the workflow item (see complete_verified_work_item).
create or replace function public.verify_publication(p_publication uuid)
returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare
  v_item uuid;
begin
  update public.task_publications set verified_at = now()
  where id = p_publication and verified_at is null
  returning work_item_id into v_item;
  if not found then
    raise exception 'This publication is not available or already verified' using errcode = '42501';
  end if;
  return exists (select 1 from public.tasks t where t.id = v_item and t.status = 'COMPLETED');
end;
$$;
revoke all on function public.verify_publication(uuid) from public, anon;
grant execute on function public.verify_publication(uuid) to authenticated;
