<#
  READ-ONLY production check for migration 062 (departments).
  Shows how production profiles.team (and the older profiles.department text)
  would map to the three departments 062 creates. Prints values and counts
  only -- no names, emails or ids. One hidden password prompt; nothing stored.

  The session is read-only twice over: default_transaction_read_only=on for
  the connection, and every query runs inside BEGIN READ ONLY ... ROLLBACK.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\check-production-departments.ps1
#>
$ErrorActionPreference = "Continue"
$Ref = "ptgtsrbaxczphezegial"
$logDir = Join-Path $env:USERPROFILE "TaskManagement-Backups\workflow-2.0-readiness"
New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir ("prod-departments-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$sec = Read-Host "PRODUCTION ($Ref) database password (read-only check)" -AsSecureString
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$env:PGHOST = "aws-0-ap-northeast-1.pooler.supabase.com"; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "readonly-department-check"
$env:PGOPTIONS = "-c default_transaction_read_only=on -c statement_timeout=30s"

$sql = @"
begin read only;
\echo == Session
select 'read_only=' || current_setting('transaction_read_only') || '  migration_level=' || (select max(version) from supabase_migrations.schema_migrations);
\echo == Profiles
select 'profiles=' || count(*) || '  active=' || count(*) filter (where is_active) || '  team_set=' || count(*) filter (where nullif(trim(team), '') is not null) || '  team_empty=' || count(*) filter (where nullif(trim(team), '') is null) from public.profiles;
\echo == Distinct team values  (value in brackets | length | profiles | active | exact match 062 uses | case/space-insensitive match)
with t(name) as (values ('News Desk'), ('Creatives'), ('Digital Marketing & Website'))
select '[' || coalesce(p.team, '<null>') || '] | len=' || coalesce(length(p.team)::text, '-') || ' | n=' || count(*) || ' | active=' || count(*) filter (where p.is_active)
       || ' | exact=' || coalesce((select name from t where t.name = p.team), 'NONE')
       || ' | loose=' || coalesce((select name from t where lower(t.name) = lower(regexp_replace(trim(p.team), '\s+', ' ', 'g'))), 'NONE')
       || case when p.team ~ '[^ -~]' then ' | NON-ASCII' else '' end
from public.profiles p group by p.team order by count(*) desc;
\echo == Exact-match totals per department (what 062 would set)
with t(name) as (values ('News Desk'), ('Creatives'), ('Digital Marketing & Website'))
select t.name || ': all=' || count(p.id) || ' active=' || count(p.id) filter (where p.is_active) from t left join public.profiles p on p.team = t.name group by t.name order by t.name;
select 'UNMATCHED (team set, no exact match): all=' || count(*) || ' active=' || count(*) filter (where is_active)
from public.profiles where nullif(trim(team), '') is not null and team not in ('News Desk', 'Creatives', 'Digital Marketing & Website');
\echo == By role (exact-match department or unmatched)
select g || ' | n=' || count(*) || ' active=' || count(*) filter (where is_active)
from (select is_active, role || ' | ' || case when team in ('News Desk', 'Creatives', 'Digital Marketing & Website') then team when nullif(trim(team), '') is null then '(no team)' else '(unmatched)' end as g from public.profiles) x
group by g order by g;
\echo == Older profiles.department text (not used by 062; for comparison)
select '[' || coalesce(department, '<null>') || '] | n=' || count(*) from public.profiles group by department order by count(*) desc;
rollback;
"@

$tmp = Join-Path $env:TEMP "prod-department-check.sql"
Set-Content -Path $tmp -Value $sql -Encoding utf8
try {
  Log "Production read-only department check ($Ref) at $(Get-Date -Format s)"
  $out = & psql -X -At -v ON_ERROR_STOP=1 -f $tmp 2>&1
  $code = $LASTEXITCODE
  $out | ForEach-Object { Log "$_" }
  if ($code -ne 0) { Log "FAILED (exit $code) -- nothing was changed." } else { Log "Done -- nothing was changed. Log: $log" }
} finally {
  Remove-Item $tmp -ErrorAction SilentlyContinue
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
}
