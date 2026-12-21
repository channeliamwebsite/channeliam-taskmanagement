-- Employee code sequence catch-up (production; run only with approval).
-- New employees get 'IM' || nextval(hr_employee_code_seq). Codes can also be
-- set by hand (051), so the sequence can fall behind and a new signup then
-- fails with: duplicate key ... hr_employee_profiles_employee_code_key.
-- Shows the state, then moves the sequence FORWARD only, past the highest
-- IM### code in use. Codes already issued are not changed.
select (select last_value from public.hr_employee_code_seq) as sequence_now,
       (select max(substring(employee_code from 3)::int) from public.hr_employee_profiles where employee_code ~ '^IM[0-9]{3}$') as highest_code;

select setval('public.hr_employee_code_seq',
              greatest((select last_value from public.hr_employee_code_seq),
                       (select coalesce(max(substring(employee_code from 3)::int), 0) from public.hr_employee_profiles where employee_code ~ '^IM[0-9]{3}$')))
  as sequence_after;  -- the next new employee gets sequence_after + 1
