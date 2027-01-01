import { AlertTriangle, CalendarClock, CheckCircle2, ListTodo, Sun } from "lucide-react";
import type { Metadata } from "next";
import { Suspense } from "react";
import { redirect } from "next/navigation";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { TodayAttendance } from "@/components/attendance/today-attendance";
import { Skeleton } from "@/components/ui/skeleton";
import { StatCard } from "@/components/dashboard/widgets";
import { MeetingLinksCard } from "@/components/app/meeting-links-card";
import { NewTaskButton } from "@/components/tasks/new-task-button";
import { TaskList } from "@/components/tasks/task-list";
import { listMeetingLinks, meetingsForPerson } from "@/lib/data/meetings";
import { listClientOptions } from "@/lib/data/clients";
import { listProjectOptions } from "@/lib/data/projects";
import { isNewsDesk, newsDeskInfo } from "@/lib/data/news-desk";
import { isCarriedForward, listCollaborationTasks, listTasks, toTaskRows, type TaskSummary } from "@/lib/data/tasks";
import { withNewsDesk } from "@/lib/news-desk";
import { getMyWorkspaces, getWorkspaceMembers, workspaceToday } from "@/lib/data/workspace";
import { addDaysISO, displayName, formatDate, isOverdue, priorityRank } from "@/lib/domain";
import { belongsInMyDay, isCompletedOn } from "@/lib/scheduling";
import { uniqueById } from "@/lib/task-query";

import { NoWorkspace, getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "My Day" };

const isOpen = (t: TaskSummary) => t.status !== "COMPLETED" && t.status !== "CANCELLED";

function byPriorityThenDue(a: TaskSummary, b: TaskSummary) {
  return (
    priorityRank(a.priority) - priorityRank(b.priority) ||
    (a.dueDate ?? "9999").localeCompare(b.dueDate ?? "9999") ||
    a.title.localeCompare(b.title)
  );
}

/** ISO timestamp 48h ago -- a safe superset of "today" in any timezone (see the tasks fetch below). */
function recentCompletedCutoff(): string {
  return new Date(Date.now() - 48 * 60 * 60 * 1000).toISOString();
}

export default async function MyDayPage() {
  const { session, workspace } = await getPageContext();
  // Super admins have no personal day plan (decided 2026-11-06): they start on the company dashboard.
  if (session.profile.role === "SUPER_ADMIN") redirect("/dashboard");
  if (!workspace) return <NoWorkspace session={session} />;

  const today = workspaceToday(workspace);
  const tomorrow = addDaysISO(today, 1);
  const canAssign = session.permissions.assignTasks;
  // Every section below (carried forward, today's/tomorrow's/unscheduled
  // tasks, completed today) only ever needs open tasks (any age -- an
  // unfinished task from months ago must still carry forward) or tasks
  // completed very recently: nothing here looks further back into completed
  // or cancelled history. The 48-hour window is a superset of "today" in any
  // timezone (isCompletedOn below does the exact local-day check), the same
  // bound loadTeamToday already uses for Team Today.
  const recentCompletedAfter = recentCompletedCutoff();
  // My own work from every workspace I belong to (all clients in one place,
  // 2.0); RLS still scopes every row.
  const myWorkspaceIds = (await getMyWorkspaces()).map((w) => w.id);
  const [tasks, meetings, projects, members, clientOptions] = await Promise.all([
    Promise.all([
      listTasks({ workspaceId: workspace.id, workspaceIds: myWorkspaceIds, assigneeId: session.user.id, openOnly: true }),
      listTasks({ workspaceId: workspace.id, workspaceIds: myWorkspaceIds, assigneeId: session.user.id, status: "COMPLETED", completedAfter: recentCompletedAfter }),
      // Projects shared with me from other departments, as on My Tasks.
      listCollaborationTasks(session.user.id, myWorkspaceIds, { openOnly: true }),
      listCollaborationTasks(session.user.id, myWorkspaceIds, { status: "COMPLETED", completedAfter: recentCompletedAfter }),
    ]).then((lists) => uniqueById(lists.flat())),
    listMeetingLinks(workspace.id, { activeOnly: true }),
    canAssign ? listProjectOptions(workspace.id) : Promise.resolve([]),
    canAssign ? getWorkspaceMembers(workspace.id) : Promise.resolve([]),
    canAssign ? listClientOptions(workspace.id) : Promise.resolve([]),
  ]);
  const memberOptions = members.map((m) => ({
    userId: m.userId,
    name: displayName({ full_name: m.fullName, email: m.email }),
    role: m.role,
    isActive: m.isActive,
    team: m.team,
  }));
  const open = tasks.filter(isOpen);
  const placed = new Set<string>();
  const take = (list: TaskSummary[]) => {
    list.forEach((t) => placed.add(t.id));
    return list.sort(byPriorityThenDue);
  };

  // Derived carry-forward: unfinished work scheduled before today. Nothing is
  // rewritten, so the original scheduled date, due date and priority stay intact.
  const carried = take(open.filter((t) => isCarriedForward(t, today)));
  const todays = take(open.filter((t) => !placed.has(t.id) && belongsInMyDay(t, today)));
  const inProgress = take(open.filter((t) => !placed.has(t.id) && t.status === "IN_PROGRESS"));
  const tomorrows = take(open.filter((t) => !placed.has(t.id) && t.scheduledDate === tomorrow));
  const unscheduled = take(open.filter((t) => !placed.has(t.id) && !t.scheduledDate));
  const completedToday = tasks
    .filter((t) => t.status === "COMPLETED" && isCompletedOn(t.completedAt, today, workspace.timezone))
    .sort(byPriorityThenDue);

  const overdue = open.filter((t) => isOverdue(t.dueDate, t.status, today)).length;
  const remaining = carried.length + todays.length;
  // News Desk employees see headline, content type and stage instead of client / project.
  const newsDesk = await isNewsDesk(session);
  const deskInfo = newsDesk ? await newsDeskInfo(tasks) : new Map();
  const rows = (list: TaskSummary[]) => withNewsDesk(toTaskRows(list, session, today), deskInfo);

  return (
    <>
      <PageHeader
        title="My Day"
        description={`${new Date(`${today}T12:00:00Z`).toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" })}`}
        actions={
          <NewTaskButton
            projects={projects}
            clients={clientOptions}
            members={memberOptions}
            workspaceId={workspace.id}
            selfOnly={canAssign ? null : { userId: session.user.id }}
            label={canAssign ? "Add task" : "Add my task"}
            allowRecurring={canAssign}
          />
        }
      />

      {/* Daily attendance on the opening page: the same card and actions as /attendance. */}
      <Suspense fallback={<Skeleton className="mb-6 h-40 rounded-xl" />}>
        <div className="mb-6 empty:hidden">
          <TodayAttendance session={session} workspace={workspace} />
        </div>
      </Suspense>

      <div className="mb-6">
        <MeetingLinksCard
          links={meetingsForPerson(meetings, session.profile.team, today, session.user.id)}
          canManage={false}
        />
      </div>

      <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-4">
        <StatCard label="Planned for today" value={remaining + completedToday.length} icon={Sun} tone="info" />
        <StatCard label="Completed today" value={completedToday.length} icon={CheckCircle2} tone="success" />
        <StatCard label="Remaining" value={remaining} icon={ListTodo} />
        <StatCard label="Overdue" value={overdue} icon={AlertTriangle} tone={overdue ? "danger" : "default"} />
      </div>

      <div className="grid gap-5">
        {carried.length ? (
          <Section title={`Carried forward (${carried.length})`}>
            <p className="-mt-1 mb-3 text-xs text-muted-foreground">
              Unfinished work from earlier days. Original due dates are unchanged — reschedule with the date field if needed.
            </p>
            <TaskList tasks={rows(carried)} today={today} newsDesk={newsDesk} />
          </Section>
        ) : null}

        <Section title={`Today's tasks (${todays.length})`}>
          {todays.length ? (
            <TaskList tasks={rows(todays)} today={today} newsDesk={newsDesk} />
          ) : (
            <EmptyState
              icon={Sun}
              title="Nothing scheduled for today"
              description="Schedule work for today from the lists below or from My Tasks."
              className="py-6"
            />
          )}
        </Section>

        {inProgress.length ? (
          <Section title={`In progress (${inProgress.length})`}>
            <TaskList tasks={rows(inProgress)} today={today} newsDesk={newsDesk} />
          </Section>
        ) : null}

        <Section title={`Tomorrow · ${formatDate(tomorrow)}`}>
          {tomorrows.length ? (
            <TaskList tasks={rows(tomorrows)} today={today} newsDesk={newsDesk} />
          ) : (
            <EmptyState icon={CalendarClock} title="Nothing scheduled for tomorrow yet" className="py-6" />
          )}
        </Section>

        {unscheduled.length ? (
          <Section title={`Not yet scheduled (${unscheduled.length})`}>
            <p className="-mt-1 mb-3 text-xs text-muted-foreground">Pick a day in the Scheduled column to plan these.</p>
            <TaskList tasks={rows(unscheduled)} today={today} newsDesk={newsDesk} />
          </Section>
        ) : null}

        {/* Finished work leaves the active lists; it stays one tap away for today's record. */}
        {completedToday.length ? (
          <details className="rounded-xl border bg-card">
            <summary className="cursor-pointer px-4 py-3 text-sm font-medium">Completed today ({completedToday.length})</summary>
            <div className="border-t p-4">
              <TaskList tasks={rows(completedToday)} today={today} newsDesk={newsDesk} />
            </div>
          </details>
        ) : null}
      </div>
    </>
  );
}
