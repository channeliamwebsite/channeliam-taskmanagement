<#
  TaskManagement 2.0 -- PRODUCTION migration runner for 062-065 (ptgtsrbaxczphezegial).
  Run ONLY after the staging "release" step passed on the same commit, and
  only from that commit (feature/workflow-2.0 @ 95a8ca0 or the PR #23 head).

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-062-065.ps1

  What it does, stopping at the first problem:
    1. Asks you to type a confirmation phrase, then the production password
       (hidden prompt; kept only in this process, removed at the end, never logged).
    2. Pre-flight (read-only): production must be at 061 with no 062-065 rows.
    3. Backup: pg_dump (custom format) of the public and supabase_migrations
       schemas, verified with pg_restore --list. No verified backup = no migration.
    4. Applies 062, 063, 064, 065 in order -- each file plus its schema_migrations
       row in ONE transaction (psql --single-transaction, ON_ERROR_STOP). A failure
       rolls that migration back and stops; later migrations are not attempted.
    5. Verifies after each migration that its schema_migrations row exists.
    6. Final verification: level 065, department mapping, and every policy and
       trigger created by 062-065 (as they stand after 065) present in pg_policies /
       pg_trigger.
  Logs and the backup go to %USERPROFILE%\TaskManagement-Backups\prod-release-2.0\ (never the repo).
#>
$ErrorActionPreference = "Continue"
$Ref = "ptgtsrbaxczphezegial"
$Phrase = "APPLY 062-065 TO PRODUCTION"
$Migrations = @("062", "063", "064", "065")
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-release-2.0"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "apply-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }

Write-Host "This applies migrations 062-065 to PRODUCTION ($Ref)."
if ((Read-Host "Type exactly: $Phrase") -ne $Phrase) { Write-Host "Not confirmed -- nothing was done."; exit 1 }

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = "aws-0-ap-northeast-1.pooler.supabase.com"; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "release-2.0-migrations"

$ok = $false
try {
  Log "Production migration run ($Ref) at $(Get-Date -Format s), commit $(git -C $root rev-parse --short HEAD)"

  # 2. Pre-flight
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  $present = Q "select coalesce(string_agg(version, ',' order by version), '') from supabase_migrations.schema_migrations where version in ('062','063','064','065')"
  Log "Pre-flight: migration level=$level, 062-065 rows present=[$present]"
  if ($level -ne "061" -or $present -ne "") { Log "STOP: production is not at a clean 061. Nothing was changed."; exit 2 }

  # 3. Backup
  $dump = Join-Path $dir "prod-before-062-$stamp.dump"
  Log "Backup: pg_dump public + supabase_migrations -> $dump"
  $out = & pg_dump --no-password --format=custom --no-owner --no-privileges --schema=public --schema=supabase_migrations --file=$dump 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dump) -or (Get-Item $dump).Length -eq 0) { Log "STOP: backup failed. Nothing was changed.`n$out"; exit 3 }
  $list = & pg_restore --list $dump 2>&1
  if ($LASTEXITCODE -ne 0) { Log "STOP: backup cannot be read back. Nothing was changed.`n$($list | Out-String)"; exit 3 }
  $entries = ($list | Where-Object { $_ -match '^\d+;' }).Count
  $size = [math]::Round((Get-Item $dump).Length / 1MB, 2)
  $tables = ($list | Where-Object { $_ -match 'TABLE DATA public ' }).Count
  $migData = ($list | Where-Object { $_ -match 'TABLE DATA supabase_migrations schema_migrations' }).Count
  Log "Backup verified: $size MB, $entries archive entries, $tables public table-data entries, schema_migrations data=$migData"
  if ($entries -lt 50 -or $tables -lt 10 -or $migData -ne 1) { Log "STOP: backup looks incomplete. Nothing was changed."; exit 3 }

  # 4-5. Apply, one transaction each
  foreach ($m in $Migrations) {
    $file = Get-ChildItem (Join-Path $root "supabase\migrations") -Filter "$m`_*.sql" | Select-Object -First 1
    if (-not $file) { Log "STOP: migration file $m not found."; exit 4 }
    $name = $file.BaseName.Substring(4)
    $tmp = Join-Path $env:TEMP "prod-mig-$m-$stamp.sql"
    ("set lock_timeout = '10s';`n" + (Get-Content $file.FullName -Raw) +
      "`ninsert into supabase_migrations.schema_migrations (version, name, statements) values ('$m', '$name', array[]::text[]);`n") |
      Set-Content -Path $tmp -Encoding utf8
    Log "== Applying $m ($name)"
    $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
    $code = $LASTEXITCODE
    Remove-Item $tmp -ErrorAction SilentlyContinue
    if ($code -ne 0) { Log "FAILED $m (rolled back; later migrations NOT attempted):`n$out"; exit 5 }
    $row = Q "select count(*) from supabase_migrations.schema_migrations where version = '$m'"
    if ($row -ne "1") { Log "STOP: $m ran but its schema_migrations row is missing."; exit 6 }
    Log "OK $m -- recorded in schema_migrations"
  }

  # 6. Verification
  Log "== Verification"
  Log ("Migration level: " + (Q "select max(version) from supabase_migrations.schema_migrations"))
  Log "Department mapping (profiles):"
  Log (Q "select coalesce(d.name, '(unassigned)') || ': ' || count(*) || ' (active ' || count(*) filter (where p.is_active) || ')' from public.profiles p left join public.departments d on d.id = p.department_id group by d.name order by d.name nulls last")

  # Policies / triggers as they stand after 065 (later drops remove earlier creates).
  $policies = [ordered]@{}; $triggers = [ordered]@{}
  foreach ($m in $Migrations) {
    $text = Get-Content (Get-ChildItem (Join-Path $root "supabase\migrations") -Filter "$m`_*.sql" | Select-Object -First 1).FullName -Raw
    foreach ($x in [regex]::Matches($text, '(?is)(create|drop)\s+policy\s+(?:if\s+exists\s+)?"([^"]+)"\s+on\s+(?:public\.)?(\w+)')) {
      $key = "$($x.Groups[3].Value)|$($x.Groups[2].Value)"
      if ($x.Groups[1].Value -ieq "create") { $policies[$key] = $true } else { $policies.Remove($key) }
    }
    foreach ($x in [regex]::Matches($text, '(?is)(create|drop)\s+trigger\s+(?:if\s+exists\s+)?(\w+)\s+(?:.*?\s)?on\s+(?:public\.)?(\w+)')) {
      $key = "$($x.Groups[3].Value)|$($x.Groups[2].Value)"
      if ($x.Groups[1].Value -ieq "create") { $triggers[$key] = $true } else { $triggers.Remove($key) }
    }
  }
  $missing = @()
  foreach ($k in $policies.Keys) {
    $t, $p = $k.Split("|", 2)
    if ((Q "select count(*) from pg_policies where schemaname = 'public' and tablename = '$t' and policyname = '$($p.Replace("'", "''"))'") -ne "1") { $missing += "policy $t.`"$p`"" }
  }
  foreach ($k in $triggers.Keys) {
    $t, $g = $k.Split("|", 2)
    if ((Q "select count(*) from pg_trigger where tgrelid = 'public.$t'::regclass and tgname = '$g' and not tgisinternal and tgenabled <> 'D'") -ne "1") { $missing += "trigger $t.$g" }
  }
  Log "Policies expected: $($policies.Count)  Triggers expected: $($triggers.Count)"
  Log ("RLS enabled on departments / task_status_history / task_publications / project_collaborators: " +
    (Q "select string_agg(relname || '=' || relrowsecurity, ', ' order by relname) from pg_class where relnamespace = 'public'::regnamespace and relname in ('departments','task_status_history','task_publications','project_collaborators')"))
  if ($missing.Count) { Log ("MISSING after migration:`n  " + ($missing -join "`n  ")); exit 7 }
  Log "All policies and triggers from 062-065 are present and enabled."
  $ok = $true
  Log "DONE: production at 065. Backup: $dump  Log: $log"
} finally {
  foreach ($k in @("PGPASSWORD", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
  if (-not $ok) { Write-Host "Log: $log" }
}
