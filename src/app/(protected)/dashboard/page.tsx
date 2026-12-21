import { CheckSquare, Sun } from "lucide-react";
import type { Metadata } from "next";
import { Suspense, type ReactNode } from "react";
import Link from "next/link";

import { PriorityBadge, ProgressBar, StatusBadge } from "@/components/app/badges";
import { PageHeader, Section } from "@/components/app/page-header";
import { TodayAttendance } from "@/components/attendance/today-attendance";
import { Skeleton } from "@/components/ui/skeleton";
import { CompactTaskList, ProjectProgressList } from "@/components/dashboard/widgets";
import { ProjectFormButton } from "@/components/projects/project-form-dialog";
import { ApproveTaskButton } from "@/components/tasks/approve-task-button";
import { NewTaskButton } from "@/components/tasks/new-task-button";
import { TeamTodayPanel } from "@/components/team/team-today-panel";
import { buttonVariants } from "@/components/ui/button";
import type { Session } from "@/lib/auth/dal";
import { ROLE_LABELS } from "@/lib/auth/roles";
import { listClients } from "@/lib/data/clients";
import { computeDailySubmissionStats, groupSubmissionsByAssignee } from "@/lib/daily-tasks";
import { loadError } from "@/lib/data/errors";
import { loadTeamToday } from "@/lib/data/team-today-data";
import { listProjectOptions, listProjects, type ProjectSummary } from "@/lib/data/projects";
import { listAssignedProjectIds, listTasks, toTaskRows, type TaskSummary } from "@/lib/data/tasks";
import { listEmployeeOccurrences, listRecurringSchedules, listTodaysOccurrences, type RecurringSchedule } from "@/lib/data/recurring-schedules";
import { DailySubmissionOverview } from "@/components/dashboard/daily-submission-overview";
import { DailyTasksPanel } from "@/components/tasks/daily-tasks-panel";
import { RecurringSchedulesList } from "@/components/tasks/recurring-schedules-list";
import { uniqueById } from "@/lib/task-query";
import {
  canCreateProjects,
  departmentWorkspacesOf,
  getCompanyWideMembers,
  getMyWorkspaces,
  getWorkspaceMembers,
  type Member,
  type Workspace,
  workspaceToday,
} from "@/lib/data/workspace";
import { BUSINESS_TIMEZONE, PRIORITY_RANK, addDaysISO, displayName, formatDate, formatDateTime, isOverdue, todayISO } from "@/lib/domain";
import { isCompletedOn, isInTodaysWorkload } from "@/lib/scheduling";
import type { DateRange } from "@/lib/super-admin-overview";
import { createClient } from "@/lib/supabase/server";

import { NoWorkspace, getPageContext } from "../_components/context";
import { SuperAdminDashboard } from "./super-admin";

export const metadata: Metadata = { title: "Dashboard" };

const isOpen = (t: TaskSummary) => t.status !== "COMPLETED" && t.status !== "CANCELLED";

// Pure calendar arithmetic on YYYY-MM-DD; independent of the server timezone.
const addDays = addDaysISO;

const byDue = (a: TaskSummary, b: TaskSummary) => (a.dueDate ?? "9999").localeCompare(b.dueDate ?? "9999");

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

/** ?from=&to= for the super admin performance figures; one date alone means that day. */
function parseRange(from: unknown, to: unknown): DateRange | null {
  const f = typeof from === "string" && ISO_DATE.test(from) ? from : null;
  const t = typeof to === "string" && ISO_DATE.test(to) ? to : null;
  if (!f && !t) return null;
  const a = f ?? t!;
  const b = t ?? f!;
  return a <= b ? { from: a, to: b } : { from: b, to: a };
}

/** ISO timestamp 48h ago -- a safe superset of "today" in any timezone (same bound My Day already uses). */
function recentCompletedCutoff(): string {
  return new Date(Date.now() - 48 * 60 * 60 * 1000).toISOString();
}

/**
 * Individual: open tasks (any age -- an overdue or carried-forward task from
 * months ago must still show up) plus tasks completed very recently, the
 * same bounded shape my-day/page.tsx already fetches. Nothing here looks
 * further back into completed/cancelled history. "My projects" below no
 * longer comes from this array (see assignedProjectIds / listAssignedProjectIds).
 */
function individualTaskScope(workspaceId: string, userId: string): Promise<TaskSummary[]> {
  return Promise.all([
    listTasks({ workspaceId, assigneeId: userId, openOnly: true }),
    listTasks({ workspaceId, assigneeId: userId, status: "COMPLETED", completedAfter: recentCompletedCutoff() }),
  ]).then(([open, completed]) => uniqueById([...open, ...completed]));
}

/**
 * Operational Manager: the same bounded shape as individualTaskScope above
 * -- open tasks (any age) plus tasks completed very recently -- scoped to
 * the caller's own tasks, company-wide (every department workspace it can
 * see, via workspaceIds), not one workspace. Scoped by assigneeId (Phase 3
 * performance work, finding #3): the only consumer of this array is
 * IndividualDashboard below, which immediately filters it down to
 * `tasks.filter(t => t.assignees.some(a => a.userId === me))` -- nothing
 * else in this generic/OM branch reads company-wide task rows from here
 * (DailySubmissionOverview/RecurringSchedulesList/DailyTasksPanel are all
 * fed by their own separate, already-scoped fetches). Filtering by
 * assigneeId server-side instead of fetching every department's open tasks
 * and filtering to "mine" in JS afterward returns the exact same final set
 * -- same counts, same visibility, same RLS -- just without pulling in every
 * other employee's tasks first. `workspaceIds` is department workspaces only
 * (departmentWorkspacesOf already excludes every personal workspace,
 * including the caller's own), so this can never reach into another
 * Operational Manager's private workspace. "My projects" below no longer
 * comes from this array (see assignedProjectIds / listAssignedProjectIds).
 */
function operationalManagerTaskScope(workspaceId: string, workspaceIds: string[], userId: string): Promise<TaskSummary[]> {
  return Promise.all([
    listTasks({ workspaceId, workspaceIds, assigneeId: userId, openOnly: true }),
    listTasks({ workspaceId, workspaceIds, assigneeId: userId, status: "COMPLETED", completedAfter: recentCompletedCutoff() }),
  ]).then(([open, completed]) => uniqueById([...open, ...completed]));
}

/**
 * Admin: everything the dashboard's "my work" and "handed out" lists can
 * possibly need — open tasks assigned to me, created by me, or delegated by
 * me to someone else — instead of every task in the workspace. The three
 * lists are still computed exactly as before in AdminDashboard; this only
 * narrows what's fetched to their union (completed/cancelled tasks are never
 * used by any of the three).
 */
async function adminTaskScope(workspaceId: string, userId: string): Promise<TaskSummary[]> {
  const [assignedToMe, createdByMe, assignedByMe] = await Promise.all([
    listTasks({ workspaceId, assigneeId: userId, openOnly: true }),
    listTasks({ workspaceId, createdBy: userId, openOnly: true }),
    listTasks({ workspaceId, assignedByMe: userId, openOnly: true }),
  ]);
  return uniqueById([...assignedToMe, ...createdByMe, ...assignedByMe]);
}

export default async function DashboardPage({ searchParams }: PageProps<"/dashboard">) {
  const { session, workspace } = await getPageContext();
  if (!workspace) return <NoWorkspace session={session} />;

  const isSuperAdmin = session.profile.role === "SUPER_ADMIN";
  const isAdmin = session.profile.role === "ADMIN";
  const isIndividual = session.profile.role === "INDIVIDUAL";
  const isOperationalManager = session.profile.role === "OPERATIONAL_MANAGER";
  const name = session.profile.fullName?.split(" ")[0] || session.profile.email || "there";

  // Super Admin: company-wide monitoring dashboard, streamed card by card
  // (cleanup Phase 1) -- see ./super-admin.tsx. Same figures and queries as
  // before; it no longer waits for the slowest of them before rendering.
  if (isSuperAdmin) {
    const departmentWorkspaces = departmentWorkspacesOf(await getMyWorkspaces());
    const params = await searchParams;
    return (
      <SuperAdminDashboard
        ctx={{
          workspace,
          ids: departmentWorkspaces.map((w) => w.id).join(","),
          workspaceNames: departmentWorkspaces.map((w) => [w.id, w.name]),
          today: workspaceToday(workspace),
          // Attendance/leave always use India time (same rule as /hr).
          attendanceDay: todayISO(new Date(), BUSINESS_TIMEZONE),
          name,
          range: parseRange(params.from, params.to),
        }}
      />
    );
  }

  // Operational Manager: projects and members are company-wide, across every
  // department (non-personal) workspace -- same getCompanyWideMembers()/
  // departmentWorkspacesOf() pattern as the Employees, Team Today, Tasks,
  // Clients and Projects pages. Tasks are scoped per role by their own helper
  // above (Operational Manager, Admin and Individual each have their own
  // bounded shape).
  const departmentWorkspaces = isOperationalManager ? departmentWorkspacesOf(await getMyWorkspaces()) : [];
  const departmentWorkspaceIds = departmentWorkspaces.map((w) => w.id);
  // Individual and Operational Manager: IndividualDashboard's "My projects"
  // needs every project the caller has ever had a task in (open or closed,
  // any age), served by a separate id/project_id-only query.
  const needsProjectHistory = isIndividual || isOperationalManager;
  // Admin/Operational Manager need today's occurrences for the Daily
  // Submission overview and the recurring schedules list.
  const isDailySubmissionReader = isAdmin || isOperationalManager;
  // My Day's own helper, for the Daily Tasks panel's three disjoint ranges.
  const needsOwnOccurrences = isIndividual || isOperationalManager;
  const today = workspaceToday(workspace);
  const [
    tasks,
    projects,
    members,
    team,
    projectOptions,
    myReport,
    canCreate,
    clients,
    assignedProjectIds,
    dailyOccurrences,
    recurringSchedules,
    [previousOccurrences, todayOccurrences, upcomingOccurrences],
  ] = await Promise.all([
    isOperationalManager
      ? operationalManagerTaskScope(workspace.id, departmentWorkspaceIds, session.user.id)
      : isAdmin
        ? adminTaskScope(workspace.id, session.user.id)
        : individualTaskScope(workspace.id, session.user.id),
    isOperationalManager ? listProjects(workspace.id, { workspaceIds: departmentWorkspaceIds }) : listProjects(workspace.id),
    isOperationalManager ? getCompanyWideMembers() : getWorkspaceMembers(workspace.id),
    isAdmin ? loadTeamToday(session, workspace) : Promise.resolve(null),
    // Options for the existing New task dialog (admins only).
    isAdmin ? listProjectOptions(workspace.id) : Promise.resolve([]),
    isIndividual ? myReportToday(workspace.id, session.user.id, today) : Promise.resolve(null),
    // Add project on the admin dashboard: same rule as the Projects page; createProject and RLS enforce it again.
    isAdmin ? canCreateProjects(workspace.id, session.user.id, session.profile.role) : Promise.resolve(false),
    // RLS-scoped to the active workspace, so the picker lists only clients the admin can attach a project to.
    isAdmin ? listClients(workspace.id) : Promise.resolve([]),
    needsProjectHistory
      ? listAssignedProjectIds(workspace.id, session.user.id, isOperationalManager ? { workspaceIds: departmentWorkspaceIds } : undefined)
      : Promise.resolve(null),
    isDailySubmissionReader
      ? listTodaysOccurrences(workspace.id, isOperationalManager ? departmentWorkspaceIds : undefined, today)
      : Promise.resolve([]),
    isDailySubmissionReader
      ? listRecurringSchedules(workspace.id, isOperationalManager ? departmentWorkspaceIds : undefined)
      : Promise.resolve([]),
    needsOwnOccurrences
      ? Promise.all([
          listEmployeeOccurrences(workspace.id, session.user.id, "previous", today),
          listEmployeeOccurrences(workspace.id, session.user.id, "today", today),
          listEmployeeOccurrences(workspace.id, session.user.id, "upcoming", today),
        ])
      : Promise.resolve([[], [], []]),
  ]);

  const props = { session, workspace, tasks, projects, members, today };

  if (isAdmin && team) {
    return (
      <AdminDashboard
        {...props}
        name={name}
        team={team}
        projectOptions={projectOptions}
        clientOptions={clients.map((c) => ({ id: c.id, name: c.name }))}
        clients={canCreate ? clients.map((c) => ({ id: c.id, name: c.name })) : null}
        dailyOccurrences={dailyOccurrences}
        recurringSchedules={recurringSchedules}
      />
    );
  }

  return (
    <>
      <PageHeader
        title={`Welcome back, ${name}`}
        description={`${ROLE_LABELS[session.profile.role]} · ${workspace.name}`}
        actions={
          <div className="flex flex-wrap gap-2">
            <Link href="/my-day" className={buttonVariants({ variant: "outline", size: "sm", className: "h-8" })}>
              <Sun aria-hidden="true" /> My Day
            </Link>
            <Link href="/tasks" className={buttonVariants({ variant: "outline", size: "sm", className: "h-8" })}>
              <CheckSquare aria-hidden="true" /> My Tasks
            </Link>
            {/* Individuals granted client and project creation (028). */}
            {members.find((m) => m.userId === session.user.id)?.canCreateClientsProjects ? (
              <>
                <Link href="/clients" className={buttonVariants({ variant: "outline", size: "sm", className: "h-8" })}>
                  Clients
                </Link>
                <Link href="/projects" className={buttonVariants({ variant: "outline", size: "sm", className: "h-8" })}>
                  Projects
                </Link>
              </>
            ) : null}
          </div>
        }
      />
      <Suspense fallback={<Skeleton className="mb-6 h-40 rounded-xl" />}>
        <div className="mb-6">
          <TodayAttendance session={session} workspace={workspace} />
        </div>
      </Suspense>
      {team ? (
        <Section title={`Today — employee progress (${team.rows.length})`} className="mb-6">
          <TeamTodayPanel rows={team.rows} tasksByUser={team.tasksByUser} totals={team.totals} today={team.today} />
        </Section>
      ) : null}
      {/* Step 2: Operational Manager gets the same Daily Submission overview
          Admin does (both "Task management within existing permissions" and
          "Verify employee submissions"); Super Admin never reaches this
          branch (isSuperAdmin returns above) so it never renders here. */}
      {isOperationalManager ? (
        <div className="mb-6 grid gap-6">
          <DailySubmissionOverview
            today={props.today}
            stats={computeDailySubmissionStats(dailyOccurrences, props.today)}
            employeeRows={groupSubmissionsByAssignee(dailyOccurrences, props.today)}
            taskRows={dailyOccurrences}
          />
          <Section title="Recurring schedules" description="Company-wide, across every department workspace">
            <RecurringSchedulesList schedules={recurringSchedules} canManage />
          </Section>
        </div>
      ) : null}
      <IndividualDashboard {...props} report={myReport} timeZone={workspace.timezone} assignedProjectIds={assignedProjectIds} />
      {needsOwnOccurrences ? (
        <div className="mt-6">
          <DailyTasksPanel
            today={props.today}
            dateLabel={formatDate(props.today)}
            previousTasks={toTaskRows(previousOccurrences, session, props.today)}
            todayTasks={toTaskRows(todayOccurrences, session, props.today)}
            upcomingTasks={toTaskRows(upcomingOccurrences, session, props.today)}
          />
        </div>
      ) : null}
    </>
  );
}

type Props = {
  session: Session;
  workspace: Workspace;
  tasks: TaskSummary[];
  projects: ProjectSummary[];
  members: Member[];
  today: string;
};

type AdminProps = Props & {
  name: string;
  team: Awaited<ReturnType<typeof loadTeamToday>>;
  projectOptions: Awaited<ReturnType<typeof listProjectOptions>>;
  /** Every client of the workspace, for the New task dialog. */
  clientOptions: { id: string; name: string }[];
  /** Clients for Add project; null when the admin may not create projects in this workspace. */
  clients: { id: string; name: string }[] | null;
  /** Step 2: today's generated occurrences across the workspace, for the Daily Submission overview. */
  dailyOccurrences: TaskSummary[];
  recurringSchedules: RecurringSchedule[];
};

/** One task line: title, where it belongs, who it is with, due date and status. */
function TaskLine({
  task,
  me,
  today,
  action,
  showPriority = false,
}: {
  task: TaskSummary;
  me: string;
  today: string;
  action?: ReactNode;
  showPriority?: boolean;
}) {
  const overdue = isOverdue(task.dueDate, task.status, today);
  const others = task.assignees.filter((a) => a.userId !== me).map((a) => a.fullName || a.email || "Unknown");
  const where = [task.clientName, task.projectName].filter(Boolean).join(" · ");
  return (
    <li className="flex items-center gap-3 py-2">
      <div className="min-w-0 flex-1">
        <Link href={`/tasks/${task.id}`} className="block truncate text-sm font-medium hover:underline">
          {task.title}
        </Link>
        <p className="truncate text-xs text-muted-foreground">
          {[where, others.length ? `with ${others.join(", ")}` : null].filter(Boolean).join(" · ") || "No project"}
        </p>
      </div>
      {task.dueDate ? (
        <span className={`hidden shrink-0 text-xs sm:inline ${overdue ? "font-medium text-red-600" : "text-muted-foreground"}`}>
          {overdue ? "Overdue · " : "Due "}
          {formatDate(task.dueDate)}
        </span>
      ) : null}
      {showPriority ? <PriorityBadge priority={task.priority} className="shrink-0" /> : null}
      <StatusBadge status={task.status} className="shrink-0" />
      {action}
    </li>
  );
}

/**
 * Admin: personal work and work handed out to others, side by side; team
 * progress below. Creating a task uses the existing New task dialog.
 */
function AdminDashboard({
  session,
  workspace,
  tasks,
  projects,
  members,
  today,
  name,
  team,
  projectOptions,
  clientOptions,
  clients,
  dailyOccurrences,
  recurringSchedules,
}: AdminProps) {
  const me = session.user.id;
  const handedOut = (t: TaskSummary) =>
    (t.createdBy === me || t.assignees.some((a) => a.assignedBy === me)) && t.assignees.some((a) => a.userId !== me);
  const overdueFirst = (a: TaskSummary, b: TaskSummary) =>
    Number(isOverdue(b.dueDate, b.status, today)) - Number(isOverdue(a.dueDate, a.status, today)) || byDue(a, b);

  // Personal: my open tasks that belong to today (scheduled, due or carried) or are overdue.
  const myToday = tasks
    .filter((t) => isOpen(t) && t.assignees.some((a) => a.userId === me))
    .filter((t) => isInTodaysWorkload(t, today) || isOverdue(t.dueDate, t.status, today))
    .sort(overdueFirst);
  // Delegated: open work I created or assigned to someone else (review items are listed separately).
  const assignedByMe = tasks.filter((t) => isOpen(t) && t.status !== "IN_REVIEW" && handedOut(t)).sort(overdueFirst);
  const delegatedOverdue = assignedByMe.filter((t) => isOverdue(t.dueDate, t.status, today)).length;
  // Awaiting review: work I handed out that is now IN_REVIEW. Approve is re-checked on the server.
  const awaitingReview = tasks.filter((t) => t.status === "IN_REVIEW" && handedOut(t)).sort(byDue);

  const memberOptions = members.map((m) => ({
    userId: m.userId,
    name: displayName({ full_name: m.fullName, email: m.email }),
    role: m.role,
    isActive: m.isActive,
    team: m.team,
  }));
  const owners = memberOptions.filter((m) => m.isActive).map((m) => ({ userId: m.userId, name: m.name }));
  const quickLink = buttonVariants({ variant: "outline", size: "sm", className: "h-8" });
  const textLink = "text-xs text-muted-foreground hover:text-foreground hover:underline";

  return (
    <>
      <PageHeader
        title={`Welcome back, ${name}`}
        description={`${ROLE_LABELS[session.profile.role]} · ${workspace.name}`}
        actions={
          <div className="flex flex-wrap gap-2">
            <NewTaskButton
              projects={projectOptions}
              clients={clientOptions}
              members={memberOptions}
              workspaceId={workspace.id}
              size="sm"
              allowRecurring
            />
            {clients ? (
              <ProjectFormButton
                mode="create"
                workspaceId={workspace.id}
                owners={owners}
                clients={clients}
                requireClient
                stayOnPage
                size="sm"
              />
            ) : null}
            <Link href="/my-day" className={quickLink}>
              <Sun aria-hidden="true" /> My Day
            </Link>
            <Link href="/tasks" className={quickLink}>
              <CheckSquare aria-hidden="true" /> My Tasks
            </Link>
          </div>
        }
      />
      <Suspense fallback={<Skeleton className="mb-6 h-40 rounded-xl" />}>
        <div className="mb-6">
          <TodayAttendance session={session} workspace={workspace} />
        </div>
      </Suspense>


      {awaitingReview.length ? (
        <Section
          title={`Awaiting your review (${awaitingReview.length})`}
          className="mb-6"
          action={
            <Link href="/tasks?scope=all&status=IN_REVIEW" className={textLink}>
              All in review
            </Link>
          }
        >
          <p className="mb-2 text-xs text-muted-foreground">
            Work you handed out that is ready for review. Approve marks it completed.
          </p>
          <ul className="-my-2 divide-y">
            {awaitingReview.slice(0, 10).map((t) => (
              <TaskLine key={t.id} task={t} me={me} today={today} action={<ApproveTaskButton taskId={t.id} title={t.title} />} />
            ))}
          </ul>
        </Section>
      ) : null}

      <div className="mb-6 grid gap-6 lg:grid-cols-2">
        <Section
          title={`My work today (${myToday.length})`}
          action={
            <Link href="/my-day" className={textLink}>
              Open My Day
            </Link>
          }
        >
          {myToday.length ? (
            <ul className="-my-2 divide-y">
              {myToday.slice(0, 8).map((t) => (
                <TaskLine key={t.id} task={t} me={me} today={today} />
              ))}
            </ul>
          ) : (
            <p className="text-sm text-muted-foreground">Nothing due or planned for you today.</p>
          )}
          {myToday.length > 8 ? (
            <Link href="/my-day" className={`${textLink} mt-3 inline-block`}>
              {myToday.length - 8} more in My Day
            </Link>
          ) : null}
        </Section>
        <Section
          title={`Assigned by you (${assignedByMe.length}${delegatedOverdue ? ` · ${delegatedOverdue} overdue` : ""})`}
          action={
            <Link href="/tasks?scope=created" className={textLink}>
              View all
            </Link>
          }
        >
          {assignedByMe.length ? (
            <ul className="-my-2 divide-y">
              {assignedByMe.slice(0, 8).map((t) => (
                <TaskLine key={t.id} task={t} me={me} today={today} />
              ))}
            </ul>
          ) : (
            <p className="text-sm text-muted-foreground">No open work assigned to others. Use New task to assign some.</p>
          )}
        </Section>
      </div>

      <Section
        title={`Team today (${team.rows.length})`}
        className="mb-6"
        action={
          <span className="flex flex-wrap justify-end gap-x-3 gap-y-1">
            <Link href="/reports" className={textLink}>
              Daily reports
            </Link>
            <Link href="/team-today" className={textLink}>
              Team Today
            </Link>
          </span>
        }
      >
        <TeamTodayPanel rows={team.rows} tasksByUser={team.tasksByUser} totals={team.totals} today={team.today} />
      </Section>

      <Section
        title="Projects"
        action={
          <Link href="/projects" className={textLink}>
            View all
          </Link>
        }
      >
        <ProjectProgressList projects={projects.slice(0, 6)} empty="No projects yet." />
      </Section>

      <div className="mt-6 grid gap-6">
        <DailySubmissionOverview
          today={today}
          stats={computeDailySubmissionStats(dailyOccurrences, today)}
          employeeRows={groupSubmissionsByAssignee(dailyOccurrences, today)}
          taskRows={dailyOccurrences}
        />
        <Section title="Recurring schedules">
          <RecurringSchedulesList schedules={recurringSchedules} canManage />
        </Section>
      </div>
    </>
  );
}

/** The signed-in user's own report row for today (submission flags only). */
async function myReportToday(workspaceId: string, userId: string, today: string) {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("daily_reports")
    .select("morning_submitted_at, evening_submitted_at")
    .eq("workspace_id", workspaceId)
    .eq("user_id", userId)
    .eq("report_date", today)
    .maybeSingle();
  if (error) throw loadError("Failed to load your daily update", error);
  return data;
}

type IndividualProps = Props & {
  report: { morning_submitted_at: string | null; evening_submitted_at: string | null } | null;
  timeZone: string;
  /**
   * Individual and Operational Manager: every project the caller has ever
   * had a task in (open or closed, any age), from listAssignedProjectIds --
   * `tasks` is now bounded to open + recently-completed for both, so it can
   * no longer answer this by itself. Null only for a role this component
   * doesn't otherwise render for; the `?? mine.map(...)` fallback below is
   * purely defensive.
   */
  assignedProjectIds: string[] | null;
};

/**
 * Individual: today's work first (same date rules as My Day), the daily
 * update status next to it, then what is coming up and project progress.
 */
function IndividualDashboard({ session, tasks, projects, today, report, timeZone, assignedProjectIds }: IndividualProps) {
  const me = session.user.id;
  const mine = tasks.filter((t) => t.assignees.some((a) => a.userId === me));
  // Today's work: scheduled today, carried forward, due today (unscheduled) or overdue.
  const todays = mine
    .filter((t) => isOpen(t) && (isInTodaysWorkload(t, today) || isOverdue(t.dueDate, t.status, today)))
    .sort(
      (a, b) =>
        Number(isOverdue(b.dueDate, b.status, today)) - Number(isOverdue(a.dueDate, a.status, today)) ||
        PRIORITY_RANK[a.priority] - PRIORITY_RANK[b.priority] ||
        byDue(a, b),
    );
  const overdueCount = todays.filter((t) => isOverdue(t.dueDate, t.status, today)).length;
  const urgentCount = todays.filter((t) => t.priority === "URGENT" || t.priority === "HIGH").length;
  const doneToday = mine.filter((t) => t.status === "COMPLETED" && isCompletedOn(t.completedAt, today, timeZone)).length;
  const todayProgress = todays.length + doneToday ? Math.round((doneToday / (todays.length + doneToday)) * 100) : 0;
  const weekEnd = addDays(today, 7);
  const upcoming = mine
    .filter((t) => isOpen(t) && t.dueDate && t.dueDate > today && t.dueDate <= weekEnd)
    .sort(byDue);
  // From assignedProjectIds (full history), not from `mine` (now bounded to
  // open + recently-completed for both Individual and Operational Manager):
  // a project the caller only ever had an old completed task in must still
  // show up here.
  const myProjectIds = new Set(assignedProjectIds ?? mine.map((t) => t.projectId));
  const myProjects = projects.filter((p) => myProjectIds.has(p.id));
  const textLink = "text-xs text-muted-foreground hover:text-foreground hover:underline";

  return (
    <div className="grid gap-6">
      {/* Today in one line */}
      <div className="flex flex-wrap items-center gap-x-5 gap-y-2 rounded-xl border bg-card px-4 py-3 text-sm">
        <span className="font-medium">Today</span>
        <span>
          <span className="font-semibold tabular-nums">{todays.length}</span> to do
        </span>
        <span className={overdueCount ? "text-red-600" : undefined}>
          <span className="font-semibold tabular-nums">{overdueCount}</span> overdue
        </span>
        <span>
          <span className="font-semibold tabular-nums">{urgentCount}</span> high priority
        </span>
        <span className="text-emerald-700">
          <span className="font-semibold tabular-nums">{doneToday}</span> done today
        </span>
        <span className="flex min-w-40 flex-1 items-center gap-2 sm:max-w-56 sm:ml-auto">
          <ProgressBar value={todayProgress} />
          <span className="shrink-0 text-xs tabular-nums text-muted-foreground">{todayProgress}%</span>
        </span>
      </div>

      <div className="grid gap-6 lg:grid-cols-3">
        <Section
          title={`Today's work (${todays.length})`}
          className="lg:col-span-2"
          action={
            <Link href="/my-day" className={textLink}>
              Open My Day
            </Link>
          }
        >
          {todays.length ? (
            <ul className="-my-2 divide-y">
              {todays.slice(0, 10).map((t) => (
                <TaskLine key={t.id} task={t} me={me} today={today} showPriority />
              ))}
            </ul>
          ) : (
            <div className="grid gap-1 py-2">
              <p className="text-sm font-medium">You&apos;re all caught up for today.</p>
              <p className="text-sm text-muted-foreground">
                Nothing is scheduled, due or overdue. Plan ahead in <Link href="/my-day" className="underline">My Day</Link> or browse{" "}
                <Link href="/tasks" className="underline">My Tasks</Link>.
              </p>
            </div>
          )}
          {todays.length > 10 ? (
            <Link href="/my-day" className={`${textLink} mt-3 inline-block`}>
              {todays.length - 10} more in My Day
            </Link>
          ) : null}
        </Section>

        <Section title="Daily update">
          <ul className="grid gap-2 text-sm">
            <li className="flex items-center justify-between gap-2">
              <span>Morning plan</span>
              <span className={report?.morning_submitted_at ? "text-emerald-700" : "text-muted-foreground"}>
                {report?.morning_submitted_at ? `Submitted ${formatDateTime(report.morning_submitted_at)}` : "Not submitted"}
              </span>
            </li>
            <li className="flex items-center justify-between gap-2">
              <span>Evening report</span>
              <span className={report?.evening_submitted_at ? "text-emerald-700" : "text-muted-foreground"}>
                {report?.evening_submitted_at ? `Submitted ${formatDateTime(report.evening_submitted_at)}` : "Not submitted"}
              </span>
            </li>
          </ul>
          <Link href="/reports" className={buttonVariants({ variant: "outline", className: "mt-4 h-9 w-full" })}>
            {!report?.morning_submitted_at
              ? "Submit morning plan"
              : !report?.evening_submitted_at
                ? "Submit evening report"
                : "View or update today's report"}
          </Link>
        </Section>

        <Section title={`Due in the next 7 days (${upcoming.length})`} className="lg:col-span-2">
          <CompactTaskList tasks={upcoming.slice(0, 8)} today={today} empty="No upcoming deadlines." />
        </Section>
        <Section title="My projects">
          <ProjectProgressList projects={myProjects.slice(0, 6)} empty="You're not on any project tasks yet." />
        </Section>
      </div>
    </div>
  );
}
