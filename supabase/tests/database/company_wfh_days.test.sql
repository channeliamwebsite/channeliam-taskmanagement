-- Company-wide work-from-home dates (070).
-- Run with: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email, raw_user_meta_data) values
  ('da000000-0000-4000-8000-000000000001', 'sa@cwfh.test', '{"full_name":"SA"}'),
  ('da000000-0000-4000-8000-000000000003', 'iv@cwfh.test', '{"full_name":"IV"}');
update public.profiles set role = 'SUPER_ADMIN' where id = 'da000000-0000-4000-8000-000000000001';
-- A fixed Monday and a holiday on the Tuesday after it.
insert into public.hr_public_holidays (name, holiday_date) values ('Test holiday', date '2031-06-03');

-- Earlier audit actions stay valid.
select lives_ok($$ select private.log_attendance(null, 'LEAVE_RECORDED', 'test', null, null) $$, 'LEAVE_RECORDED is still valid');
select lives_ok($$ select private.log_attendance(null, 'WORK_ARRANGEMENT_SET', 'test', null, null) $$, '069 actions are still valid');

-- Employees: read only.
set local role authenticated;
set local request.jwt.claims to '{"sub":"da000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($$ select public.hr_save_company_wfh_day('Rain day', date '2031-06-02') $$, '42501', null, 'an employee cannot add a company WFH day');
select throws_ok($$ insert into public.hr_company_wfh_days (name, wfh_date) values ('X', date '2031-06-02') $$, '42501', null, 'nor insert one directly');

-- Super admin.
set local request.jwt.claims to '{"sub":"da000000-0000-4000-8000-000000000001","role":"authenticated"}';
select lives_ok($$ select public.hr_save_company_wfh_day('  Rain   day ', date '2031-06-02', 'Office closed') $$, 'super admin adds a company WFH day');
select is((select name from public.hr_company_wfh_days where wfh_date = date '2031-06-02'), 'Rain day', 'the name is trimmed');
select throws_ok($$ select public.hr_save_company_wfh_day('Again', date '2031-06-02') $$, '23505', null, 'one active entry per date');
select throws_ok($$ select public.hr_save_company_wfh_day('On holiday', date '2031-06-03') $$, '22023', null, 'not on a public holiday');
select throws_ok($$ select public.hr_save_company_wfh_day('On Sunday', date '2031-06-01') $$, '22023', null, 'not on a weekly off');
select lives_ok($$ select public.hr_save_company_wfh_day('Saturday WFH', date '2031-06-07') $$, 'Saturday is a working day, so it is allowed');
select lives_ok($$ select public.hr_save_company_wfh_day('Rain day', date '2031-06-04', null, (select id from public.hr_company_wfh_days where wfh_date = date '2031-06-02')) $$,
  'super admin moves it to another date');
select lives_ok($$ select public.hr_cancel_company_wfh_day((select id from public.hr_company_wfh_days where wfh_date = date '2031-06-04')) $$, 'and cancels it');
select throws_ok($$ select public.hr_cancel_company_wfh_day((select id from public.hr_company_wfh_days where wfh_date = date '2031-06-04')) $$, 'P0002', null,
  'cancelling twice is refused');
select lives_ok($$ select public.hr_save_company_wfh_day('Rain day again', date '2031-06-04') $$, 'the date can be used again after cancelling');
select is((select count(*)::int from public.attendance_audit_log where action like 'COMPANY_WFH_%'), 5, 'every change is audited');

-- The employee sees active and cancelled entries (calendar history), still cannot write.
set local request.jwt.claims to '{"sub":"da000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is((select count(*)::int from public.hr_company_wfh_days), 3, 'employees read the company WFH calendar');
select throws_ok($$ update public.hr_company_wfh_days set is_active = false $$, '42501', null, 'employees cannot cancel directly');
select throws_ok($$ select public.hr_cancel_company_wfh_day((select id from public.hr_company_wfh_days limit 1)) $$, '42501', null, 'nor through the RPC');

-- Anonymous: nothing.
set local role anon;
select throws_ok($$ select 1 from public.hr_company_wfh_days $$, '42501', null, 'anon cannot read company WFH days');

select * from finish();
rollback;
