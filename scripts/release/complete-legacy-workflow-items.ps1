<#
  Completes the workflow items that were published before 075 and are still
  open only because they waited for verification. PRODUCTION runner.
  Production Supabase project: xvendwapsifzzftukmqa.

    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\complete-legacy-workflow-items.ps1

  1. Lists the items, read-only: open workflow items with every stage closed
     and every required post published (at least one publication).
  2. Stops unless you type the confirmation with the exact number listed.
  3. In ONE transaction completes exactly the listed item ids, each attributed
     to the item's coordinator (created_by). The usual triggers run: status
     history, completed_at, the "Workflow completed" notices. If any item fails
     (or anything changed since the listing), everything rolls back.
  4. Re-checks: none of the listed items is still open.
  Nothing is deleted. Publishing and verification records are not touched.
  Log: %USERPROFILE%\TaskManagement-Backups\prod-075\complete-legacy-<time>.log
#>
$ErrorActionPreference = "Continue"
$Ref = "xvendwapsifzzftukmqa"
$dir = Join-Path $env:USERPROFILE "TaskManagement-Backups\prod-075"
New-Item -ItemType Directory -Force $dir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$log = Join-Path $dir "complete-legacy-$stamp.log"
function Log([string]$m) { Write-Host $m; Add-Content -Path $log -Value $m -Encoding utf8 }
function Q([string]$sql) { $o = & psql -X -At -v ON_ERROR_STOP=1 -c $sql 2>&1; if ($LASTEXITCODE -ne 0) { throw "SQL failed: $o" }; return ($o -join "`n") }

$Candidates = @'
select t.id from public.tasks t
where t.parent_task_id is null and t.workflow_type <> 'NONE' and t.status not in ('COMPLETED', 'CANCELLED')
  and exists (select 1 from public.task_publications p where p.work_item_id = t.id)
  and not exists (select 1 from public.task_publications p where p.work_item_id = t.id and p.is_required and p.published_at is null)
  and not exists (select 1 from public.tasks c where c.parent_task_id = t.id and c.stage_kind is not null and c.status not in ('COMPLETED', 'CANCELLED'))
'@

foreach ($k in @("PGPASSWORD", "PGHOST", "PGUSER", "PGPORT", "PGDATABASE", "PGSERVICE", "PGOPTIONS")) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue }
$pgHost = Read-Host "Session pooler host for $Ref (e.g. aws-1-ap-south-1.pooler.supabase.com)"
if ($pgHost -notmatch '^[a-z0-9.-]+\.supabase\.com$') { Write-Host "That does not look like a Supabase pooler host -- nothing was done."; exit 1 }
$sec = Read-Host "PRODUCTION ($Ref) database password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
$env:PGHOST = $pgHost; $env:PGPORT = "5432"; $env:PGDATABASE = "postgres"
$env:PGUSER = "postgres.$Ref"; $env:PGSSLMODE = "require"; $env:PGAPPNAME = "complete-legacy-items"

try {
  Log "Complete legacy workflow items on $Ref at $(Get-Date -Format s)"
  $level = Q "select max(version) from supabase_migrations.schema_migrations"
  if ($level -lt "075") { Log "STOP: production must be at 075 or later (is $level). Nothing was changed."; exit 2 }

  # 1. List (read-only) ----------------------------------------------------------
  $ids = @((Q $Candidates) -split "`n" | Where-Object { $_ -match '^[0-9a-f-]{36}$' })
  if ($ids.Count -eq 0) { Log "No open items are waiting only for verification. Nothing to do."; exit 0 }
  $idList = ($ids | ForEach-Object { "'$_'" }) -join ","
  Log "Items to complete ($($ids.Count)):"
  $rows = Q @"
select t.id || ' | ' || t.title || ' | workspace: ' || coalesce(w.name, '-') || ' | coordinator: ' || coalesce(nullif(p.full_name, ''), p.email, '-')
       || ' (' || coalesce(p.role::text, '-') || case when p.is_active then '' else ', inactive' end || ')'
       || ' | posts published: ' || (select count(*) from public.task_publications x where x.work_item_id = t.id and x.published_at is not null)
       || '/' || (select count(*) from public.task_publications x where x.work_item_id = t.id)
from public.tasks t
left join public.projects pr on pr.id = t.project_id
left join public.workspaces w on w.id = pr.workspace_id
left join public.profiles p on p.id = t.created_by
where t.id in ($idList) order by t.created_at
"@
  foreach ($r in ($rows -split "`n")) { Log "  $r" }

  # 2. Confirm -------------------------------------------------------------------
  $phrase = "COMPLETE $($ids.Count) ITEMS"
  if ((Read-Host "Type exactly: $phrase") -ne $phrase) { Log "Not confirmed -- nothing was changed."; exit 1 }

  # 3. Complete exactly these ids, one transaction --------------------------------
  $sql = @"
set lock_timeout = '10s';
do `$`$
declare r record; n int := 0;
begin
  for r in select t.id, t.created_by from public.tasks t
           where t.id in ($idList) and t.id in ($Candidates)
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', r.created_by, 'role', 'authenticated')::text, true);
    update public.tasks set status = 'COMPLETED', progress = 100 where id = r.id;
    n := n + 1;
  end loop;
  if n <> $($ids.Count) then
    raise exception 'Expected $($ids.Count) items, found % still waiting -- nothing changed', n;
  end if;
end
`$`$;
"@
  $tmp = Join-Path $env:TEMP "complete-legacy-$stamp.sql"
  [IO.File]::WriteAllText($tmp, $sql, (New-Object Text.UTF8Encoding($false)))
  Log "== Completing"
  $out = & psql -X -v ON_ERROR_STOP=1 --single-transaction -f $tmp 2>&1 | Out-String
  $code = $LASTEXITCODE
  Remove-Item $tmp -ErrorAction SilentlyContinue
  if ($code -ne 0) { Log "FAILED (rolled back; nothing changed):`n$out"; exit 5 }

  # 4. Re-check --------------------------------------------------------------------
  $after = Q "select string_agg(t.title || ': ' || t.status::text || coalesce(' at ' || t.completed_at::text, ''), E'\n' order by t.created_at) from public.tasks t where t.id in ($idList)"
  foreach ($r in ($after -split "`n")) { Log "  $r" }
  $open = Q "select count(*) from public.tasks where id in ($idList) and status <> 'COMPLETED'"
  $notices = Q "select count(*) from public.notifications where task_id in ($idList) and title = 'Workflow completed' and created_at > now() - interval '10 minutes'"
  Log "Still open: $open | 'Workflow completed' notices sent: $notices"
  if ($open -ne "0") { Log "CHECK FAILED: some items are not completed (report this log)."; exit 7 }
  Log "DONE: $($ids.Count) items completed. Log: $log"
} finally { Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue }
