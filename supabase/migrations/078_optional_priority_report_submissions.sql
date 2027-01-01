-- =============================================================================
-- 078_optional_priority_report_submissions.sql   (additive; no row is changed)
--
-- 1. Priority becomes optional on tasks and recurring schedules: NULL means
--    "no priority" (no priority target / SLA). Every existing value is kept.
--    Projects keep their required priority. Due dates were already optional.
-- 2. The three creation functions default p_priority to NULL instead of MEDIUM.
--    Bodies are otherwise the latest ones, unchanged: create_task (006),
--    create_workflow_task (066), create_work_item (064). SECURITY INVOKER, so
--    RLS and triggers still decide.
-- 3. Client report snapshot (038): tasks without a priority sort last under
--    "next priorities" (DESC would otherwise put NULL first). Nothing else changes.
-- 4. Daily reports remember the reporting manager at the time of submission
--    (daily_reports.reporting_manager_id, set by a trigger). Submission times
--    are already set by the server (009) and cannot be written by users (010).
--    Older reports stay NULL and show the employee's current manager.
-- 5. public.daily_report_submissions(from, to): who submitted, for which date,
--    exactly when, their reporting manager and the status. It never returns
--    report content: 055 (only the author and Super Admin read reports) stands.
--      Super Admin          everyone who submits reports
--      Operational Manager  everyone in the department workspaces, and direct reports
--      Anyone else          their own direct reports (profiles.manager_id)
-- 6. daily_reports.report_date default: today in India, not the UTC date. The
--    submit functions always set it; this only removes a wrong fallback.
--
-- Apply BEFORE deploying the app version that offers "No priority".
-- Rollback: supabase/rollbacks/078_optional_priority_report_submissions.down.sql
-- =============================================================================

-- 1. Optional priority ---------------------------------------------------------
alter table public.tasks alter column priority drop not null, alter column priority drop default;
alter table public.recurring_schedules alter column priority drop not null, alter column priority drop default;
comment on column public.tasks.priority is 'Optional since 078: NULL = no priority chosen, so no priority target.';

-- 2. Creation functions: no priority unless one is given ------------------------
create or replace function public.create_task(
  p_project_id uuid,
  p_title text,
  p_assignee_ids uuid[],
  p_primary_assignee_id uuid default null,
  p_parent_task_id uuid default null,
  p_description text default null,
  p_status public.task_status default 'TODO',
  p_priority public.priority_level default null,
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
  p_priority public.priority_level default null,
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
  p_priority public.priority_level default null,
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

-- 3. Client report snapshot: no priority sorts last -------------------------------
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
    order by priority desc nulls last, due_date nulls last, title limit 20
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

-- 4. Reporting manager at submission --------------------------------------------
alter table public.daily_reports
  add column reporting_manager_id uuid references public.profiles (id) on delete set null;
create index daily_reports_reporting_manager_idx on public.daily_reports (reporting_manager_id)
  where reporting_manager_id is not null;
comment on column public.daily_reports.reporting_manager_id is
  'The employee''s manager when the day''s first report was submitted (078). NULL on older reports and for employees without a manager.';

create or replace function private.capture_reporting_manager()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.reporting_manager_id is null
     and (new.morning_submitted_at is not null or new.evening_submitted_at is not null)
     and (tg_op = 'INSERT' or (old.morning_submitted_at is null and old.evening_submitted_at is null)) then
    select p.manager_id into new.reporting_manager_id from public.profiles p where p.id = new.user_id;
  end if;
  return new;
end;
$$;
revoke all on function private.capture_reporting_manager() from public, anon, authenticated;
create trigger capture_reporting_manager before insert or update on public.daily_reports
  for each row execute function private.capture_reporting_manager();

-- 5. Submission register (no report content) -------------------------------------
create or replace function public.daily_report_submissions(p_from date, p_to date)
returns table (
  report_date date,
  user_id uuid,
  employee_name text,
  team text,
  manager_id uuid,
  manager_name text,
  morning_submitted_at timestamptz,
  evening_submitted_at timestamptz,
  status text
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.user_role := private.current_user_role();
begin
  if v_uid is null or v_role is null then
    raise exception 'Not permitted' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 31 then
    raise exception 'Choose a period of up to 32 days' using errcode = '22023';
  end if;
  return query
  with submitted as (
    -- One line per person and day, whichever workspace the report was sent in.
    select r.user_id as uid, r.report_date as day,
           min(r.morning_submitted_at) as am, min(r.evening_submitted_at) as pm,
           (array_agg(r.reporting_manager_id) filter (where r.reporting_manager_id is not null))[1] as mgr
    from public.daily_reports r
    where r.report_date between p_from and p_to
      and (r.morning_submitted_at is not null or r.evening_submitted_at is not null)
    group by 1, 2
  ),
  people as (
    select p.id, coalesce(nullif(trim(p.full_name), ''), p.email) as name, p.team as dept, p.manager_id as mgr, p.is_active,
           (p.created_at at time zone 'Asia/Kolkata')::date as since
    from public.profiles p
    where p.role <> 'SUPER_ADMIN' and p.id <> v_uid
      and (
        v_role = 'SUPER_ADMIN'
        or p.manager_id = v_uid
        or (v_role = 'OPERATIONAL_MANAGER' and exists (
              select 1 from public.workspace_members m join public.workspaces w on w.id = m.workspace_id
              where m.user_id = p.id and not w.is_personal))
      )
  ),
  days as (
    select d::date as day from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d
    where d::date <= (now() at time zone 'Asia/Kolkata')::date
  )
  select d.day, e.id, e.name, e.dept, coalesce(s.mgr, e.mgr), coalesce(nullif(trim(m.full_name), ''), m.email),
         s.am, s.pm,
         case when s.am is not null and s.pm is not null then 'COMPLETE'
              when s.pm is not null then 'EVENING_ONLY'
              when s.am is not null then 'MORNING_ONLY'
              else 'NOT_SUBMITTED' end
  from people e
  cross join days d
  left join submitted s on s.uid = e.id and s.day = d.day
  left join public.profiles m on m.id = coalesce(s.mgr, e.mgr)
  -- Deactivated people are listed only for days they reported on.
  where s.uid is not null or (e.is_active and e.since <= d.day)
  order by d.day desc, e.name;
end;
$$;
revoke all on function public.daily_report_submissions(date, date) from public, anon;
grant execute on function public.daily_report_submissions(date, date) to authenticated;

-- 6. Report date fallback in company time ----------------------------------------
alter table public.daily_reports alter column report_date set default ((now() at time zone 'Asia/Kolkata')::date);
