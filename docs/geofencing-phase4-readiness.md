# Geofencing: Phase 3 verification and Phase 4 readiness (2026-12-18)

Status: **not ready for enforcement.** Enforcement is off and locked; nothing in this document has been implemented.

## 1. Production release verification

| Check | Result | How |
|---|---|---|
| Production runs the Phase 3 merge | ✅ `538057a` (PR #32), Vercel production deployment 8658178461 "success" at 08:47 UTC | GitHub deployments API |
| Live domain serves that build | ✅ `taskmanager.likesandshares.com` and `channeliam-taskmanagement.vercel.app` serve identical static assets | `curl` of `/login` on both |
| 071 recorded exactly once | ✅ at apply time (runner verify: one `071` row); re-check with the observation script | `apply-production-071.ps1` log |
| New check-in interface | ✅ Super Admin sees "Super Admins oversee attendance and do not check in." instead of the check-in card | Browser, Super Admin |
| Hybrid weekday schedule | ✅ Selecting Hybrid on a profile shows "Hybrid remote days" Mon–Sat (Sunday, the weekly off, hidden) and "Save remote days". Not saved; page reloaded, arrangement still Office | Browser, Super Admin |
| Deployment errors | ✅ none in the deployment; ⚠ every page logs "An unknown error occurred when fetching the script" (PWA service worker in the built-in browser, present before Phase 3) | Console |

Not checked: Vercel runtime/function logs (no access from here).

## 2. Browser testing

| Role | Test | Result |
|---|---|---|
| Super Admin | Attendance oversight (Team attendance, 11 employees, today's statuses) | ✅ |
| Super Admin | Check-in unavailable | ✅ (UI); also refused by both RPCs (rehearsal) |
| Super Admin | Office location settings screen | ✅ renders; "No office yet"; policy Off / 50 m / 90 days. **Not saved** (no real coordinates) |
| Super Admin | Hybrid weekday configuration | ✅ renders; **not saved** |
| Employee (all 8 scenarios) | **Not run in the browser.** | Needs an employee login; I may not enter passwords on production, and each check-in creates a real attendance record (one per day). All 8 passed at the database level in the production rehearsal (18/18, rolled back). |
| Admin | **Not run.** | Same reason. |

Proposed controlled procedure (needs your approval and one cooperating employee per step; each creates that employee's real record for the day):
1. Office employee at the office, phone with precise location on → expect "Checked in at the office (N m away)".
2. Same employee type, location permission blocked → expect the warning toast; check-in still succeeds (not enforced).
3. Remote employee → no location prompt; "no location needed".
4. Hybrid employee on a remote weekday → no prompt; on an office day → prompt.
5. An approved WFH day, a company WFH day → no prompt.
6. Breaks and check-out as normal.
7. Admin: open Team attendance / reports; confirm the same visibility as before.
Then run the observation script (section 4) to confirm each attempt was recorded.

## 3. Office configuration (for the Super Admin)

The screen (Attendance settings → Office location) has: Office name, Latitude, Longitude, "Use my current position", Radius (25–1000 m, default 100), "Add office".

⚠ Latitude/Longitude show grey example values (12.971599, 77.594566, central Bengaluru). They are placeholders only, but easy to mistake for a saved value. Do not save them.

Steps:
1. Get the real coordinates of the office entrance or building centre: open the address in Google Maps, right-click the building → the first line is `latitude, longitude`. Use 6 decimals. Alternatively stand inside the office with a phone (precise location on) and press "Use my current position", only if the phone reports good accuracy.
2. Enter the actual office name.
3. Radius: start at **100 m**. Increase (150–200 m) only if the building is large or multi-storey, or if the observation shows genuine office check-ins failing at 100–200 m.
4. Add office. Confirm the panel shows the name, coordinates and radius.
5. Verify: run the observation script → `office|` line shows the same values; ask 2–3 office employees to check in normally next working day and confirm they come out `PASSED / INSIDE_RADIUS` with sensible distances.

## 4. Location audit observation

At 071's apply time there were **0** location checks. Every check-in on 18 Dec happened between 08:31 and 09:45 IST, before 071 (14:02 IST) and the new app (≈14:17 IST), so real data starts with the next working day (Sat 19 Dec; Saturday is a working day).

Read-only script (aggregates only; no employee coordinates):

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\release\observe-production-geofence.ps1
```

It reports: 071 row count; policy (enforcement, 50 m, 90 days, lock); the retention cron job and its last run; coordinates older than retention; office(s); each active employee's current arrangement (by employee code, "default" when no row) and hybrid days; location checks by outcome / reason / work mode with counts, coordinate counts, accuracy and distance ranges; refused/bypassed checks holding coordinates (must be 0); passed checks without coordinates; sessions with coordinates but not PASSED (must be 0); audit entries holding coordinates (must be 0); sessions since 071 without a location status (must be 0); Super Admin sessions since 071 (must be 0); open and over-long sessions; upcoming approved/company WFH and holidays.

Already verified (production rehearsal, rolled back): passed, outside, remote, hybrid office/remote day, approved WFH, pending WFH not bypassing, company WFH, permission denied, accuracy 120 m rejected; coordinates only on the passed check; no coordinates in the audit log; enforcement off.

## 5. Phase 4 readiness

| # | Item | Status |
|---|---|---|
| 1 | Office coordinates configured and verified | ❌ No office. **Blocker** |
| 2 | Radius validated | ❌ Needs real check-ins against the real office. **Blocker** |
| 3 | OFFICE employees classified | ⏳ Run observation; most are "default OFFICE" (Achyuth: explicit Office) |
| 4 | REMOTE employees classified | ⏳ Same; HR must confirm who is remote |
| 5 | HYBRID schedules configured | ⏳ 0 schedules exist; any HYBRID employee without days is treated as office every day |
| 6 | Individual WFH integration | ✅ DB rehearsal; ⏳ not yet seen live |
| 7 | Company-wide WFH | ✅ DB rehearsal; ⏳ not yet seen live |
| 8 | Holidays and weekly offs | ⚠ No special rule: an OFFICE employee checking in on a holiday/Sunday is geofenced like any day. Day classification unchanged. Decide if that is wanted. pgTAP holiday tests not run |
| 9 | Super Admin check-in blocked | ✅ UI and both RPCs |
| 10 | Location audit | ✅ rehearsal; ⏳ no live attempts yet |
| 11 | No critical production errors | ✅ deployment; ⚠ runtime logs not checked; service-worker console error (pre-existing) |
| 12 | Existing workflows unaffected | ✅ check-out/break RPCs byte-identical, snapshot and data unchanged at apply; Team attendance works. ⏳ employee/admin browser pass not run |

### Unresolved issues

1. No office location (blocker).
2. No live location data yet; accuracy at 50 m is untested on real devices. **Desktop/laptop browsers usually report Wi-Fi accuracy of 50–1500 m**, so office staff on PCs would be refused under enforcement. Need ≥ 1–2 weeks of observation to see the accuracy distribution by device.
3. Employee and Admin browser tests not run (need cooperating accounts; real records).
4. pgTAP suite never run since 069 (Docker down), including `attendance_gps_check_in.test.sql` and the existing attendance tests against the new wrapper.
5. Refusal message is generic ("Your location could not be confirmed for check-in."); under enforcement employees need the reason (outside by N m / accuracy / permission) and what to do.
6. No same-day recovery for a wrongly refused employee other than changing their arrangement or recording WFH. There is no Super Admin "check in on behalf" tool.
7. Old 1-argument `attendance_check_in(uuid)` is still granted; the app no longer calls it (searched `src/`). Under enforcement it would refuse OFFICE employees (no location), so it is safe, but it should be removed.
8. Commit `a28f440` (order-independent rehearsal check + `rehearse-production-071.ps1`) and `scripts/release/check-foreign-keys.sql` are not in `main`; the release runners depend on the latter.
9. Next.js reported a known security advisory during the build (upgrade not done).
10. Data: a Super Admin session from 16 Dec 15:33 closed 18 Dec 09:10 (41h 37m), from before Phase 3; there is no automatic check-out for forgotten sessions.
11. Example coordinates shown as placeholders on the office form (see section 3).

## 6. Phase 4 proposal: controlled enforcement

### 6.1 Principles
- Enforcement is a **Super Admin switch with an instant off**, not a migration flip. Turning it off must never need a deployment.
- Refusals are recorded (already true: the location check is logged before the session insert and survives a refusal).
- One release at a time: migration first (switch stays off), then app, then a separate decision to switch on.

### 6.2 Migration 072 (enforcement switch, still OFF when applied)
1. `alter table hr_geofence_policy drop constraint hr_geofence_policy_enforcement_disabled;` and add `enforcement_enabled_at timestamptz`, `enforcement_enabled_by uuid`.
2. `public.hr_set_geofence_enforcement(p_enabled boolean, p_reason text) returns jsonb`, Super Admin only, advisory-locked:
   - **On** requires: exactly one active office; radius 25–1000; `gps_accuracy_max_m` set; reason given. Otherwise 22023 with the missing item.
   - **Off** always allowed (kill switch).
   - Audits `GEOFENCE_ENFORCEMENT_ENABLED` / `GEOFENCE_ENFORCEMENT_DISABLED` (add to the audit-action CHECK) with before/after and reason.
3. Trigger on `hr_geofence_policy` blocking `enforcement_enabled = true` unless set through that function (transaction-local flag), so a direct update cannot bypass the preconditions.
4. Guard on `hr_office_locations`: while enforcement is on, deactivating the last active office is refused (or automatically switches enforcement off, audited). Choose one; recommended: refuse.
5. `attendance_check_in_with_location`: no logic change needed (`v_refused` already uses the policy). Add the specific `message` per reason for `LOCATION_REFUSED`.
6. Drop the 1-argument `attendance_check_in(uuid)` (no caller in the app) and update the six existing pgTAP files that call it (attendance_core, attendance_breaks, attendance_geofence_foundation, attendance_gps_check_in, company_admin, employee_lifecycle). Done in Phase 4 (072).
7. Optional, decide first: `gps_accuracy_max_m` tuning (e.g. 100 m) based on observation; a holiday/weekly-off rule if check-ins on those days should not be geofenced.

Rollback `072.down.sql`: switch off, drop the function/trigger/guard and columns, restore the lock constraint `NOT VALID` then validate (the row is off), restore the 1-argument function from 071, restore 071's audit list.

### 6.3 App changes (same PR)
- Super Admin: enforcement card on Attendance settings showing state, preconditions (office, radius, accuracy), "Turn on" (requires reason and typed confirmation) and an always-visible "Turn off".
- Check-in card: when enforced and refused, show the reason and the fix (move closer / turn on precise location / allow location in browser settings), a "Try again" button, and the distance and accuracy.
- Requirement banner: "Location required today" when enforced.

### 6.4 Backups and release
Same runner pattern as 069–071: confirmation phrase, pre-flight at 071 (policy off, lock present, audit list = 071's, 1-argument function = 071 wrapper), commit pinning, snapshot and data fingerprint, `pg_dump` verified with `pg_restore --list`, single transaction, verification, rehearsal always rolled back (switch on inside the transaction; office inside/outside/accuracy/permission refused; remote/WFH/company WFH/hybrid remote still allowed; Super Admin still blocked; refused attempt persisted with no coordinates and `enforced = true`; kill switch works; preconditions refuse with no office).

### 6.5 Role-based test plan
- Database: pgTAP for every refusal reason, bypass, kill switch, preconditions, direct-update bypass attempt, last-office guard; existing attendance/break/leave tests (Docker required).
- Super Admin (browser): switch shows "Off"; cannot turn on with no office; turn on/off with reason; audit entries visible.
- Employee (cooperating accounts, after switch-on, on a working day): office inside → checked in; outside → refused with distance; permission blocked → refused with instructions; low accuracy → refused; remote / hybrid remote day / approved WFH / company WFH → allowed with no prompt; refused then retry inside → checked in; breaks and check-out normal.
- Admin: visibility unchanged.

### 6.6 Monitoring and recovery
- Daily for the first two weeks: observation script; refusal count by reason and employee; accuracy ranges; any OFFICE employee refused on consecutive days.
- Thresholds to switch off immediately: any employee unable to check in from inside the office; refusals > 10 % of office check-ins on a day; any error other than location refusals.
- Recovery for one employee: Super Admin records WFH for the day or sets the arrangement to Remote (both audited); then fix the cause.
- Full recovery: "Turn off" (instant); no deploy. Migration rollback only if the switch itself is faulty.

### 6.7 Safe activation sequence
1. Configure the real office (section 3) and verify it.
2. Confirm each employee's arrangement and hybrid days with HR; fix in the profiles.
3. Observe (enforcement off) for 1–2 weeks, from the next working day: check accuracy by device and distances of genuine office check-ins; adjust radius / accuracy limit.
4. Run the pgTAP suite (Docker) and the controlled employee/admin browser pass on 071.
5. Build 072 + app on a branch; review; apply 072 with the runner (switch stays off); merge and deploy the app.
6. Announce to employees (phones with precise location, allow location for the site).
7. Turn on with a reason on a normal working morning with HR present; watch the first hour; keep "Turn off" ready.
8. Daily monitoring for two weeks, then weekly.
