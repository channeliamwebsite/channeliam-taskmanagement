import {
  AlertTriangle,
  BarChart3,
  CalendarDays,
  CalendarOff,
  CheckCircle2,
  CircleDashed,
  CircleDot,
  ClipboardCheck,
  FolderKanban,
  ListTodo,
  UserCheck,
  Users,
  type LucideIcon,
} from "lucide-react";
import Link from "next/link";
import { Suspense, cache, type ReactNode } from "react";

import { ProgressBar, ProjectStatusBadge } from "@/components/app/badges";
import { PageHeader, Section, sectionLinkClass } from "@/components/app/page-header";
import { CompactTaskList, StatCard } from "@/components/dashboard/widgets";
import { RecurringSchedulesList } from "@/components/tasks/recurring-schedules-list";
import { Badge } from "@/components/ui/badge";
import { buttonVariants } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Skeleton } from "@/components/ui/skeleton";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { isEmployeeRole } from "@/lib/auth/roles";
import { summarizeTracking } from "@/lib/daily-tracking";
import { loadDailyReportTimes, loadDailyTrackingRows } from "@/lib/data/daily-tracking-data";
import { buildRangeReport } from "@/lib/data/hr-month";
import { listLeaveForReview } from "@/lib/data/hr";
import { listProjects } from "@/lib/data/projects";
import { listRecurringSchedules } from "@/lib/data/recurring-schedules";
import {
  loadCompanyDepartmentTaskCounts,
  loadCompanyEmployeeTaskCounts,
  loadCompanyProjectTaskCounts,
  loadCompanyTaskStatusCounts,
} from "@/lib/data/super-admin-aggregates";
import { listTasks } from "@/lib/data/tasks";
import { getCompanyWideMembers, type Workspace } from "@/lib/data/workspace";
import { addDaysISO, dateOfInstant, displayName, formatDate } from "@/lib/domain";
import { dashboardCounts, REPORT_LABELS, type DashboardCounts } from "@/lib/hr/report";
import {
  departmentProgressFromCounts,
  employeeCounts,
  employeePerformanceFromCounts,
  projectProgressFromCounts,
  type DateRange,
} from "@/lib/super-admin-overview";
import { cn } from "@/lib/utils";

/*
 * Super Admin dashboard, streamed (cleanup Phase 1). Same layout, figures and
 * queries as before, but every card is its own async component inside
 * <Suspense>: the header, date filter and card frames render at once, and each
 * card appears as soon as its own data is ready, instead of the whole page
 * waiting for the slowest of ~20 requests (the attendance report and the
 * per-department daily_tracking RPCs). Loaders shared by several cards are
 * wrapped in React cache(), so each query still runs once per request; every
 * card's fetch starts in the same render pass, so they still run in parallel.
 * Scalar keys only (cache() compares arguments by identity).
 */

export type SuperAdminContext = {
  workspace: Workspace;
  /** Comma-joined department workspace ids (cache key). */
  ids: string;
  /** Department workspace id -> name. */
  workspaceNames: [string, string][];
  today: string;
  attendanceDay: string;
  name: string;
  range: DateRange | null;
};

const split = (ids: string) => (ids ? ids.split(",") : []);
const rangeOf = (from: string, to: string): DateRange | null => (from && to ? { from, to } : null);

const members = cache(() => getCompanyWideMembers());
const projects = cache((workspaceId: string, ids: string) => listProjects(workspaceId, { workspaceIds: split(ids) }));
const attendanceReport = cache((day: string) => buildRangeReport(day, day));
// Today's daily_reports timestamps (fast). One row per (user, workspace, date);
// an employee in more than one department keeps the first workspace's report
// (getCompanyWideMembers' own "first workspace wins" rule).
const reportTimes = cache(async (ids: string, today: string) => {
  const results = await Promise.all(split(ids).map((id) => loadDailyReportTimes(id, today)));
  const seen = new Set<string>();
  return results.flat().filter((r) => (seen.has(r.userId) ? false : (seen.add(r.userId), true)));
});
// daily_tracking rows (the slow RPC, #26): only the Daily updates card needs them.
const trackingRows = cache(async (ids: string) => (await Promise.all(split(ids).map((id) => loadDailyTrackingRows(id)))).flat());
const statusCounts = cache((ids: string, today: string) => loadCompanyTaskStatusCounts(split(ids), today));
const employeeCountRows = cache((ids: string, today: string, tz: string, from: string, to: string) =>
  loadCompanyEmployeeTaskCounts(split(ids), today, tz, rangeOf(from, to)),
);

/** Active non-Super-Admin employees, sorted by name (super admins review; they do not report). */
const employeesOf = (list: Awaited<ReturnType<typeof getCompanyWideMembers>>) =>
  list
    .filter((m) => isEmployeeRole(m.role) && m.isActive)
    .map((m) => ({ userId: m.userId, name: displayName({ full_name: m.fullName, email: m.email }), team: m.team?.trim() || null }))
    .sort((a, b) => a.name.localeCompare(b.name));

const attendanceCounts = async (day: string) => {
  const report = await attendanceReport(day);
  return dashboardCounts(report.reports.filter((r) => r.employee.isActive).map((r) => r.days[0]));
};

const head = "text-left text-[11px] font-medium tracking-wide text-muted-foreground uppercase";
const chip = "rounded-full border border-border px-3 py-1 text-xs font-medium text-muted-foreground transition-colors hover:bg-accent hover:text-foreground";
const chipActive = "border-primary/30 bg-brand-soft text-brand-soft-foreground hover:bg-brand-soft";

export function SuperAdminDashboard({ ctx }: { ctx: SuperAdminContext }) {
  const { workspace, today, range, name } = ctx;
  const rangeLabel = range ? `${formatDate(range.from)} – ${formatDate(range.to)}` : "All time";
  const presets = [
    { label: "Last 15 days", from: addDaysISO(today, -14), to: today },
    { label: "Last 30 days", from: addDaysISO(today, -29), to: today },
  ];

  return (
    <>
      <PageHeader title={`${greeting(workspace.timezone)}, ${name}`} description={`Here's what's happening across Channel I'm · ${formatDate(today)}`} />

      {/* 1. Summary; each card opens the matching list. */}
      <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Suspense fallback={<StatSkeleton />}>
          <EmployeesStat />
        </Suspense>
        <Suspense fallback={<StatSkeleton />}>
          <PresentStat day={ctx.attendanceDay} />
        </Suspense>
        <Suspense fallback={<StatSkeleton count={5} />}>
          <TaskStats ids={ctx.ids} today={today} />
        </Suspense>
      </div>

      {/* Date filter for the department, employee, total-work and client/project figures. */}
      <div className="mb-6 flex flex-wrap items-center gap-2 rounded-xl border border-border/80 bg-card px-4 py-3 shadow-card">
        <CalendarDays className="size-4 text-muted-foreground" aria-hidden="true" />
        <span className="mr-1 text-sm font-medium">{rangeLabel}</span>
        <Link href="/dashboard" className={cn(chip, !range && chipActive)}>
          All time
        </Link>
        {presets.map((p) => (
          <Link key={p.label} href={`/dashboard?from=${p.from}&to=${p.to}`} className={cn(chip, range?.from === p.from && range?.to === p.to && chipActive)}>
            {p.label}
          </Link>
        ))}
        <form action="/dashboard" className="flex flex-wrap items-center gap-2 sm:ml-auto">
          <Input type="date" name="from" defaultValue={range?.from ?? ""} aria-label="From" className="h-8 w-[9.5rem] text-sm" />
          <span className="text-xs text-muted-foreground">to</span>
          <Input type="date" name="to" defaultValue={range?.to ?? ""} aria-label="To" className="h-8 w-[9.5rem] text-sm" />
          <button type="submit" className={buttonVariants({ variant: "outline", size: "sm" })}>
            Apply
          </button>
        </form>
      </div>

      {/* 2 · 3 · 7 */}
      <div className="mb-6 grid gap-6 lg:grid-cols-2 xl:grid-cols-3">
        <Suspense fallback={<SectionSkeleton title="Department progress" icon={BarChart3} />}>
          <DepartmentProgress ctx={ctx} rangeLabel={rangeLabel} />
        </Suspense>
        <Section
          title="Team attendance"
          icon={CalendarDays}
          description="Today · all workspaces"
          action={
            <Link href="/hr" className={sectionLinkClass}>
              View details →
            </Link>
          }
        >
          <Suspense fallback={<Lines />}>
            <AttendanceCard day={ctx.attendanceDay} />
          </Suspense>
        </Section>
        <Suspense fallback={<SectionSkeleton title="Pending leave applications" icon={CalendarOff} className="lg:col-span-2 xl:col-span-1" />}>
          <PendingLeave day={ctx.attendanceDay} today={today} />
        </Suspense>
      </div>

      {/* 4 · 5 */}
      <div className="mb-6 grid gap-6 xl:grid-cols-2">
        <Suspense fallback={<SectionSkeleton title="Daily updates" icon={ClipboardCheck} />}>
          <DailyUpdates ids={ctx.ids} today={today} />
        </Suspense>
        <Suspense fallback={<SectionSkeleton title="Employee performance" icon={Users} />}>
          <EmployeePerformance ctx={ctx} rangeLabel={rangeLabel} />
        </Suspense>
      </div>

      {/* 6 · 8 */}
      <div className="grid gap-6 xl:grid-cols-2">
        <Suspense fallback={<SectionSkeleton title="Client & project progress" icon={FolderKanban} />}>
          <ProjectProgress ctx={ctx} rangeLabel={rangeLabel} />
        </Suspense>
        <Suspense fallback={<SectionSkeleton title="Total work" icon={ListTodo} />}>
          <TotalWork ctx={ctx} rangeLabel={rangeLabel} />
        </Suspense>
      </div>

      <Suspense fallback={<SectionSkeleton title="Upcoming deadlines" icon={CalendarDays} className="mt-6" />}>
        <UpcomingDeadlines workspaceId={workspace.id} ids={ctx.ids} today={today} />
      </Suspense>

      {/* Super Admin is monitoring-only (046): view-only, no pause/resume/stop controls. */}
      <Section title="Recurring schedules" icon={ClipboardCheck} description="Company-wide, across every department workspace" className="mt-6">
        <Suspense fallback={<Lines />}>
          <RecurringSchedules workspaceId={workspace.id} ids={ctx.ids} />
        </Suspense>
      </Section>
    </>
  );
}

// ---------------------------------------------------------------------------
// Cards
// ---------------------------------------------------------------------------

async function EmployeesStat() {
  const people = employeeCounts(await members());
  return (
    <StatCard
      label="Total employees"
      value={people.admins + people.individuals}
      icon={Users}
      tone="brand"
      hint={`${people.admins} Admin · ${people.individuals} Individual`}
      href="/team?active=active"
    />
  );
}

async function PresentStat({ day }: { day: string }) {
  const attendance = await attendanceCounts(day);
  return <StatCard label="Present today" value={attendance.present} icon={UserCheck} tone="success" hint="Checked in today" href="/hr" />;
}

async function TaskStats({ ids, today }: { ids: string; today: string }) {
  // Each piece of work counted once (parents through their subtasks, cancelled excluded).
  const counts = await statusCounts(ids, today);
  const completionPercent = counts.total ? Math.round((counts.completed / counts.total) * 100) : 0;
  return (
    <>
      <StatCard label="Total tasks" value={counts.total} icon={ListTodo} tone="info" hint="All departments" href="/tasks?scope=all" />
      <StatCard label="Completed" value={counts.completed} icon={CheckCircle2} tone="success" hint={`${completionPercent}% completion`} href="/tasks?scope=all&status=COMPLETED" />
      <StatCard label="Pending" value={counts.pending} icon={CircleDashed} tone="warning" hint="Not started" href="/tasks?scope=all&status=TODO" />
      <StatCard label="In progress" value={counts.inProgress} icon={CircleDot} tone="violet" hint="Being worked on" href="/tasks?scope=all&status=IN_PROGRESS" />
      <StatCard label="Overdue" value={counts.overdue} icon={AlertTriangle} tone={counts.overdue ? "danger" : "default"} hint={`${counts.blocked} blocked`} href="/tasks?scope=all&sort=due" />
    </>
  );
}

async function DepartmentProgress({ ctx, rangeLabel }: { ctx: SuperAdminContext; rangeLabel: string }) {
  const [rows, list] = await Promise.all([
    loadCompanyDepartmentTaskCounts(split(ctx.ids), ctx.workspace.timezone, ctx.range),
    members(),
  ]);
  const departments = departmentProgressFromCounts(rows, list);
  return (
    <Section title="Department progress" icon={BarChart3} description={`All departments · ${rangeLabel}`}>
      {departments.length ? (
        <ul className="grid gap-3.5">
          {departments.map((d, i) => (
            <li key={d.department} className="grid grid-cols-[1fr_auto] items-center gap-x-3 gap-y-1.5 text-sm">
              <span className="flex min-w-0 items-center gap-2">
                <span className="size-2 shrink-0 rounded-full" style={{ background: `var(--chart-${(i % 5) + 1})` }} aria-hidden="true" />
                <span className="truncate font-medium">{d.department}</span>
              </span>
              <span className="text-xs tabular-nums text-muted-foreground">
                {d.completed} / {d.total}
              </span>
              <span className="col-span-2 flex items-center gap-2">
                <ProgressBar value={d.completionPercent} />
                <span className="w-9 shrink-0 text-right text-xs font-medium tabular-nums">{d.completionPercent}%</span>
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="text-sm text-muted-foreground">No active employees yet.</p>
      )}
    </Section>
  );
}

async function AttendanceCard({ day }: { day: string }) {
  return <AttendanceDonut attendance={await attendanceCounts(day)} />;
}

async function PendingLeave({ day, today }: { day: string; today: string }) {
  // Same query as HR → Leave Applications (pending, this year).
  const pendingLeave = await listLeaveForReview("PENDING", Number(day.slice(0, 4)));
  return (
    <Section
      title={`Pending leave applications (${pendingLeave.length})`}
      icon={CalendarOff}
      className="lg:col-span-2 xl:col-span-1"
      action={
        <Link href="/hr/leave" className={sectionLinkClass}>
          View all →
        </Link>
      }
    >
      {pendingLeave.length ? (
        <ul className="-my-1 divide-y divide-border/70">
          {pendingLeave.slice(0, 5).map((l) => {
            // Whole days the application has waited, by workspace date.
            const waiting = Math.max(0, Math.round((Date.parse(today) - Date.parse(dateOfInstant(l.createdAt))) / 86400000));
            return (
              <li key={l.id} className="flex items-center gap-3 py-2.5 text-sm">
                <span className="flex size-8 shrink-0 items-center justify-center rounded-full bg-brand-soft text-[11px] font-semibold text-brand-soft-foreground">
                  {initials(l.applicant.name)}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block truncate font-medium">{l.applicant.name}</span>
                  <span className="block truncate text-xs text-muted-foreground">
                    {[l.applicant.department, `${formatDate(l.start)}${l.end !== l.start ? ` – ${formatDate(l.end)}` : ""}`].filter(Boolean).join(" · ")}
                  </span>
                </span>
                <Badge variant={waiting >= 2 ? "danger" : "warning"} title="Waiting for a decision">
                  {waiting === 0 ? "Today" : `${waiting} day${waiting === 1 ? "" : "s"}`}
                </Badge>
              </li>
            );
          })}
        </ul>
      ) : (
        <p className="text-sm text-muted-foreground">No applications waiting for a decision.</p>
      )}
    </Section>
  );
}

async function DailyUpdates({ ids, today }: { ids: string; today: string }) {
  const [list, reports, rows] = await Promise.all([members(), reportTimes(ids, today), trackingRows(ids)]);
  const employees = employeesOf(list);
  const summaries = new Map(summarizeTracking(employees.map((e) => e.userId), rows, reports).map((s) => [s.userId, s]));
  const reportsBy = new Map(reports.map((r) => [r.userId, r]));
  const morningDone = employees.filter((e) => reportsBy.get(e.userId)?.morningSubmittedAt).length;
  const eveningDone = employees.filter((e) => reportsBy.get(e.userId)?.eveningSubmittedAt).length;
  return (
    <Section
      title="Daily updates"
      icon={ClipboardCheck}
      description={`Today · ${morningDone}/${employees.length} morning plans · ${eveningDone}/${employees.length} evening reports`}
      action={
        <Link href="/reports" className={sectionLinkClass}>
          View all →
        </Link>
      }
    >
      <Tabs defaultValue="morning">
        <TabsList className="mb-3">
          <TabsTrigger value="morning">Morning plans</TabsTrigger>
          <TabsTrigger value="evening">Evening reports</TabsTrigger>
          <TabsTrigger value="status">Status</TabsTrigger>
        </TabsList>
        <TabsContent value="morning">
          <ReportTable
            rows={employees.map((e) => ({
              ...e,
              detail: `${summaries.get(e.userId)?.morning ?? 0} planned · ${summaries.get(e.userId)?.added ?? 0} added`,
              at: reportsBy.get(e.userId)?.morningSubmittedAt ?? null,
            }))}
            detailHead="Morning plan"
          />
        </TabsContent>
        <TabsContent value="evening">
          <ReportTable
            rows={employees.map((e) => {
              const r = reportsBy.get(e.userId);
              const s = summaries.get(e.userId);
              return { ...e, detail: `${s?.completed ?? 0} done · ${s?.inProgress ?? 0} in progress${r?.blockers ? " · blocker reported" : ""}`, at: r?.eveningSubmittedAt ?? null };
            })}
            detailHead="Evening report"
          />
        </TabsContent>
        <TabsContent value="status">
          <dl className="grid grid-cols-2 gap-3 text-sm">
            {[
              { label: "Morning plans submitted", value: morningDone, tone: "text-success-foreground" },
              { label: "Morning plans pending", value: employees.length - morningDone, tone: "text-warning-foreground" },
              { label: "Evening reports submitted", value: eveningDone, tone: "text-success-foreground" },
              { label: "Evening reports pending", value: employees.length - eveningDone, tone: "text-warning-foreground" },
            ].map((s) => (
              <div key={s.label} className="rounded-lg border border-border/70 p-3">
                <dt className="text-xs text-muted-foreground">{s.label}</dt>
                <dd className={cn("text-xl font-semibold tabular-nums", s.tone)}>{s.value}</dd>
              </div>
            ))}
          </dl>
        </TabsContent>
      </Tabs>
    </Section>
  );
}

async function EmployeePerformance({ ctx, rangeLabel }: { ctx: SuperAdminContext; rangeLabel: string }) {
  const [rows, list, report, t] = await Promise.all([
    employeeCountRows(ctx.ids, ctx.today, ctx.workspace.timezone, ctx.range?.from ?? "", ctx.range?.to ?? ""),
    members(),
    attendanceReport(ctx.attendanceDay),
    reportTimes(ctx.ids, ctx.today),
  ]);
  const performance = employeePerformanceFromCounts(rows, list).sort((a, b) => b.total - a.total);
  // Today's attendance status per employee -- the same report the attendance cards use.
  const attendanceStatusByUser = new Map(report.reports.map((r) => [r.employee.userId, r.days[0]?.status]));
  const reportsBy = new Map(t.map((r) => [r.userId, r]));
  return (
    <Section
      title="Employee performance"
      icon={Users}
      description={`All departments · ${rangeLabel}`}
      action={
        <Link href="/team" className={sectionLinkClass}>
          View all →
        </Link>
      }
    >
      {performance.length ? (
        <div className="-mx-4 overflow-x-auto sm:-mx-5">
          <table className="w-full min-w-[32rem] text-sm">
            <thead className={head}>
              <tr className="border-b border-border/70">
                <th className="px-4 py-2 font-medium sm:px-5">Employee</th>
                <th className="px-3 py-2 font-medium">Attendance</th>
                <th className="px-3 py-2 text-right font-medium">Total work</th>
                <th className="px-3 py-2 font-medium">Completion</th>
                <th className="px-4 py-2 font-medium sm:px-5">Daily update</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border/70">
              {performance.slice(0, 8).map((p) => {
                const attendanceStatus = attendanceStatusByUser.get(p.userId);
                const r = reportsBy.get(p.userId);
                const updateLabel =
                  r?.morningSubmittedAt && r?.eveningSubmittedAt
                    ? "Both submitted"
                    : r?.morningSubmittedAt
                      ? "Morning only"
                      : r?.eveningSubmittedAt
                        ? "Evening only"
                        : "Not submitted";
                return (
                  <tr key={p.userId}>
                    <td className="px-4 py-2.5 font-medium sm:px-5">
                      <Link href={`/reports?employee=${p.userId}`} className="flex items-center gap-2 hover:underline">
                        <span className="flex size-7 shrink-0 items-center justify-center rounded-full bg-brand-soft text-[10px] font-semibold text-brand-soft-foreground">{initials(p.name)}</span>
                        <span className="truncate">{p.name}</span>
                      </Link>
                    </td>
                    <td className="px-3 py-2.5 text-muted-foreground">{attendanceStatus ? REPORT_LABELS[attendanceStatus] : "—"}</td>
                    <td className="px-3 py-2.5 text-right tabular-nums">{p.total}</td>
                    <td className="px-3 py-2.5">
                      <span className="flex items-center gap-2">
                        <ProgressBar value={p.completionPercent} className="w-20 [&>div]:bg-success" />
                        <span className="w-9 text-right text-xs font-medium tabular-nums">{p.completionPercent}%</span>
                      </span>
                    </td>
                    <td className={cn("px-4 py-2.5 text-xs sm:px-5", updateLabel === "Not submitted" ? "font-medium text-warning-foreground" : "text-muted-foreground")}>
                      {updateLabel}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="text-sm text-muted-foreground">No active employees yet.</p>
      )}
    </Section>
  );
}

async function ProjectProgress({ ctx, rangeLabel }: { ctx: SuperAdminContext; rangeLabel: string }) {
  const [rows, list] = await Promise.all([
    loadCompanyProjectTaskCounts(split(ctx.ids), ctx.today, ctx.workspace.timezone, ctx.range),
    projects(ctx.workspace.id, ctx.ids),
  ]);
  const names = new Map(ctx.workspaceNames);
  // Project -> owning department's name (projectProgress carries no workspace label).
  const projectWorkspaceName = new Map(list.map((p) => [p.id, names.get(p.workspaceId)]));
  const projectStatus = new Map(list.map((p) => [p.id, p.status]));
  const projectRows = projectProgressFromCounts(rows, list);
  return (
    <Section
      title="Client & project progress"
      icon={FolderKanban}
      description={`${projectRows.length} project${projectRows.length === 1 ? "" : "s"} · all departments · ${rangeLabel}`}
      action={
        <Link href="/projects" className={sectionLinkClass}>
          View all →
        </Link>
      }
    >
      {projectRows.length ? (
        <div className="-mx-4 overflow-x-auto sm:-mx-5">
          <table className="w-full min-w-[30rem] text-sm">
            <thead className={head}>
              <tr className="border-b border-border/70">
                <th className="px-4 py-2 font-medium sm:px-5">Client</th>
                <th className="px-3 py-2 font-medium">Project</th>
                <th className="px-3 py-2 font-medium">Department</th>
                <th className="px-3 py-2 font-medium">Progress</th>
                <th className="px-4 py-2 font-medium sm:px-5">Status</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border/70">
              {projectRows.slice(0, 8).map((r) => {
                const pct = r.total ? Math.round((r.completed / r.total) * 100) : 0;
                const status = projectStatus.get(r.project.id);
                return (
                  <tr key={r.project.id}>
                    <td className="px-4 py-2.5 text-muted-foreground sm:px-5">{r.project.clientName ?? "Internal"}</td>
                    <td className="max-w-[12rem] truncate px-3 py-2.5 font-medium">
                      <Link href={`/projects/${r.project.id}`} className="hover:underline">
                        {r.project.name}
                      </Link>
                    </td>
                    <td className="px-3 py-2.5 text-muted-foreground">{projectWorkspaceName.get(r.project.id) ?? "—"}</td>
                    <td className="px-3 py-2.5">
                      <span className="flex items-center gap-2">
                        <ProgressBar value={pct} className="w-20" />
                        <span className="w-14 text-right text-xs tabular-nums text-muted-foreground">
                          {r.completed}/{r.total}
                        </span>
                      </span>
                    </td>
                    <td className="px-4 py-2.5 sm:px-5">{status ? <ProjectStatusBadge status={status} /> : null}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="text-sm text-muted-foreground">No projects yet.</p>
      )}
    </Section>
  );
}

async function TotalWork({ ctx, rangeLabel }: { ctx: SuperAdminContext; rangeLabel: string }) {
  const [rows, list] = await Promise.all([
    employeeCountRows(ctx.ids, ctx.today, ctx.workspace.timezone, ctx.range?.from ?? "", ctx.range?.to ?? ""),
    members(),
  ]);
  const performance = employeePerformanceFromCounts(rows, list).sort((a, b) => b.total - a.total);
  return (
    <Section
      title="Total work"
      icon={ListTodo}
      description={`Per employee · ${rangeLabel}`}
      action={
        <Link href="/tasks?scope=all" className={sectionLinkClass}>
          View all →
        </Link>
      }
    >
      {performance.length ? (
        <div className="-mx-4 overflow-x-auto sm:-mx-5">
          <table className="w-full min-w-[28rem] text-sm">
            <thead className={head}>
              <tr className="border-b border-border/70">
                <th className="px-4 py-2 font-medium sm:px-5">Employee</th>
                <th className="px-3 py-2 text-right font-medium">Tasks</th>
                <th className="px-3 py-2 text-right font-medium">Completed</th>
                <th className="px-3 py-2 text-right font-medium">In progress</th>
                <th className="px-4 py-2 text-right font-medium sm:px-5">Overdue</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border/70">
              {performance.slice(0, 8).map((p) => (
                <tr key={p.userId}>
                  <td className="max-w-[10rem] truncate px-4 py-2.5 font-medium sm:px-5">
                    <Link href={`/reports?employee=${p.userId}`} className="hover:underline">
                      {p.name}
                    </Link>
                  </td>
                  <td className="px-3 py-2.5 text-right tabular-nums">{p.total}</td>
                  <td className="px-3 py-2.5 text-right tabular-nums text-success-foreground">{p.completed}</td>
                  <td className="px-3 py-2.5 text-right tabular-nums">{p.inProgress}</td>
                  <td className={cn("px-4 py-2.5 text-right tabular-nums sm:px-5", p.overdue ? "font-semibold text-danger-foreground" : "text-muted-foreground")}>{p.overdue}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <p className="text-sm text-muted-foreground">No active employees yet.</p>
      )}
    </Section>
  );
}

async function UpcomingDeadlines({ workspaceId, ids, today }: { workspaceId: string; ids: string; today: string }) {
  // Open, company-wide, due strictly after today through 7 days out (same rule as My Day).
  const tasks = await listTasks({ workspaceId, workspaceIds: split(ids), openOnly: true, dueFrom: addDaysISO(today, 1), dueTo: addDaysISO(today, 7) });
  const sorted = [...tasks].sort((a, b) => (a.dueDate ?? "9999").localeCompare(b.dueDate ?? "9999"));
  return (
    <Section title={`Upcoming deadlines (${sorted.length})`} icon={CalendarDays} description="Next 7 days, company-wide" className="mt-6">
      <CompactTaskList tasks={sorted.slice(0, 8)} today={today} empty="Nothing due in the next 7 days." showAssignee />
    </Section>
  );
}

async function RecurringSchedules({ workspaceId, ids }: { workspaceId: string; ids: string }) {
  return <RecurringSchedulesList schedules={await listRecurringSchedules(workspaceId, split(ids))} canManage={false} />;
}

// ---------------------------------------------------------------------------
// Presentational helpers
// ---------------------------------------------------------------------------

function StatSkeleton({ count = 1 }: { count?: number }) {
  return (
    <>
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="flex h-[74px] items-center gap-3 rounded-xl border border-border/80 bg-card p-3 shadow-card sm:h-[86px] sm:p-4" aria-hidden="true">
          <Skeleton className="size-9 rounded-full sm:size-11" />
          <div className="grid flex-1 gap-2">
            <Skeleton className="h-3 w-20" />
            <Skeleton className="h-5 w-10" />
          </div>
        </div>
      ))}
    </>
  );
}

function Lines({ rows = 4 }: { rows?: number }) {
  return (
    <div className="grid gap-3" aria-busy="true" aria-label="Loading">
      {Array.from({ length: rows }, (_, i) => (
        <Skeleton key={i} className="h-4" style={{ width: `${90 - i * 12}%` }} />
      ))}
    </div>
  );
}

function SectionSkeleton({ title, icon, className }: { title: string; icon?: LucideIcon; className?: string }): ReactNode {
  return (
    <Section title={title} icon={icon} className={className}>
      <Lines />
    </Section>
  );
}

function initials(name: string) {
  return (
    name
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map((w) => w[0]!.toUpperCase())
      .join("") || "?"
  );
}

/** Today's report status per employee, for one report type. */
function ReportTable({ rows, detailHead }: { rows: { userId: string; name: string; team: string | null; detail: string; at: string | null }[]; detailHead: string }) {
  if (!rows.length) return <p className="text-sm text-muted-foreground">No active employees yet.</p>;
  return (
    <div className="-mx-4 max-h-80 overflow-auto sm:-mx-5">
      <table className="w-full min-w-[28rem] text-sm">
        <thead className="sticky top-0 bg-card text-left text-[11px] font-medium tracking-wide text-muted-foreground uppercase">
          <tr className="border-b border-border/70">
            <th className="px-4 py-2 font-medium sm:px-5">Employee</th>
            <th className="px-3 py-2 font-medium">{detailHead}</th>
            <th className="px-4 py-2 text-right font-medium sm:px-5">Status</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-border/70">
          {rows.map((r) => (
            <tr key={r.userId}>
              <td className="px-4 py-2.5 sm:px-5">
                <Link href={`/reports?employee=${r.userId}`} className="block truncate font-medium hover:underline">
                  {r.name}
                </Link>
                <span className="block truncate text-xs text-muted-foreground">{r.team ?? "No department"}</span>
              </td>
              <td className="px-3 py-2.5 text-xs text-muted-foreground">{r.detail}</td>
              <td className="px-4 py-2.5 text-right sm:px-5">
                <Badge variant={r.at ? "success" : "warning"}>{r.at ? "Submitted" : "Pending"}</Badge>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/** Present / on leave / absent (plus not checked in) as a ring, from the HR attendance counts. */
function AttendanceDonut({ attendance }: { attendance: DashboardCounts }) {
  const parts = [
    { label: "Present", value: attendance.present, color: "var(--success)", hint: attendance.wfh ? `incl. ${attendance.wfh} WFH` : null },
    { label: "On leave", value: attendance.onLeave, color: "var(--warning)", hint: null },
    { label: "Absent", value: attendance.absent, color: "var(--danger)", hint: null },
    { label: "Not checked in", value: attendance.notCheckedIn, color: "var(--neutral)", hint: null },
  ];
  const total = parts.reduce((s, p) => s + p.value, 0);
  const r = 42;
  const c = 2 * Math.PI * r;
  let offset = 0;
  return (
    <div className="flex flex-col items-center gap-5 sm:flex-row lg:flex-col 2xl:flex-row">
      <div className="relative size-36 shrink-0">
        <svg viewBox="0 0 100 100" className="size-full -rotate-90" role="img" aria-label={`${attendance.present} of ${total} present`}>
          <circle cx="50" cy="50" r={r} fill="none" stroke="var(--muted)" strokeWidth="11" />
          {total
            ? parts.map((p) => {
                const len = (p.value / total) * c;
                const el = <circle key={p.label} cx="50" cy="50" r={r} fill="none" stroke={p.color} strokeWidth="11" strokeDasharray={`${len} ${c - len}`} strokeDashoffset={-offset} />;
                offset += len;
                return el;
              })
            : null}
        </svg>
        <span className="absolute inset-0 flex flex-col items-center justify-center">
          <span className="text-2xl font-semibold tabular-nums">{attendance.present}</span>
          <span className="text-xs text-muted-foreground">Present</span>
        </span>
      </div>
      <ul className="grid w-full gap-2 text-sm">
        {parts.map((p) => (
          <li key={p.label} className="flex items-center gap-2.5">
            <span className="size-2.5 shrink-0 rounded-full" style={{ background: p.color }} aria-hidden="true" />
            <span className="flex-1">
              {p.label}
              {p.hint ? <span className="ml-1 text-xs text-muted-foreground">({p.hint})</span> : null}
            </span>
            <span className="font-semibold tabular-nums">{p.value}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

/** "Good morning" etc. in the workspace's own timezone. */
function greeting(timeZone: string) {
  const hour = Number(new Intl.DateTimeFormat("en-GB", { hour: "numeric", hourCycle: "h23", timeZone }).format(new Date()));
  return hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
}
