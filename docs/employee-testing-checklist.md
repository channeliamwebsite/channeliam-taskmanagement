# Employee testing checklist

For the first round of employee testing of Task Management (workflow stages,
publishing, mobile app). Test on **staging only** with the QA account for your
role. Do not use real client content.

**How to report a problem:** note the step number, your role, the device
(e.g. "Android, Chrome", "iPhone, installed app", "Windows, Edge"), what you
expected and what happened. A screenshot helps. Send it to the testing
coordinator (or log it under **Bug Reports** if you are a Super Admin).

Tick each box as you go. "N/A" is fine for steps your role cannot do.

---

## 0. Before you start (everyone)

- [ ] You have the staging link and your QA sign-in from the coordinator.
- [ ] You know your role: **Super Admin**, **Operational Manager**, **Admin** or **Individual**.
- [ ] You will test on **one computer** (Chrome or Edge) **and one phone** (Android Chrome or iPhone Safari).

---

## 1. Install the app (everyone)

### Windows (Chrome or Edge)
- [ ] 1.1 Open the staging link and sign in.
- [ ] 1.2 Click the **install icon** at the right end of the address bar (a monitor with a down arrow), or browser menu → **Install Channel I'm | Task Management** (Edge: *Apps → Install this site as an app*).
- [ ] 1.3 The app opens in its **own window** without browser tabs, with the red Channel I'm title bar and logo.
- [ ] 1.4 Right-click its taskbar icon → **Pin to taskbar**. Close it, reopen it from the taskbar: it opens on **My Day** (Super Admin: lands on Dashboard) and you are still signed in.

### Android (Chrome)
- [ ] 1.5 Open the staging link in Chrome and sign in.
- [ ] 1.6 Menu (⋮) → **Install app** (or **Add to Home screen → Install**).
- [ ] 1.7 The **Channel I'm** icon appears on the home screen. Opening it shows a short splash (logo on white), then the app **full screen without the address bar**.
- [ ] 1.8 Long-press the icon: shortcuts **My Day / My Tasks / Workflow / Inbox** appear and work.

### iPhone (Safari)
- [ ] 1.9 Open the staging link **in Safari** and sign in.
- [ ] 1.10 Share button → **Add to Home Screen** → Add. The **Channel I'm** icon appears.
- [ ] 1.11 Opening it shows the app **without Safari's address bar**. Sign in again if asked (iPhone keeps home-screen apps' sign-in separate from Safari).

### Offline behaviour (any device)
- [ ] 1.12 With the installed app open, turn on airplane mode and open another page: you see **"You're offline"** (not a browser error). Turn the network back on: the page reloads by itself or with **Try again**.

---

## 2. Sign in and find your way around (everyone)

- [ ] 2.1 Sign in. Wrong password shows a clear error; **Forgot password** sends a reset email.
- [ ] 2.2 You land on your home page: **My Day** (Super Admin: **Dashboard**).
- [ ] 2.3 Computer: the left sidebar shows only the pages for your role. Phone: the **bottom bar** shows your four main pages and **Menu**; **Menu** opens the full list.
- [ ] 2.4 Every link in the menu opens without an error page.
- [ ] 2.5 The search box at the top finds a task by part of its title.
- [ ] 2.6 The bell shows notifications; clicking one opens the right task. **Inbox** lists them all.
- [ ] 2.7 Account menu (your avatar): switch light/dark theme, open Settings, **Sign out** works.

---

## 3. Individual

- [ ] 3.1 **Find assigned work:** My Day shows *Today's tasks*, *Carried forward*, *In progress* and *Tomorrow's priorities*. My Tasks lists everything assigned to you, across every client.
- [ ] 3.2 **Filters:** on My Tasks, filter by status, priority and client; switch between **List** and **Board**.
- [ ] 3.3 **Create a personal task:** My Day → **Add my task** (or My Tasks → **New task**). Give it a title, schedule it for today, save. It appears under *Today's tasks*.
- [ ] 3.4 **Update progress:** open the task → move the progress slider and save; add a comment; attach a small file (image or PDF).
- [ ] 3.5 **Change status** from the list's status menu (To do → In progress). On the Board, on a phone, change it with the status menu on the card; on a computer, drag the card.
- [ ] 3.6 **Timer:** start and stop the timer on a task (if shown); the time is recorded.
- [ ] 3.7 **Workflow stages:** **My Workflow** lists your writing / creative / publishing stages with client and due date.
- [ ] 3.8 **Submit for review:** on a stage, **Start**, do the work, then **Submit**. Status becomes *In review*; you cannot mark it *Completed* yourself.
- [ ] 3.9 **Handle revisions:** when a reviewer clicks *Request changes*, the stage comes back to you marked *changes requested* (and in your notifications). Fix, then **Submit** again.
- [ ] 3.10 **Publishing task:** for a publishing stage, click **Mark published**, paste the live link, **Record publishing**. Someone else verifies it — you cannot verify your own.
- [ ] 3.11 **Work across clients:** tasks from different clients show the client name; you never see tasks of colleagues that are not shared with you.
- [ ] 3.12 **Daily Updates:** submit today's update.
- [ ] 3.13 **Attendance / Leave:** check in and out; apply for a leave or WFH day and see it as *Pending*.

---

## 4. Admin (heads a department workspace)

Everything in section 3 for your own tasks, plus:

- [ ] 4.1 **Assign a task:** My Tasks → **New task** → choose one or more team members → save. It shows up in their My Tasks (ask them, or check **Team Progress**).
- [ ] 4.2 **Team Progress** shows each member's tasks today and what is overdue.
- [ ] 4.3 **News workflow:** Workflow → **News** → **New item**: client/project, title, writer, creative designer, publishing destinations (Website / Instagram / Facebook). The item appears under *Received*.
- [ ] 4.4 **Creative workflow:** Workflow → **Creative** → **New item**; check its stages.
- [ ] 4.5 **Review a stage:** open an item submitted for approval → **Approve**, or **Request changes** (it goes back to the owner with *changes requested*).
- [ ] 4.6 After the last production stage is approved: **Hand over to publishing** creates the publishing tasks.
- [ ] 4.7 **Publishing queue:** see Planned / Scheduled / Overdue / Awaiting verification / Verified per destination. **Verify** a post someone else published (you cannot verify your own).
- [ ] 4.8 The item reaches **Done** only when every required destination is verified.
- [ ] 4.9 **Turnaround** shows times for finished items.
- [ ] 4.10 **Attendance / Leave** for your team look right.
- [ ] 4.11 You **cannot** see or change another department's workspace tasks unless you were added as a collaborator.

---

## 5. Operational Manager (company-wide over departments)

Everything in section 3 for your own tasks, plus:

- [ ] 5.1 **Tasks** (company-wide) lists work from every department; filter by department/client.
- [ ] 5.2 **Task Board** (company-wide): change a status from a card.
- [ ] 5.3 **Assign** a task to someone in any department.
- [ ] 5.4 **Workflow:** create a News and a Creative item in a department; approve / request changes on stages.
- [ ] 5.5 **Project collaborators:** open a project → add a collaborator from another department; they can now see that project's tasks. Remove them again.
- [ ] 5.6 **Publishing queue:** verify a publication; hand over an approved item to publishing.
- [ ] 5.7 **Team Today** and **Dashboard** show company-wide figures.
- [ ] 5.8 You do **not** see HR pages (Employee profiles, Team Attendance, Monthly Reports).

---

## 6. Super Admin (company-wide, read-only for operations)

- [ ] 6.1 **Dashboard** loads with company-wide figures; cards stack neatly on a phone.
- [ ] 6.2 **Team Today**, **Workflow** (News / Creative / Digital) and **Publishing Queue** show every department.
- [ ] 6.3 **Read-only check:** you see no *New task*, *Approve*, *Request changes*, *Mark published* or *Verify* buttons, and status menus are disabled. (Report any you find.)
- [ ] 6.4 **Clients / Projects / Client Reports** open and export.
- [ ] 6.5 **HR:** Team Attendance, Leave Applications (approve / reject a test request), Employee Profile, Public Holidays, Monthly Reports.
- [ ] 6.6 **Employees:** the directory lists everyone with role and department.
- [ ] 6.7 **Bug Reports:** testers' reports are visible.

---

## 7. Mobile usability (everyone, on the phone)

- [ ] 7.1 No page needs sideways scrolling, except the task **Board** (swipe between columns).
- [ ] 7.2 Buttons, status menus and menu links are easy to tap without hitting the wrong one.
- [ ] 7.3 Text is readable without zooming; tapping a text box does **not** zoom the page (iPhone).
- [ ] 7.4 The bottom bar never covers buttons or the last item of a list; toasts ("Status changed…") appear above it.
- [ ] 7.5 New task and New item forms fit the screen and scroll; the keyboard does not hide the Save button.
- [ ] 7.6 Task details: title, status, progress, comments, attachments and timer are all reachable by scrolling.
- [ ] 7.7 Rotate the phone: the layout adapts.
- [ ] 7.8 On a slow connection (e.g. mobile data with weak signal) pages show a loading skeleton, then content; a status change shows immediately and stays after a refresh.

---

## 8. Sign-off

| Role | Tester | Computer + browser | Phone + browser | Date | All steps passed? | Problems reported |
|------|--------|--------------------|-----------------|------|-------------------|-------------------|
| Super Admin | | | | | | |
| Operational Manager | | | | | | |
| Admin | | | | | | |
| Individual | | | | | | |
