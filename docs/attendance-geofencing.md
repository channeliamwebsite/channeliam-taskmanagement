# Attendance geofencing

Check-in can require the employee to be at the office. It is rolled out in phases; **enforcement is off** until Phase 4.

| Phase | Migration | What it does | State |
|---|---|---|---|
| 1 | 069 | Policy (50 m accuracy, 90-day retention, enforcement locked off), office table, work arrangements, location-check log | Live |
| 2 | 070 | Super Admin settings screens, company-wide work-from-home days | Live |
| 3 | 071 | GPS at check-in, **recorded only**; hybrid weekday schedule; Super Admin cannot check in | This change |
| 4 | — | Drop the enforcement lock and the old 1-argument check-in; refuse failed checks | Not started |

## Rules (decided by the database, never by the browser)

Checked in this order by `private.check_in_location_rule`:

1. **REMOTE** arrangement: anywhere, no GPS asked.
2. **Approved individual WFH** (leave type WFH, status APPROVED): anywhere. Pending, rejected or cancelled WFH does not count.
3. **Company-wide WFH day** (`hr_company_wfh_days`, active): anywhere.
4. **HYBRID** on a scheduled remote weekday (`hr_hybrid_remote_days`): anywhere. Unlisted weekdays are office days.
5. Otherwise (OFFICE, HYBRID office day, also on holidays and weekly offs): location needed, accuracy ≤ 50 m, great-circle distance to the active office ≤ its radius (default 100 m).

Super Admins oversee attendance and cannot check in (both check-in functions refuse them).

## What the browser sends

`attendance_check_in_with_location(workspace, latitude, longitude, accuracy_m, location_error)`: the raw reading from one `getCurrentPosition` call made when the person presses **Check in**, or why there is none (`PERMISSION_DENIED`, `POSITION_UNAVAILABLE`, `TIMEOUT`, `UNSUPPORTED`). There is no "inside the office" input. No continuous tracking.

## What is stored

- `attendance_location_checks`: one row per attempt that reaches the location step, with `outcome`, `reason`, accuracy and distance. Written before the session insert and never rolled back by a refusal.
- Coordinates are stored **only for a passed check** (and on its session). Failed, refused, denied and bypassed attempts keep no coordinates.
- The audit log (`attendance_audit_log`) never holds coordinates.
- A daily job clears stored coordinates after 90 days; outcomes, reasons and distances stay.

## Limitation: GPS can be spoofed

Browser geolocation comes from the device. Developer tools, mock-location apps and emulators can report any position, and a web page cannot detect this. The location check raises the effort needed and leaves an audit trail (outcome, reason, accuracy, distance per attempt); it does **not** prove where a person is. Treat repeated unusual patterns (for example identical coordinates every day, or accuracy that is always exactly the same) as a reason to ask, not as proof.

## Releasing

Each migration ships DB-first with `scripts/release/apply-production-0NN.ps1` (backup, single transaction, verification, always-rolled-back rehearsal), then the app is merged to `main` (which deploys to production).
