# Geofencing Phase 4 — release and activation

Phase 4 adds the Super Admin **enforcement switch** (migration 072) and the employee refusal screen.
**Applying 072 and deploying the app leave enforcement OFF.** Turning it on is a separate, later step
(Stage D) taken by a Super Admin in the app, with HR present.

Stages: **A** implement (enforcement off) → **B** validate → **C** release (approval needed) → **D** activate (final approval, HR present).
The 19 Dec 2026 target does not override any check below.

## What 072 changes

| Object | Change |
|---|---|
| `hr_geofence_policy` | + `enforcement_changed_at/by`, `enforcement_reason`; 069's lock constraint replaced by trigger `guard_geofence_policy` (enforcement columns change only through the switch; the row cannot be deleted) |
| `hr_geofence_enforcement_changes` | New, append-only history (Super Admin read; no direct writes) |
| `geofence_office_required` | Deferred constraint triggers: enforcement on ⇒ an active office at commit |
| `hr_set_geofence_enforcement(enabled, reason)` | New RPC, Super Admin only; on needs office + 5–500 char reason; off always allowed; idempotent; audited |
| `hr_set_office_location_active` | Refuses to deactivate the last active office while enforcement is on |
| `attendance_check_in_with_location` | Same rules and outcomes; refusals carry a reason-specific message and accuracy figures |
| `attendance_check_in(uuid)` | **Dropped** (no caller in the app since Phase 3; the runner proves nothing in the DB calls it) |
| Audit actions | + `GEOFENCE_ENFORCEMENT_ENABLED`, `GEOFENCE_ENFORCEMENT_DISABLED` |

Unchanged: check-out, breaks, leave, holidays, Sunday weekly off, Saturday working day, arrangements, hybrid days, company WFH, 50 m accuracy, 90-day retention.

Rollback: `supabase/rollbacks/072_geofence_enforcement_control.down.sql` (one transaction, after deploying an app that does not call the switch — the Phase 3 app is such an app). It switches enforcement off first, then restores 069's lock and 071's functions. It drops the history table (the audit log keeps every change).

## Stage C — release (each step needs its own approval)

1. Push `feat/geofencing-phase4`, open the PR, review. Do **not** merge yet (merging deploys).
2. Apply 072 (the user runs it; the password is typed hidden and never shared):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\apply-production-072.ps1
   ```

   It stops on any drift: wrong project, file differs from the pinned commit, level not 071, 072 objects present,
   anything still calling `attendance_check_in(uuid)`, audit list not 071's, enforcement not off/locked/50 m/90 days,
   missing foreign keys. Then: verified `pg_dump` backup → single transaction → verification (enforcement **OFF**) →
   rehearsal (enforcement switched on and off **inside a rolled-back transaction only**, emergency disable verified) →
   checks enforcement is still OFF and nothing survived.
   Logs and backup: `%USERPROFILE%\TaskManagement-Backups\prod-072\`.
3. Merge the PR (Vercel deploys). Check `/hr/attendance-settings` shows **Enforcement is OFF** and an employee check-in still works.

## Stage D — activation (final approval; HR present)

Before: announce to staff; confirm office pin/radius on site with two or three phones (see the 50 m note below);
confirm every employee's arrangement (production: OFFICE 7, REMOTE 3, HYBRID 0); pick a time outside check-in rush.

1. Super Admin → **Attendance settings** → **Turn on enforcement** → enter the reason → **Turn on**.
2. One OFFICE employee checks in at the office (should pass); one checks in away from it (should be refused with a clear message, no session).
3. Watch the first morning: refused attempts are in `attendance_location_checks` (`enforced = true`, `session_id` null).

**Emergency disable**: Super Admin → **Turn off now (emergency)** → **Turn off**. Takes effect for the next check-in; no deployment; nothing is deleted.
If the app is unreachable, a Super Admin session is needed for the RPC; as a last resort the DB owner can run, in one transaction:
`select set_config('app.geofence_enforcement_change','audited',true); update public.hr_geofence_policy set enforcement_enabled = false, enforcement_changed_at = now(), enforcement_reason = 'Emergency: <why>' where id;`
(and record it in `hr_geofence_enforcement_changes` / tell HR). Prefer the app.

## Section 9 review (not bundled into 072)

| Item | Impact | Action |
|---|---|---|
| 50 m accuracy threshold unvalidated on real phones | Indoor phones/laptops often report 20–100 m: valid staff could be refused | Before Stage D, test at the office with the phones staff use (refused attempts record accuracy). The limit is data (`gps_accuracy_max_m`), changeable without code, but there is no UI/RPC for it yet |
| Browser tests incomplete | Employee refusal screen and Admin views not yet seen in a browser with real accounts | Needs cooperating employee/admin accounts; Claude must not enter production passwords |
| DB suite had not run since 069 | It had been broken since 071 (audit rows from location checks; `format('%s', boolean)` prints `t`) | Fixed in this branch for the geofencing files; unrelated pre-existing failures listed in the release report |
| 41 h Super Admin session (Dec 16–18) | Since 071 SAs cannot check in, but that open session remains and can only be closed by check-out | Ask the SA to check out (no migration); do not edit attendance records |
| No auto check-out | Forgotten check-outs inflate hours and block the next check-in until closed (unchanged since 033; check-out has no location rule, so enforcement does not make this worse) | Separate feature; not in 072 |
| Next.js security advisory | Production runs an affected Next.js version | Separate upgrade PR (`next upgrade --agent=security`), tested on its own |
| Console script-fetch error | Seen in the browser during Phase 3 checks; not traced to geofencing | Investigate separately |
| a28f440 and `check-foreign-keys.sql` not in main | Runners need `check-foreign-keys.sql`; the 071 rehearsal fix | Both are included in this branch (cherry-picked) and land with Phase 4 |
