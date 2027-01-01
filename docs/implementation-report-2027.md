# Task Manager 2027: implementation report

Date: 31 December 2026. Branch: `feat/simplify-2027`, based on the code that is live today.
**Not merged or deployed to production. The production database has not been touched.**

## 1. What must happen before employees can use this

1. Rehearse and apply migration 078 to production (`scripts/release/rehearse-production-078.ps1`, then `apply-production-078.ps1`).
2. Only then deploy this version of the app. The app that is live now keeps working after 078, so there can be a gap between the two steps.
3. Sign in once as each role on the deployed preview and go through section 6.

## 2. What was found

| Area | Finding |
|---|---|
| Time | Times were shown in mixed 12- and 24-hour formats. Some typed times were read in the browser's timezone. Some dates were cut from the UTC timestamp, which gives the previous day between midnight and 5:30 AM. |
| Priority | The priority clock started when a task was created, even if it was planned for weeks later. |
| Calendar | Fixed-width columns overlapped and scrolled sideways. It loaded different tasks from My Day. Operational Managers had no link to it. |
| Publishing | The database no longer required verification (migration 075), but the screens still showed review steps and asked for platforms one at a time. |
| Reports | Submission times were stored, but the reporting manager was not recorded and managers had no overview. |
| Navigation | Task Board, a List/Board/Calendar switch and several differently named links led to the same tasks. |

## 3. What changed

### Time (highest priority)
- One company timezone, Asia/Kolkata, and one format: `Jan 6, 9:11 AM`. The year appears when it is not the current year.
- Typed dates and times always mean company time, whatever timezone the computer uses. Timestamps are still stored in UTC.
- Date-only values (due, scheduled, report date) are never converted, so they cannot move by a day.

### Priority, due date and SLA
- Both are optional, with no default. Existing priorities are unchanged. Tasks without a priority sort last and have no target time.
- The priority clock starts at 9:00 AM on the scheduled day, or at the task's own scheduled time. A task added during or after its scheduled day starts when it was added.
- This applies to existing tasks too, so some targets shown today will move later.

### Calendar
- Rebuilt month, week and day views, with today marked and one colour each for scheduled, due, overdue and finished.
- Busy days show three tasks and "+N more". Clicking a task shows its status, priority, dates, people and an "Open task" button.
- On phones the month is a compact grid with the chosen day's tasks below; the week is a list.
- It shows the same tasks as My Day and My Tasks. Finished tasks are hidden unless chosen in the filter.

### News and publishing
- Nobody's approval is needed. Submitting a step passes the work on immediately.
- Text and images are submitted together and can be edited afterwards; the history keeps each revision.
- Platforms are chosen on one screen, several at once. Several can be marked published together. Post links are optional.
- Each platform reads Pending, In progress or Published.

### Daily reports
- Managers get a "Team submissions" list: employee, report date, morning and evening submission date and time, reporting manager and status.
- The server sets the submission time. Employees cannot change it.
- The reporting manager is recorded at submission. Older reports have none recorded, so the current manager is shown for them.

### Navigation and completed tasks
- Task Board is removed (the view only, no data). Old board links open the list.
- Menus are grouped by daily work, team, publishing, clients and account. The Super Admin menu and Inbox are unchanged.
- Completed tasks leave the active lists. My Day keeps today's in a folded "Completed today" section. **Nothing is deleted.**
- On the dashboard, "Awaiting your review / Approve" is now "Ready to complete / Mark complete". Leave approval is unchanged.

### Database: migration 078
Makes priority optional, records the reporting manager on new reports, adds the submission list and uses company time for the default report date. It changes no existing rows. The rollback refuses to run while tasks without a priority exist, so no data is lost.

## 4. Recurring tasks that were in My Tasks but not My Day

This was already fixed by migration 077, live since 29 December. The causes were a missing scheduled job, a UTC date and tasks being created seven days ahead. The 37 recurring-task checks pass together with 078.
**Not confirmed:** whether the 7:00 AM job has actually run in production since then.

## 5. Test results

| Check | Result |
|---|---|
| Production build | Passes |
| Lint, type check | Clean |
| Unit tests | 418 of 418 pass (15 more than before) |
| Migration 078 | Its 25 checks pass; the rollback restores the previous structure exactly |
| All 54 database test files, before and after 078 | No test got worse, apart from one that relied on the old automatic priority; that test was updated and passes |
| Release scripts | Rehearsal and apply both ran successfully on local copies of the database. Not yet run against production. |
| Browser: calendar, platform picker, publishing, text and image form, task form, submission list, menu | Checked with sample data at desktop and phone size. Two layout faults were found and fixed. |

31 of the 54 database test files do not pass completely on this computer, with or without 078, because the local database lacks parts of Supabase. They show that 078 changed nothing there; they do not prove those areas correct.

## 6. Not tested

**No role has been tested signed in.** That needs a running Supabase. Docker Desktop failed to start here, and there is no staging database. Permissions were checked only by the database tests. Before go-live, check these with a real account for each role:

- [ ] Employee: create a task without priority or due date, complete it, submit both daily reports, submit text with an image and edit it.
- [ ] Operational Manager: assign and reassign a task, open Team submissions and the calendar for the whole team.
- [ ] Admin: see their own team's tasks and submissions, create a news item for several platforms and mark it published.
- [ ] Super Admin: dashboard, Inbox and notifications, report comparison. Everything stays read-only.
- [ ] Notifications arrive and show the right time.

## 7. Decisions for you

1. **Four scheduled jobs are missing in production** (lost in the 9 December database move): daily task reminders, automatic morning reports, client reports and evening report reminders. Reminders will not go out until they are restored. Which ones do you want back?
2. **Operational Managers can see submission times for the whole company**, not only their direct reports. They cannot read the content.
3. **How long should completed tasks be kept?** Nothing is deleted until you decide.
4. **The working day is assumed to start at 9:00 AM** for the priority clock.

## 8. Security updates

Next.js 16.4.2 has several published advisories rated moderate; the fix is a newer 16.x version (16.5.3 is current). The package check lists 21 advisories in total: 1 critical, 8 high and 12 moderate, mostly in packages that other packages bring in. The upgrade is not part of this change, because it needs its own testing.
