// Company-wide figures for the super admin dashboard (pure, unit-tested).
// Everything is derived from loaded rows; nothing is estimated.

import { isEmployeeRole, type UserRole } from "./auth/roles.ts";
import { isOverdue, todayISO, type TaskStatus } from "./domain.ts";
import { isCompletedOn, isInTodaysWorkload } from "./scheduling.ts";

export type OverviewTask = {
  id: string;
  status: TaskStatus;
  scheduledDate: string | null;
  dueDate: string | null;
  completedAt: string | null;
  updatedAt: string;
  projectId: string;
  subtaskTotal: number;
  assignees: { userId: string; fullName: string | null; email: string | null }[];
};

/** Each piece of work once: a parent with subtasks counts through them; cancelled work is excluded. */
const countable = (t: OverviewTask) => t.subtaskTotal === 0 && t.status !== "CANCELLED";

export type StatusCounts = {
  total: number;
  completed: number;
  inProgress: number;
  pending: number;
  blocked: number;
  overdue: number;
};

export function statusCounts(tasks: readonly OverviewTask[], today: string): StatusCounts {
  const work = tasks.filter(countable);
  return {
    total: work.length,
    completed: work.filter((t) => t.status === "COMPLETED").length,
    inProgress: work.filter((t) => t.status === "IN_PROGRESS" || t.status === "IN_REVIEW").length,
    pending: work.filter((t) => t.status === "TODO").length,
    blocked: work.filter((t) => t.status === "BLOCKED").length,
    overdue: work.filter((t) => isOverdue(t.dueDate, t.status, today)).length,
  };
}

/** Today's work across the company: due/scheduled/carried into today, or completed today. */
export function todaysWork(tasks: readonly OverviewTask[], today: string, timeZone: string) {
  const work = tasks.filter(countable);
  const open = work.filter((t) => isInTodaysWorkload(t, today));
  const doneToday = work.filter((t) => t.status === "COMPLETED" && isCompletedOn(t.completedAt, today, timeZone));
  return { planned: open.length + doneToday.length, completedToday: doneToday.length };
}

export function employeeCounts(members: readonly { role: UserRole; isActive: boolean }[]) {
  const active = members.filter((m) => m.isActive);
  return {
    admins: active.filter((m) => m.role === "ADMIN").length,
    individuals: active.filter((m) => m.role === "INDIVIDUAL").length,
    inactive: members.filter((m) => !m.isActive && isEmployeeRole(m.role)).length,
  };
}

/** Optional date range (inclusive, workspace dates) for the performance figures. */
export type DateRange = { from: string; to: string };

/**
 * A task belongs to a date range when its due or scheduled date falls in it, or
 * it was completed in it (workspace time). Without a range every task counts.
 */
export function inDateRange(t: OverviewTask, range: DateRange | null, timeZone: string): boolean {
  if (!range) return true;
  const within = (d: string | null) => Boolean(d) && d! >= range.from && d! <= range.to;
  const done = t.completedAt ? todayISO(new Date(t.completedAt), timeZone) : null;
  return within(t.dueDate) || within(t.scheduledDate) || within(done);
}

export type EmployeePerformance = StatusCounts & {
  userId: string;
  name: string;
  department: string | null;
  completionPercent: number;
};

/**
 * Per-employee task figures with the dashboard's counting rules (statusCounts):
 * each piece of work once, cancelled excluded. Active Admins and Individuals
 * only; a task shared by two people counts for both.
 */
export function employeePerformance(
  tasks: readonly OverviewTask[],
  members: readonly { userId: string; fullName: string | null; email: string | null; role: UserRole; isActive: boolean; team: string | null }[],
  today: string,
  range: DateRange | null,
  timeZone: string,
): EmployeePerformance[] {
  const byUser = new Map<string, OverviewTask[]>();
  for (const t of tasks) {
    if (!inDateRange(t, range, timeZone)) continue;
    for (const a of t.assignees) byUser.set(a.userId, [...(byUser.get(a.userId) ?? []), t]);
  }
  return members
    .filter((m) => m.isActive && isEmployeeRole(m.role))
    .map((m) => {
      const c = statusCounts(byUser.get(m.userId) ?? [], today);
      return {
        ...c,
        userId: m.userId,
        name: m.fullName?.trim() || m.email || "Unknown",
        department: m.team?.trim() || null,
        completionPercent: c.total ? Math.round((c.completed / c.total) * 100) : 0,
      };
    });
}

export type DepartmentProgress = { department: string; employees: number; total: number; completed: number; completionPercent: number };

/**
 * Completed / total per department (the assignee's department). A task counts
 * once per department, even when several people of that department share it.
 */
export function departmentProgress(
  tasks: readonly OverviewTask[],
  members: readonly { userId: string; role: UserRole; isActive: boolean; team: string | null }[],
  range: DateRange | null,
  timeZone: string,
): DepartmentProgress[] {
  const active = members.filter((m) => m.isActive && isEmployeeRole(m.role));
  const deptOf = new Map(active.map((m) => [m.userId, m.team?.trim() || "No department"]));
  const groups = new Map<string, { employees: number; tasks: Map<string, OverviewTask> }>();
  for (const m of active) {
    const g = groups.get(deptOf.get(m.userId)!) ?? { employees: 0, tasks: new Map() };
    g.employees += 1;
    groups.set(deptOf.get(m.userId)!, g);
  }
  for (const t of tasks) {
    if (!countable(t) || !inDateRange(t, range, timeZone)) continue;
    for (const a of t.assignees) {
      const dept = deptOf.get(a.userId);
      if (dept) groups.get(dept)!.tasks.set(t.id, t);
    }
  }
  return [...groups.entries()]
    .map(([department, g]) => {
      const list = [...g.tasks.values()];
      const completed = list.filter((t) => t.status === "COMPLETED").length;
      return { department, employees: g.employees, total: list.length, completed, completionPercent: list.length ? Math.round((completed / list.length) * 100) : 0 };
    })
    .sort((a, b) => (a.department === "No department" ? 1 : b.department === "No department" ? -1 : a.department.localeCompare(b.department)));
}

export type ProjectInput = {
  id: string;
  name: string;
  clientId: string | null;
  clientName: string | null;
  ownerName: string | null;
  dueDate: string | null;
};

export type ProjectProgress = StatusCounts & {
  project: ProjectInput;
  /** Distinct assignees of the project's tasks. */
  assignees: string[];
  /** Earliest due date among open tasks. */
  nextDue: string | null;
  /** Most recent task change. */
  lastUpdate: string | null;
};

/** Per-project progress from the project's own tasks; projects without tasks are kept (0 of 0). */
export function projectProgress(projects: readonly ProjectInput[], tasks: readonly OverviewTask[], today: string): ProjectProgress[] {
  const byProject = new Map<string, OverviewTask[]>();
  for (const t of tasks) byProject.set(t.projectId, [...(byProject.get(t.projectId) ?? []), t]);
  return projects
    .map((project) => {
      const list = byProject.get(project.id) ?? [];
      const counts = statusCounts(list, today);
      const names = new Set<string>();
      for (const t of list.filter(countable)) for (const a of t.assignees) names.add(a.fullName || a.email || "Unknown");
      const openDue = list
        .filter((t) => countable(t) && t.status !== "COMPLETED" && t.dueDate)
        .map((t) => t.dueDate!)
        .sort();
      const updates = list.map((t) => t.updatedAt).sort();
      return {
        ...counts,
        project,
        assignees: [...names].sort((a, b) => a.localeCompare(b)),
        nextDue: openDue[0] ?? null,
        lastUpdate: updates.at(-1) ?? null,
      };
    })
    .sort(
      (a, b) =>
        (a.project.clientName ?? "~").localeCompare(b.project.clientName ?? "~") || a.project.name.localeCompare(b.project.name),
    );
}

// ---------------------------------------------------------------------------
// *FromCounts: the same three shapes as employeePerformance/departmentProgress/
// projectProgress, but merging pre-aggregated rows (from the company_*_task_counts
// RPCs in migration 053) instead of scanning every task in JS. Each RPC is
// sparse -- a row only for an entity with >=1 matching task -- so these
// functions supply the zero default for everyone else, the same way
// projects.ts's toSummary already defaults a project project_task_counts
// never returned a row for. statusCounts/employeePerformance/departmentProgress/
// projectProgress above are kept, unused by the dashboard now, so the two
// paths can still be compared (see super-admin-overview.test.ts).
// ---------------------------------------------------------------------------

export type EmployeeCountsRow = StatusCounts & { userId: string };

/** Mirrors employeePerformance, merging RPC rows instead of scanning tasks. */
export function employeePerformanceFromCounts(
  rows: readonly EmployeeCountsRow[],
  members: readonly { userId: string; fullName: string | null; email: string | null; role: UserRole; isActive: boolean; team: string | null }[],
): EmployeePerformance[] {
  const byUser = new Map(rows.map((r) => [r.userId, r]));
  const zero: StatusCounts = { total: 0, completed: 0, inProgress: 0, pending: 0, blocked: 0, overdue: 0 };
  return members
    .filter((m) => m.isActive && isEmployeeRole(m.role))
    .map((m) => {
      const c = byUser.get(m.userId) ?? zero;
      return {
        total: c.total,
        completed: c.completed,
        inProgress: c.inProgress,
        pending: c.pending,
        blocked: c.blocked,
        overdue: c.overdue,
        userId: m.userId,
        name: m.fullName?.trim() || m.email || "Unknown",
        department: m.team?.trim() || null,
        completionPercent: c.total ? Math.round((c.completed / c.total) * 100) : 0,
      };
    });
}

export type DepartmentCountsRow = { department: string; total: number; completed: number };

/** Mirrors departmentProgress, merging RPC rows instead of scanning tasks. */
export function departmentProgressFromCounts(
  rows: readonly DepartmentCountsRow[],
  members: readonly { userId: string; role: UserRole; isActive: boolean; team: string | null }[],
): DepartmentProgress[] {
  const active = members.filter((m) => m.isActive && isEmployeeRole(m.role));
  const byDepartment = new Map(rows.map((r) => [r.department, r]));
  const employeesByDepartment = new Map<string, number>();
  for (const m of active) {
    const department = m.team?.trim() || "No department";
    employeesByDepartment.set(department, (employeesByDepartment.get(department) ?? 0) + 1);
  }
  return [...employeesByDepartment.entries()]
    .map(([department, employees]) => {
      const c = byDepartment.get(department) ?? { total: 0, completed: 0 };
      return { department, employees, total: c.total, completed: c.completed, completionPercent: c.total ? Math.round((c.completed / c.total) * 100) : 0 };
    })
    .sort((a, b) => (a.department === "No department" ? 1 : b.department === "No department" ? -1 : a.department.localeCompare(b.department)));
}

export type ProjectCountsRow = StatusCounts & {
  projectId: string;
  nextDue: string | null;
  lastUpdate: string | null;
  assignees: string[];
};

/** Mirrors projectProgress, merging RPC rows instead of scanning tasks. */
export function projectProgressFromCounts(rows: readonly ProjectCountsRow[], projects: readonly ProjectInput[]): ProjectProgress[] {
  const byProject = new Map(rows.map((r) => [r.projectId, r]));
  const zero: ProjectCountsRow = { projectId: "", total: 0, completed: 0, inProgress: 0, pending: 0, blocked: 0, overdue: 0, nextDue: null, lastUpdate: null, assignees: [] };
  return projects
    .map((project) => {
      const c = byProject.get(project.id) ?? zero;
      return {
        total: c.total,
        completed: c.completed,
        inProgress: c.inProgress,
        pending: c.pending,
        blocked: c.blocked,
        overdue: c.overdue,
        project,
        // Re-sorted here with the same comparator projectProgress itself uses
        // ([...names].sort((a, b) => a.localeCompare(b))), rather than trusting
        // the RPC's own `order by` to agree with it: Postgres's default
        // collation and JS's localeCompare can disagree on mixed-case/
        // non-ASCII names, so this is the one place that must match exactly.
        assignees: [...c.assignees].sort((a, b) => a.localeCompare(b)),
        nextDue: c.nextDue,
        lastUpdate: c.lastUpdate,
      };
    })
    .sort(
      (a, b) =>
        (a.project.clientName ?? "~").localeCompare(b.project.clientName ?? "~") || a.project.name.localeCompare(b.project.name),
    );
}

export type MeetingInput = {
  id: string;
  title: string;
  url: string;
  team: string | null;
  kind: "MORNING" | "EVENING" | "OTHER";
  startsAt: string | null;
  meetingDate: string | null;
  isActive: boolean;
};

export type MeetingRecordInput = { meetingLinkId: string; meetingDate: string; status: string };

export type MeetingOccurrence = {
  meeting: MeetingInput;
  date: string;
  recurring: boolean;
  /** SCHEDULED / HELD / CANCELLED from a record; NOT_RECORDED for a past date without one. */
  status: "SCHEDULED" | "HELD" | "CANCELLED" | "NOT_RECORDED";
};

const KIND_ORDER = { MORNING: 0, EVENING: 1, OTHER: 2 } as const;

/**
 * Active meetings from `from` to `to` (inclusive, YYYY-MM-DD): one-off meetings
 * on their date; daily meetings once per day in the range.
 */
export function meetingOccurrences(
  meetings: readonly MeetingInput[],
  records: readonly MeetingRecordInput[],
  dates: readonly string[],
  today: string,
): MeetingOccurrence[] {
  const recorded = new Map(records.map((r) => [`${r.meetingLinkId}:${r.meetingDate}`, r.status]));
  const out: MeetingOccurrence[] = [];
  for (const m of meetings.filter((x) => x.isActive)) {
    for (const date of dates) {
      if (m.meetingDate !== null && m.meetingDate !== date) continue;
      const s = recorded.get(`${m.id}:${date}`);
      const status = s === "HELD" || s === "CANCELLED" || s === "SCHEDULED" ? s : date < today ? "NOT_RECORDED" : "SCHEDULED";
      out.push({ meeting: m, date, recurring: m.meetingDate === null, status });
    }
  }
  return out.sort(
    (a, b) =>
      a.date.localeCompare(b.date) ||
      KIND_ORDER[a.meeting.kind] - KIND_ORDER[b.meeting.kind] ||
      (a.meeting.startsAt ?? "99").localeCompare(b.meeting.startsAt ?? "99") ||
      a.meeting.title.localeCompare(b.meeting.title),
  );
}

/** "09:30:00" -> "9:30 AM". */
export function formatClock(time: string | null): string | null {
  const m = time ? /^(\d{2}):(\d{2})/.exec(time) : null;
  if (!m) return null;
  const h = Number(m[1]);
  return `${h % 12 || 12}:${m[2]} ${h < 12 ? "AM" : "PM"}`;
}
