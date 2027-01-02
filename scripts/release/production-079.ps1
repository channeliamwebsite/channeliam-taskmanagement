<#
  Migration 079 (Casual Leave opening balances) -- PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

  1. Rehearsal, changes nothing (one transaction, rolled back):
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\production-079.ps1
  2. Apply, only after approval:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\production-079.ps1 -Apply

  Both show every employee's CL balance before and after, and the pending CL
  requests: a request for more days than valid credits can no longer be
  approved after 079, so decide those first. -Apply also takes a backup, proves that it
  restores (verify-backup.ps1), and asks for a confirmation phrase.
  Stops and changes nothing unless the one employee with an opening credit gets exactly 2 credits (December and
  January) and everyone else 1 (January; pending requests reserve theirs), and the leave applications are identical before and after.
  No app deployment is needed: every screen reads the changed functions.
  Logs and the backup: %USERPROFILE%\TaskManagement-Backups\prod-079\
  Rollback (NOT run here): supabase\rollbacks\079_cl_opening_balances.down.sql
  -LocalTestPort tests this script against a copy on 127.0.0.1.
#>
param([switch]$Apply, [int]$LocalTestPort = 0)
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$Phrase = "APPLY 079 TO PRODUCTION"
$Sha256 = "8d4b447be73f2c80d012ac707a3a5c5407d1877e5d56f2f4f058ff69d14511db"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object Text.UTF8Encoding($false)
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-079"
if ($LocalTestPort) { $dir = Join-Path $env:TEMP "prod-079-localtest" }
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "$(if ($Apply) { 'apply' } else { 'rehearse' })-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }
function Stop-Run([string]$m) { Log "STOP: $m Nothing was changed."; exit 2 }

$Balances = "select string_agg(rpad(p.full_name, 24) || private.hr_cl_available(p.id, private.hr_today()), E'\n' order by p.full_name) from public.profiles p"
$History = "select count(*) || ':' || coalesce(md5(string_agg(a::text, '|' order by a.id)), '') from public.hr_leave_applications a"
$Pending = "select coalesce(string_agg(p.full_name || ': ' || a.start_date || ' to ' || a.end_date || ' (' || a.working_days || ' days)', E'\n' order by a.start_date), '(none)') from public.hr_leave_applications a join public.profiles p on p.id = a.user_id where a.leave_type = 'CL' and a.status = 'PENDING'"

foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like "PG*" })) { Remove-Item "Env:$($v.Name)" }
if ($LocalTestPort) {
  $env:PGHOST = "127.0.0.1"; $env:PGPORT = "$LocalTestPort"; $env:PGUSER = "postgres"; $env:PGDATABASE = "runnertest"
} else {
  $pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
  if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
  $sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  $env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
  $env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"
}
$env:PGAPPNAME = "release-079"
$tmp = Join-Path $env:TEMP "prod-079-$stamp.sql"

try {
  Log "079 $(if ($Apply) { 'APPLY' } else { 'rehearsal (rolled back)' }) on $env:PGHOST at $(Get-Date -Format s)"
  $sql = [IO.File]::ReadAllText((Join-Path $root "supabase\migrations\079_cl_opening_balances.sql")) -replace "`r`n", "`n"
  $hash = -join ([Security.Cryptography.SHA256]::Create().ComputeHash($utf8.GetBytes($sql)) | ForEach-Object { $_.ToString("x2") })
  if ($hash -ne $Sha256) { Stop-Run "the 079 file differs from the reviewed file." }
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  if ($level -ne "078") { Stop-Run "expected the database at 078 (latest: $level)." }
  if ((Q "select to_regclass('public.hr_cl_opening_credits') is null") -ne "t") { Stop-Run "079 objects already exist." }
  if ((Q "select count(*) from public.profiles where id = 'd2a38697-6bb2-41c4-9df7-b93ba59d8279'") -ne "1") { Stop-Run "the profile for the opening credit was not found." }

  Log "`nCL balances BEFORE:`n$(Q $Balances)"
  Log "`nPending CL requests (decide these BEFORE applying; days without a credit cannot be approved afterwards):`n$(Q $Pending)`n"

  if ($Apply) {
    if (-not $LocalTestPort -and (Read-Host "Type exactly: $Phrase") -ne $Phrase) { Stop-Run "not confirmed." }
    $dump = Join-Path $dir "prod-before-079-$stamp.dump"
    $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=private --schema=supabase_migrations --file=$dump 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Stop-Run "backup failed.`n$out" }
    if (-not $LocalTestPort) {
      $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "verify-backup.ps1") -Dump $dump 2>&1 | Out-String
      if ($LASTEXITCODE -ne 0 -or $out -notmatch 'RESTORE OK') { Stop-Run "the backup could not be restored in the test.`n$out" }
      Log $out.Trim()
    }
    Log "Backup: $dump"
  }

  # One transaction. Leave applications are locked against writes meanwhile and compared before and after;
  # 079 itself stops unless the balances are the confirmed ones.
  $end = if ($Apply) { "insert into supabase_migrations.schema_migrations (version, name, statements) values ('079', 'cl_opening_balances', array[]::text[]);`ncommit;" } else { "rollback;" }
  $body = @"
\set ON_ERROR_STOP on
set client_min_messages = warning;
begin;
set local lock_timeout = '10s';
lock table public.hr_leave_applications in share mode;
create temp table t079 on commit drop as select ($History) as x;
$sql
do `$check`$ begin
  if (select x from t079) is distinct from ($History) then raise exception 'leave applications changed'; end if;
end `$check`$;
select E'\nCL balances AFTER (today):\n' || ($Balances);
select E'\nCL balances on 1 February 2027:\n' || ($($Balances -replace 'private\.hr_today\(\)', "date '2027-02-01'"));
$end
"@
  [IO.File]::WriteAllText($tmp, $body, $utf8)
  $out = & psql -X -q -At -f $tmp 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Log "FAILED (rolled back, nothing was changed):`n$out"; exit 5 }
  Log $out.TrimEnd()

  $present = Q "select to_regclass('public.hr_cl_opening_credits') is not null"
  if ($Apply) {
    if ($present -ne "t" -or (Q "select max(version) from supabase_migrations.schema_migrations") -ne "079") { Log "VERIFY FAILED: report this log."; exit 7 }
    Log "`nDONE: 079 applied; credits confirmed and leave applications identical. Log: $log"
  } else {
    if ($present -ne "f") { Log "The rehearsal left something behind: report this log."; exit 9 }
    Log "`nPASS: rehearsed and rolled back; nothing was changed. Log: $log"
  }
} finally {
  Remove-Item $tmp -ErrorAction SilentlyContinue
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
