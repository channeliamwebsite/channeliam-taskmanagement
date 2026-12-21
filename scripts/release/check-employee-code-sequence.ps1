<#
  READ-ONLY check of the employee code sequence on PRODUCTION (xvendwapsifzzftukmqa).
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\check-employee-code-sequence.ps1
  Runs in a READ ONLY transaction: changes nothing. Shows where the sequence is,
  which IM codes are in use, and whether the next codes a new employee would get
  are already taken.
#>
$Ref = "xvendwapsifzzftukmqa"
foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "check-employee-codes"
$sql = @'
begin transaction read only;
select last_value as sequence_last_value, is_called,
       case when is_called then last_value + 1 else last_value end as next_number
from public.hr_employee_code_seq;
select count(*) as employees_with_codes,
       count(*) filter (where employee_code !~ '^IM[0-9]{3}$') as codes_not_in_IM_format,
       max(substring(employee_code from 3)::int) filter (where employee_code ~ '^IM[0-9]{3}$') as highest_IM_number
from public.hr_employee_profiles;
-- The next five codes the sequence would hand out, and whether each is taken.
with s as (select case when is_called then last_value + 1 else last_value end as n from public.hr_employee_code_seq)
select 'IM' || lpad((s.n + i)::text, 3, '0') as next_code,
       exists (select 1 from public.hr_employee_profiles p where p.employee_code = 'IM' || lpad((s.n + i)::text, 3, '0')) as already_taken
from s, generate_series(0, 4) i;
-- Every code in use (codes only; no names).
select string_agg(employee_code, ', ' order by employee_code) as codes_in_use from public.hr_employee_profiles;
rollback;
'@
try { $sql | & psql -X -v ON_ERROR_STOP=1 } finally { Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue }
