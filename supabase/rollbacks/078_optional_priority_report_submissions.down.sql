-- Rollback of 078. Refuses to run while a task or recurring schedule has no
-- priority (the old column cannot hold them): give them one first; nothing is
-- changed or guessed here. The recorded reporting managers are removed; report
-- content and submission times stay.
begin;
do $$
begin
  if exists (select 1 from public.tasks where priority is null)
     or exists (select 1 from public.recurring_schedules where priority is null) then
    raise exception 'Tasks or recurring schedules without a priority exist; 078 cannot be rolled back while they do';
  end if;
end;
$$;
drop function if exists public.daily_report_submissions(date, date);
drop trigger if exists capture_reporting_manager on public.daily_reports;
drop function if exists private.capture_reporting_manager();
drop index if exists public.daily_reports_reporting_manager_idx;
alter table public.daily_reports drop column if exists reporting_manager_id;
alter table public.daily_reports alter column report_date set default current_date;
alter table public.tasks alter column priority set default 'MEDIUM', alter column priority set not null;
alter table public.recurring_schedules alter column priority set default 'MEDIUM', alter column priority set not null;
comment on column public.tasks.priority is null;

-- From here on: the previous functions, unchanged.
create or replace function public.create_task(
  p_project_id uuid,
  p_title text,
  p_assignee_ids uuid[],
  p_primary_assignee_id uuid default null,
  p_parent_task_id uuid default null,
  p_description text default null,
  p_status public.task_status default 'TODO',
  p_priority public.priority_level default 'MEDIUM',
  p_task_type public.task_type default 'TASK',
  p_start_date date default null,
  p_scheduled_date date default null,
  p_due_date date default null,
  p_estimated_hours numeric default null
)
returns uuid
language plpgsql security invoker set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_workspace uuid;
  v_ids uuid[];
  v_primary uuid;
  v_task uuid;
begin
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  select array_agg(distinct u) into v_ids from unnest(p_assignee_ids) u where u is not null;
  if coalesce(array_length(v_ids, 1), 0) = 0 then
    raise exception 'Assign at least one person' using errcode = '23514';
  end if;
  v_primary := case when p_primary_assignee_id = any (v_ids) then p_primary_assignee_id else v_ids[1] end;

  select p.workspace_id into v_workspace from public.projects p where p.id = p_project_id;
  if v_workspace is null then
    raise exception 'Project not found' using errcode = '42501';
  end if;

  insert into public.tasks (
    project_id, workspace_id, parent_task_id, title, description, status, priority, task_type,
    start_date, scheduled_date, due_date, estimated_hours, progress, created_by
  ) values (
    p_project_id, v_workspace, p_parent_task_id, p_title, p_description, p_status, p_priority, p_task_type,
    p_start_date, p_scheduled_date, p_due_date, p_estimated_hours,
    case when p_status = 'COMPLETED' then 100 else 0 end, v_uid
  )
  returning id into v_task;

  insert into public.task_assignees (task_id, user_id, assigned_by, is_primary)
  select v_task, u, v_uid, u = v_primary from unnest(v_ids) u;

  return v_task;
end;
$$;

create or replace function public.create_workflow_task(
  p_project_id uuid,
  p_title text,
  p_assignee_ids uuid[],
  p_workflow_type public.workflow_type default 'NONE',
  p_stage_kind public.workflow_stage_kind default null,
  p_department_id uuid default null,
  p_primary_assignee_id uuid default null,
  p_parent_task_id uuid default null,
  p_description text default null,
  p_priority public.priority_level default 'MEDIUM',
  p_due_date date default null
)
returns uuid
language plpgsql security invoker set search_path = ''
as $$
declare
  v_task uuid;
begin
  if private.current_user_role() = 'SUPER_ADMIN' then
    raise exception 'Super Admin is read-only' using errcode = '42501';
  end if;
  -- 066: workflow coordinators and stage owners from another department get
  -- access to this project only (ordinary tasks never grant).
  if p_workflow_type <> 'NONE' or p_stage_kind is not null then
    perform private.grant_workflow_project_access(p_project_id, u)
    from unnest(p_assignee_ids) u
    where u is not null;
  end if;
  v_task := public.create_task(
    p_project_id => p_project_id, p_title => p_title, p_assignee_ids => p_assignee_ids,
    p_primary_assignee_id => p_primary_assignee_id, p_parent_task_id => p_parent_task_id,
    p_description => p_description, p_priority => p_priority, p_due_date => p_due_date);
  if p_workflow_type <> 'NONE' or p_stage_kind is not null or p_department_id is not null then
    update public.tasks
    set workflow_type = p_workflow_type, stage_kind = p_stage_kind, department_id = p_department_id
    where id = v_task;
    if not found then
      raise exception 'You don''t have permission to set up this workflow' using errcode = '42501';
    end if;
  end if;
  return v_task;
end;
$$;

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

create or replace function private.client_report_snapshot(p_client_id uuid, p_start date, p_end date, p_frequency smallint)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with bounds as (
    select (p_start::timestamp at time zone 'Asia/Kolkata') as start_ts,
           ((p_end + 1)::timestamp at time zone 'Asia/Kolkata') as end_ts
  ),
  scope as (
    -- Leaf, non-cancelled tasks of the client's projects that existed by the
    -- cutoff and were not already finished before the period.
    select t.id, t.title, t.status, t.priority, t.due_date, p.id as project_id, p.name as project_name,
           coalesce(t.completed_at, case when t.status = 'COMPLETED' then t.updated_at end) as done_at
    from public.tasks t
    join public.projects p on p.id = t.project_id
    cross join bounds b
    where p.client_id = p_client_id
      and t.status <> 'CANCELLED'
      and t.created_at < b.end_ts
      and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.status <> 'CANCELLED')
      and coalesce(t.completed_at, case when t.status = 'COMPLETED' then t.updated_at end, b.end_ts) >= b.start_ts
  ),
  classified as (
    select s.*,
           (s.done_at is not null and s.done_at < b.end_ts) as done,
           case
             when s.done_at is not null and s.done_at < b.end_ts then 'COMPLETED'
             when s.done_at is not null or s.status in ('IN_PROGRESS', 'IN_REVIEW') then 'IN_PROGRESS'
             else 'PENDING'
           end as state,
           (not (s.done_at is not null and s.done_at < b.end_ts) and s.due_date is not null and s.due_date <= p_end) as overdue
    from scope s cross join bounds b
  ),
  totals as (
    select count(*)::int as total,
           count(*) filter (where state = 'COMPLETED')::int as completed,
           count(*) filter (where state = 'PENDING')::int as pending,
           count(*) filter (where state = 'IN_PROGRESS')::int as in_progress,
           count(*) filter (where overdue)::int as overdue,
           count(*) filter (where status = 'BLOCKED' and state <> 'COMPLETED')::int as blocked
    from classified
  ),
  by_project as (
    select project_name, count(*)::int as total,
           count(*) filter (where state = 'COMPLETED')::int as completed,
           count(*) filter (where state = 'IN_PROGRESS')::int as in_progress,
           count(*) filter (where state = 'PENDING')::int as pending,
           count(*) filter (where overdue)::int as overdue
    from classified group by project_id, project_name
  ),
  by_team as (
    -- Department of each assignee (profiles.team); no names. A task shared by
    -- two teams counts for both.
    select coalesce(nullif(trim(pr.team), ''), 'General') as team,
           count(distinct c.id) filter (where c.state = 'COMPLETED')::int as completed,
           count(distinct c.id) filter (where c.state <> 'COMPLETED')::int as open
    from classified c
    join public.task_assignees ta on ta.task_id = c.id
    join public.profiles pr on pr.id = ta.user_id
    group by 1
  ),
  deliverables as (
    select title, project_name, (done_at at time zone 'Asia/Kolkata')::date as completed_on
    from classified where state = 'COMPLETED' order by done_at, title limit 300
  ),
  outstanding as (
    select title, project_name, priority, state, due_date, overdue
    from classified where state <> 'COMPLETED'
    order by overdue desc, due_date nulls last, title limit 300
  ),
  next_priorities as (
    select title, project_name, priority, due_date
    from classified
    where state <> 'COMPLETED'
      and (priority in ('URGENT', 'HIGH') or (due_date is not null and due_date <= p_end + p_frequency))
    order by priority desc, due_date nulls last, title limit 20
  )
  select jsonb_build_object(
    'version', 1,
    'timezone', 'Asia/Kolkata',
    'client', (select jsonb_build_object('name', c.name, 'contact_name', c.contact_name) from public.clients c where c.id = p_client_id),
    'period', jsonb_build_object('start', p_start, 'end', p_end, 'frequency_days', p_frequency),
    'totals', (select to_jsonb(t) || jsonb_build_object('completion_percent',
                 case when t.total > 0 then round(100.0 * t.completed / t.total)::int else 0 end) from totals t),
    'projects', coalesce((select jsonb_agg(to_jsonb(b) || jsonb_build_object('completion_percent',
                 case when b.total > 0 then round(100.0 * b.completed / b.total)::int else 0 end) order by b.project_name) from by_project b), '[]'),
    'teams', coalesce((select jsonb_agg(to_jsonb(b) order by b.team) from by_team b), '[]'),
    'deliverables', coalesce((select jsonb_agg(to_jsonb(d)) from deliverables d), '[]'),
    'outstanding', coalesce((select jsonb_agg(to_jsonb(o)) from outstanding o), '[]'),
    'next_priorities', coalesce((select jsonb_agg(to_jsonb(n)) from next_priorities n), '[]')
  )
$$;

delete from supabase_migrations.schema_migrations where version = '078';
commit;
