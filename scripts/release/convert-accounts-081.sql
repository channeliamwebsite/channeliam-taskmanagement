-- Turns a super admin account into a workspace Admin, which is an employee role. Run only
-- by production-081.ps1, inside its transaction and right after migration 081.
-- Input: temp table convert_081 (email, workspace, joined). Any surprise stops
-- and undoes everything.
do $$
declare
  c record;
  v_id uuid;
  v_ws uuid;
  v_n integer;
begin
  for c in select * from convert_081 loop
    select id into v_id from public.profiles where lower(email) = lower(c.email) and role = 'SUPER_ADMIN' and is_active;
    if v_id is null then raise exception 'No active super admin has the email %', c.email; end if;
    if c.workspace <> '' then
      select count(*), min(id::text)::uuid into v_n, v_ws from public.workspaces where lower(name) = lower(c.workspace) and not is_personal;
      if v_n <> 1 then raise exception 'Workspace "%" was not found', c.workspace; end if;
    end if;
    update public.profiles set role = 'ADMIN' where id = v_id;
    if c.workspace <> '' then
      insert into public.workspace_members (workspace_id, user_id) values (v_ws, v_id) on conflict do nothing;
    end if;
    if not exists (select 1 from public.workspace_members where user_id = v_id) then
      raise exception '% is in no workspace and could not check in: give a workspace', c.email;
    end if;
    if c.joined is not null then
      update public.hr_employee_profiles set joining_date = c.joined where user_id = v_id;
    end if;
    if not exists (select 1 from public.hr_employee_profiles where user_id = v_id) then
      raise exception '% has no HR record', c.email;
    end if;
  end loop;
  if (select count(*) from public.profiles where role = 'SUPER_ADMIN' and is_active) < 1 then
    raise exception 'No active super admin would remain';
  end if;
end;
$$;
