<#
  Migrations 080 + 081 (Developer role, administrative accounts are not
  employees) and the conversion of two super admins to employees -- PRODUCTION.
  Production Supabase project: xvendwapsifzzftukmqa.

  1. Rehearsal, production is only read:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\production-081.ps1
  2. Apply, only after approval:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\production-081.ps1 -Apply

  Both take a backup, restore it into a throwaway local Postgres and run exactly
  the same SQL there (a new role cannot be rehearsed in one rolled-back
  transaction). -Apply goes on to production only if that passed and the
  confirmation phrase is typed. Asks for the accounts, so that no name or email
  is in this (public) repository.

  Stops and undoes everything unless every row that existed before is identical
  afterwards, except role and joining date of the two accounts.
  080 commits by itself first; alone it changes nothing.
  Order: this script, then the app deployment, then create the Developer account
  (Employees > Add employee > role Developer).
  Logs and the backup: %USERPROFILE%\TaskManagement-Backups\prod-081\
  Rollback (NOT run here): supabase\rollbacks\081_account_types.down.sql
#>
param([switch]$Apply, [string]$LocalDump = "", [string]$LocalAccounts = "")
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 081 TO PRODUCTION"
$Sha = @{ "080_developer_role.sql" = "e2569a50955564178298033b3335907e688e0723c55afe674e062e6ed040e832"; "081_account_types.sql" = "e83a82ad49106b5601f30244f1370b1b90c89f8770ba09d2cafff6a753d9c9b1" }
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object Text.UTF8Encoding($false)
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-081"
if ($LocalDump) { $dir = Join-Path $env:TEMP "prod-081-localtest"; $Apply = $false }
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "$(if ($Apply) { 'apply' } else { 'rehearse' })-$stamp.log"
$work = Join-Path $env:TEMP "prod-081-$stamp"
New-Item -ItemType Directory $work | Out-Null
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Lit([string]$s) { return "'" + $s.Replace("'", "''") + "'" }
function Source([string]$rel) { return ([IO.File]::ReadAllText((Join-Path $root $rel), $utf8) -replace "`r`n", "`n") }

try {
  foreach ($f in $Sha.Keys) {
    $h = -join ([Security.Cryptography.SHA256]::Create().ComputeHash($utf8.GetBytes((Source "supabase\migrations\$f"))) | ForEach-Object { $_.ToString("x2") })
    if ($h -ne $Sha[$f]) { Log "STOP: $f differs from the reviewed file. Nothing was changed."; exit 2 }
  }
  foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like "PG*" })) { Remove-Item "Env:$($v.Name)" }

  # Accounts: email | workspace to join (blank = keep the current one) | joining date (blank = decide later)
  $rows = @()
  if ($LocalAccounts) { $lines = $LocalAccounts -split ';' }
  else {
    Write-Host "The two super admin accounts that become employees."
    $lines = foreach ($i in 1, 2) {
      $e = Read-Host "Account $i - email"
      $w = Read-Host "Account $i - workspace to add it to (blank = keep its current workspace)"
      $d = Read-Host "Account $i - joining date YYYY-MM-DD (blank = set later under Employee Profile)"
      "$e|$w|$d"
    }
  }
  foreach ($l in $lines) {
    $e, $w, $d = @($l -split '\|' | ForEach-Object { $_.Trim() })
    if ($e -notmatch '^[^\s@|]+@[^\s@|]+$' -or ($d -and $d -notmatch '^\d{4}-\d{2}-\d{2}$')) { Log "STOP: check the email and the date. Nothing was changed."; exit 2 }
    $rows += "(" + (Lit $e) + ", " + (Lit $w) + ", " + $(if ($d) { "date " + (Lit $d) } else { "null::date" }) + ")"
  }

  if ($LocalDump) { $dump = $LocalDump }
  else {
    $pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
    if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Log "STOP: that does not look like a Supabase pooler host."; exit 1 }
    $sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    $env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"; $env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-081"
    $level = Q "select max(version) from supabase_migrations.schema_migrations"
    if ($level -notin "079", "080") { Log "STOP: expected the database at 079 (latest: $level). Nothing was changed."; exit 2 }
    $dump = Join-Path $dir "prod-before-081-$stamp.dump"
    $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Log "STOP: backup failed. Nothing was changed.`n$out"; exit 2 }
    Log "Backup: $dump"
  }

  $f080 = Join-Path $work "080.sql"; $f081 = Join-Path $work "081.sql"; $fcheck = Join-Path $work "check.sql"
  [IO.File]::WriteAllText($f080, @"
\set ON_ERROR_STOP on
set client_min_messages = warning;
$(Source "supabase\migrations\080_developer_role.sql")
insert into supabase_migrations.schema_migrations (version, name, statements) values ('080', 'developer_role', array[]::text[]) on conflict do nothing;
"@, $utf8)
  # Repeatable read: the before/after comparison ignores what other people save meanwhile.
  [IO.File]::WriteAllText($f081, @"
\set ON_ERROR_STOP on
set client_min_messages = warning;
set timezone = 'UTC';
begin isolation level repeatable read;
set local lock_timeout = '10s';
create temp table convert_081 (email text, workspace text, joined date) on commit drop;
insert into convert_081 values $($rows -join ', ');
create temp table t081 (t text, r text) on commit drop;
do `$snap`$ declare x record; begin
  for x in select format('%I.%I', n.nspname, c.relname) as q from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where c.relkind = 'r' and n.nspname in ('public', 'private') loop
    execute format('insert into t081 select %L, md5(to_jsonb(s)::text) from %s s', x.q, x.q);
  end loop;
end `$snap`$;
create temp table p081 on commit drop as select * from public.profiles;
$(Source "supabase\migrations\081_account_types.sql")
$(Source "scripts\release\convert-accounts-081.sql")
do `$check`$ declare x record; v_lost bigint; begin
  for x in select t, count(*) as n from t081 group by t loop
    execute format('select count(*) from (select r from t081 where t = %L except all select md5(to_jsonb(s)::text) from %s s) d', x.t, x.t) into v_lost;
    if v_lost > (case when x.t = 'public.profiles' then (select count(*) from convert_081) else 0 end) then
      raise exception '% existing rows of % would change', v_lost, x.t;
    end if;
  end loop;
  if exists (select 1 from p081 o left join public.profiles p using (id)
             where (to_jsonb(p) - 'role' - 'updated_at') is distinct from (to_jsonb(o) - 'role' - 'updated_at')) then
    raise exception 'something other than the role of an account would change';
  end if;
end `$check`$;
select E'\nAccounts after the change:';
select rpad(coalesce(p.full_name, ''), 26) || rpad(p.role::text, 21)
  || rpad(case when private.is_employee(p.id) then coalesce(h.employee_code, 'NO HR RECORD') else 'not an employee' end, 17)
  || rpad('CL ' || private.hr_cl_available(p.id, private.hr_today()), 6)
  || coalesce((select string_agg(w.name, ', ' order by w.name) from public.workspace_members m join public.workspaces w on w.id = m.workspace_id where m.user_id = p.id), '-')
  || case when p.is_active then '' else ' (deactivated)' end
from public.profiles p left join public.hr_employee_profiles h on h.user_id = p.id order by private.is_employee(p.id), p.full_name;
insert into supabase_migrations.schema_migrations (version, name, statements) values ('081', 'account_types', array[]::text[]);
commit;
"@, $utf8)
  $scripts = @($f080, $f081, $fcheck)
  if ($LocalDump) {
    # The newest local test dump was taken just before 079.
    $f079 = Join-Path $work "079.sql"
    [IO.File]::WriteAllText($f079, "select to_regclass('public.hr_cl_opening_credits') is null as needed \gset`n\if :needed`nset client_min_messages = warning;`nbegin;`n$(Source "supabase\migrations\079_cl_opening_balances.sql")`ncommit;`n\endif`n", $utf8)
    $scripts = @($f079) + $scripts
  }
  # Only on the local copy: act as the accounts and try what they may and may not do.
  [IO.File]::WriteAllText($fcheck, (Source "scripts\release\rehearse-081.sql"), $utf8)

  $saved = @{}; foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like "PG*" })) { $saved[$v.Name] = $v.Value }
  $verify = Join-Path $PSScriptRoot "verify-backup.ps1"
  $out = & powershell -NoProfile -ExecutionPolicy Bypass -Command "& '$($verify.Replace("'", "''"))' -Dump '$($dump.Replace("'", "''"))' -RunSql $(($scripts | ForEach-Object { "'$_'" }) -join ','); exit `$LASTEXITCODE" 2>&1 | Out-String
  $ok = $LASTEXITCODE -eq 0 -and $out -match 'RESTORE OK' -and $out -match 'ALL PERMISSION CHECKS PASSED'
  Log $out.Trim()
  if (-not $ok) { Log "`nSTOP: the rehearsal on the restored backup failed. Production was not changed."; exit 5 }
  Log "`nPASS: rehearsed on a restored copy of the backup; production was not changed."
  if (-not $Apply) { Log "Log: $log"; exit 0 }

  foreach ($k in $saved.Keys) { Set-Item "Env:$k" $saved[$k] }
  if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Log "STOP: not confirmed. Production was not changed."; exit 2 }
  $out = & psql -X -q -At -f $f080 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log "FAILED at 080, nothing was changed:`n$out"; exit 5 }
  $out = & psql -X -q -At -f $f081 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log "FAILED at 081 (undone; 080 stays and is harmless, run this script again after the fix):`n$out"; exit 5 }
  Log $out.TrimEnd()
  if ((Q "select max(version) from supabase_migrations.schema_migrations") -ne "081") { Log "VERIFY FAILED: report this log."; exit 7 }
  Log "`nDONE: 080 and 081 applied, accounts converted. Log: $log"
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
