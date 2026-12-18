# Attendance geofencing

Check-in can require the employee to be at the office. It is rolled out in phases. **Enforcement is off** until a Super Admin switches it on (Phase 4, 072); applying or deploying anything never switches it on.

| Phase | Migration | What it does | State |
|---|---|---|---|
| 1 | 069 | Policy (50 m accuracy, 90-day retention, enforcement locked off), office table, work arrangements, location-check log | Live |
| 2 | 070 | Super Admin settings screens, company-wide work-from-home days | Live |
| 3 | 071 | GPS at check-in, **recorded only**; hybrid weekday schedule; Super Admin cannot check in | Live |
| 4 | 072 | Super Admin enforcement switch (reason, history, emergency off); refusal screen; old 1-argument check-in dropped | Built, not applied |

## Rules (decided by the database, never by the browser)

Checked in this order by `private.check_in_location_rule`:

1. **REMOTE** arrangement: anywhere, no GPS asked.
2. **Approved individual WFH** (leave type WFH, status APPROVED): anywhere. Pending, rejected or cancelled WFH does not count.
3. **Company-wide WFH day** (`hr_company_wfh_days`, active): anywhere.
4. **HYBRID** on a scheduled remote weekday (`hr_hybrid_remote_days`): anywhere. Unlisted weekdays are office days.
5. Otherwise (OFFICE, HYBRID office day, also on holidays and weekly offs): location needed, accuracy ≤ 50 m, great-circle distance to the active office ≤ its radius (default 100 m).

Super Admins oversee attendance and cannot check in.

When enforcement is **off**, every check-in succeeds and the outcome is only recorded. When it is **on**, a check that is not PASSED or a bypass (outside the radius, accuracy worse than 50 m, permission denied, no location, no office) is **refused**: no session is created, the attempt is stored without coordinates, and the employee sees why and a **Try again** button. Retrying is safe: one session per day still holds.

## The switch (072)

- Only `public.hr_set_geofence_enforcement(enabled, reason)` changes it, and only for a Super Admin (Admins, employees: 42501). Turning **on** needs an active office (radius 25–1000 m) and a reason of 5–500 characters. Turning **off** needs no reason and works at once, without a deployment (the emergency switch); records and history are kept.
- A trigger (`guard_geofence_policy`) refuses any other write to the enforcement columns and any delete of the policy row, even by the table owner. It replaced 069's lock constraint in the same transaction.
- Every change goes to `hr_geofence_enforcement_changes` (append-only: who, when, why, office, radius, accuracy) and to the audit log (`GEOFENCE_ENFORCEMENT_ENABLED` / `_DISABLED`). The policy row keeps the latest who/when/why.
- While on, the last active office cannot be deactivated (clear error from `hr_set_office_location_active`; a deferred constraint trigger catches every other path). Replacing the office with a new one is allowed; old offices stay as history.
- `/hr/attendance-settings` shows the state, office and radius, last change, history, a confirmation with the required reason and the agreed warning, and **Turn off now (emergency)**. Opening the page or saving the office never changes enforcement.

## What the browser sends

`attendance_check_in_with_location(workspace, latitude, longitude, accuracy_m, location_error)` (the only check-in since 072): the raw reading from one `getCurrentPosition` call made when the person presses **Check in**, or why there is none (`PERMISSION_DENIED`, `POSITION_UNAVAILABLE`, `TIMEOUT`, `UNSUPPORTED`). There is no "inside the office" input. No continuous tracking.

## What is stored

- `attendance_location_checks`: one row per attempt that reaches the location step, with `outcome`, `reason`, accuracy and distance. Written before the session insert and never rolled back by a refusal.
- Coordinates are stored **only for a passed check** (and on its session). Failed, refused, denied and bypassed attempts keep no coordinates.
- The audit log (`attendance_audit_log`) never holds coordinates.
- A daily job clears stored coordinates after 90 days; outcomes, reasons and distances stay.

## Limitation: GPS can be spoofed

Browser geolocation comes from the device. Developer tools, mock-location apps and emulators can report any position, and a web page cannot detect this. The location check raises the effort needed and leaves an audit trail (outcome, reason, accuracy, distance per attempt); it does **not** prove where a person is. Treat repeated unusual patterns (for example identical coordinates every day, or accuracy that is always exactly the same) as a reason to ask, not as proof.

## Releasing

Each migration ships DB-first with `scripts/release/apply-production-0NN.ps1` (backup, single transaction, verification, always-rolled-back rehearsal), then the app is merged to `main` (which deploys to production). Phase 4 release and activation steps: `docs/geofencing-phase4-release.md`.
