import { ChevronLeft, ChevronRight } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { PageHeader } from "@/components/app/page-header";
import { CalendarView } from "@/components/calendar/calendar-view";
import { CalendarFilters } from "@/components/calendar/calendar-filters";
import { isEmployeeRole } from "@/lib/auth/roles";
import type { Session } from "@/lib/auth/dal";
import { listClientOptions } from "@/lib/data/clients";
import { listProjectOptions } from "@/lib/data/projects";
import { calendarDays, entriesByDay, shiftAnchor } from "@/lib/calendar";
import { listCollaborationTasks, listTasks } from "@/lib/data/tasks";
import { departmentWorkspacesOf, getCompanyWideMembers, getMyWorkspaces, getWorkspaceMembers, workspaceToday, type Workspace } from "@/lib/data/workspace";
import { displayName, formatDate, isPriority, isTaskStatus } from "@/lib/domain";
import { uniqueById } from "@/lib/task-query";
import { cn } from "@/lib/utils";

import { NoWorkspace, getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "Calendar" };

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const navButton = "inline-flex size-10 items-center justify-center rounded-lg border hover:bg-muted";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Query-param-derived filters, resolved synchronously from searchParams — needed by both the nav shell and the async calendar data below it. */
type CalendarFilterParams = {
  isAdmin: boolean;
  /** False for Super Admin, who has no tasks of their own: always the whole company. */
  hasOwnTasks: boolean;
  scope: "mine" | "all";
  client?: string;
  project?: string;
  priority?: string;
  status?: string;
  employee?: string;
  dept?: string;
};

export default async function CalendarPage({ searchParams }: PageProps<"/calendar">) {
  const { session, workspace } = await getPageContext();
  if (!workspace) return <NoWorkspace session={session} />;

  const sp = await searchParams;
  const get = (k: string) => (typeof sp[k] === "string" ? (sp[k] as string) : undefined);
  const today = workspaceToday(workspace);
  const view = get("view") === "week" ? "week" : get("view") === "day" ? "day" : "month";
  const anchor = DATE_RE.test(get("date") ?? "") ? get("date")! : today;
  const isAdmin = session.profile.role !== "INDIVIDUAL";
  const hasOwnTasks = isEmployeeRole(session.profile.role);
  const filters: CalendarFilterParams = {
    isAdmin,
    hasOwnTasks,
    scope: !hasOwnTasks || (isAdmin && get("scope") === "all") ? "all" : "mine",
    client: get("client"),
    project: get("project"),
    priority: get("priority"),
    status: get("status"),
    employee: isAdmin && UUID.test(get("employee") ?? "") ? get("employee")! : undefined,
    dept: isAdmin ? get("dept") : undefined,
  };

  const days = calendarDays(view, anchor);
  const prev = shiftAnchor(view, anchor, -1);
  const next = shiftAnchor(view, anchor, 1);
  const name = (options: Intl.DateTimeFormatOptions) => new Date(`${anchor}T00:00:00Z`).toLocaleDateString("en-US", { ...options, timeZone: "UTC" });
  const label =
    view === "month"
      ? name({ month: "long", year: "numeric" })
      : view === "week"
        ? `${formatDate(days[0])} – ${formatDate(days[6])}`
        : name({ weekday: "long", month: "long", day: "numeric", year: "numeric" });

  const base = new URLSearchParams();
  for (const k of ["scope", "client", "project", "priority", "status", "employee", "dept"]) {
    const v = get(k);
    if (v) base.set(k, v);
  }
  const href = (patch: Record<string, string>) => {
    const p = new URLSearchParams(base);
    p.set("view", view);
    for (const [k, v] of Object.entries(patch)) p.set(k, v);
    return `/calendar?${p.toString()}`;
  };

  return (
    <>
      <PageHeader title="Calendar" description="When work is scheduled and when it is due." />
      <div className="mb-3 flex flex-wrap items-center gap-x-3 gap-y-2">
        <div className="flex items-center gap-1">
          <Link href={href({ date: prev })} className={navButton} aria-label={`Previous ${view}`}>
            <ChevronLeft className="size-5" />
          </Link>
          <Link href={href({ date: today })} className="inline-flex h-10 items-center rounded-lg border px-3 text-sm font-medium hover:bg-muted">
            Today
          </Link>
          <Link href={href({ date: next })} className={navButton} aria-label={`Next ${view}`}>
            <ChevronRight className="size-5" />
          </Link>
        </div>
        <h2 className="text-lg font-semibold">{label}</h2>
        <nav className="inline-flex rounded-lg border bg-muted/40 p-0.5 text-sm font-medium max-sm:w-full sm:ml-auto" aria-label="Calendar view">
          {(["month", "week", "day"] as const).map((v) => (
            <Link
              key={v}
              href={href({ view: v, date: anchor })}
              aria-current={view === v ? "page" : undefined}
              className={cn("flex-1 rounded-md px-4 py-1.5 text-center capitalize", view === v ? "bg-background shadow-xs" : "text-muted-foreground hover:text-foreground")}
            >
              {v}
            </Link>
          ))}
        </nav>
      </div>
      {/* Everything below needs the project/member/client-option and task queries;
          isolating it in its own Suspense boundary lets the header and nav shell
          above (session + searchParams only, no slow queries) paint immediately
          instead of waiting on this data. */}
      <Suspense key={`${view}-${anchor}-${JSON.stringify(filters)}`} fallback={<CalendarSkeleton view={view} days={days} />}>
        <CalendarData session={session} workspace={workspace} today={today} view={view} days={days} anchor={anchor} filters={filters} />
      </Suspense>
    </>
  );
}

/** The data-dependent half of the page: filters + the calendar grid itself. */
async function CalendarData({
  session,
  workspace,
  today,
  view,
  days,
  anchor,
  filters,
}: {
  session: Session;
  workspace: Workspace;
  today: string;
  view: "month" | "week" | "day";
  days: string[];
  anchor: string;
  filters: CalendarFilterParams;
}) {
  const { scope, client, project, priority, status, employee, dept } = filters;
  // Same reach as My Tasks and Tasks: own work from every workspace; company-wide
  // for Super Admin and Operational Manager; the current workspace for an Admin's team.
  const companyWide = session.profile.role === "SUPER_ADMIN" || session.profile.role === "OPERATIONAL_MANAGER";
  const myWorkspaces = await getMyWorkspaces();
  const departmentIdsAll = departmentWorkspacesOf(myWorkspaces).map((w) => w.id);
  const mine = scope === "mine" && !dept && !employee;

  // The calendar shows tasks only (decided 2026-11-06): meetings live on
  // Team Today (super admins) and My Day (admins and individuals).
  const [projects, members, clientOptions] = await Promise.all([
    listProjectOptions(workspace.id, { workspaceIds: companyWide ? departmentIdsAll : undefined }),
    companyWide ? getCompanyWideMembers() : getWorkspaceMembers(workspace.id),
    session.permissions.assignTasks ? listClientOptions(workspace.id) : Promise.resolve([]),
  ]);
  const clientProjectIds =
    client === "none"
      ? projects.filter((p) => !p.clientId).map((p) => p.id)
      : client && UUID.test(client)
        ? projects.filter((p) => p.clientId === client).map((p) => p.id)
        : undefined;

  const departmentIds = dept
    ? members
        .filter((m) => (dept === "none" ? !m.team?.trim() : m.team?.trim().toLowerCase() === dept.toLowerCase()))
        .map((m) => m.userId)
    : undefined;

  // Active work by default; finished tasks only when asked for.
  const shared = {
    status: isTaskStatus(status) ? status : undefined,
    openOnly: !isTaskStatus(status) && status !== "all",
    priority: isPriority(priority) || priority === "none" ? (priority as Parameters<typeof listTasks>[0]["priority"]) : undefined,
    dateRange: { from: days[0]!, to: days.at(-1)! },
  };
  const myWorkspaceIds = myWorkspaces.map((w) => w.id);
  const [listed, external] = await Promise.all([
    listTasks({
      ...shared,
      workspaceId: workspace.id,
      workspaceIds: mine ? myWorkspaceIds : companyWide ? departmentIdsAll : undefined,
      // Picking an employee or department looks across the team, not just the viewer's own tasks.
      assigneeId: employee ?? (mine ? session.user.id : undefined),
      assigneeIds: departmentIds,
      projectId: project && UUID.test(project) ? project : undefined,
      projectIds: clientProjectIds,
    }),
    // Projects shared with me from other departments, as on My Day.
    mine && !project && !client ? listCollaborationTasks(session.user.id, myWorkspaceIds, shared) : Promise.resolve([]),
  ]);

  const entries = entriesByDay(
    uniqueById([...listed, ...external]).map((t) => ({
      id: t.id,
      title: t.title,
      status: t.status,
      priority: t.priority,
      scheduledDate: t.scheduledDate,
      scheduledTime: t.scheduledTime,
      dueDate: t.dueDate,
      where: [t.clientName, t.projectName].filter(Boolean).join(" · "),
      assignees: t.assignees.map((a) => a.fullName || a.email).filter(Boolean).join(", "),
    })),
    today,
  );

  const memberOptions = members.map((m) => ({
    userId: m.userId,
    name: displayName({ full_name: m.fullName, email: m.email }),
    role: m.role,
    isActive: m.isActive,
    team: m.team,
  }));
  const clients = [
    ...new Map(projects.filter((p) => p.clientId && p.clientName).map((p) => [p.clientId!, p.clientName!])).entries(),
  ].map(([id, name]) => ({ id, name }));

  return (
    <>
      <CalendarFilters
        isAdmin={filters.isAdmin}
        hasOwnTasks={filters.hasOwnTasks}
        clients={clients}
        projects={projects}
        employees={memberOptions.filter((m) => m.isActive).sort((a, b) => a.name.localeCompare(b.name))}
      />
      <CalendarView
        key={`${view}-${anchor}`}
        view={view}
        days={days}
        month={anchor.slice(0, 7)}
        today={today}
        anchor={anchor}
        entries={entries}
        canCreate={session.permissions.createTasks}
        workspaceId={workspace.id}
        selfOnly={session.permissions.assignTasks ? null : { userId: session.user.id }}
        projects={projects}
        clients={clientOptions}
        members={memberOptions}
      />
    </>
  );
}

/** Matches CalendarFilters' + CalendarView's layout closely enough to avoid a layout shift when the real content streams in. */
function CalendarSkeleton({ view, days }: { view: "month" | "week" | "day"; days: string[] }) {
  return (
    <div aria-busy="true" aria-live="polite">
      <span className="sr-only">Loading calendar…</span>
      <div className="mb-3 h-9 w-full max-w-md animate-pulse rounded-lg bg-muted" />
      <div className={cn("rounded-xl border bg-card", view !== "day" && "md:hidden")}><div className="h-72" /></div>
      {view === "day" ? null : (
        <div className="hidden grid-cols-7 overflow-hidden rounded-xl border bg-card md:grid">
          {days.map((d) => (
            <div key={d} className={cn("border-t border-l p-2", view === "month" ? "min-h-32" : "min-h-96")}>
              <div className="mb-2 size-5 animate-pulse rounded-full bg-muted" />
              <div className="h-4 w-5/6 animate-pulse rounded bg-muted/60" />
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
