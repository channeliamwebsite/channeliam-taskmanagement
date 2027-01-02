import { AlertTriangle, CheckCircle2, ClipboardList, FileText, Moon, Sunrise } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section, sectionLinkClass } from "@/components/app/page-header";
import { Badge } from "@/components/ui/badge";
import { StatCard } from "@/components/dashboard/widgets";
import { DailyReportForm } from "@/components/reports/daily-report-form";
import { MorningPlanForm } from "@/components/reports/morning-plan-form";
import { SubmissionRegister } from "@/components/reports/submission-register";
import { ReportComparison, type ComparisonRow } from "@/components/reports/report-comparison";
import { ROLE_LABELS, isEmployeeRole } from "@/lib/auth/roles";
import { summarizeDay } from "@/lib/data/daily-summary";
import { loadError } from "@/lib/data/errors";
import { listReportSubmissions } from "@/lib/data/report-submissions";
import { getTaskTitles, isCarriedForward } from "@/lib/data/tasks";
import { departmentWorkspacesOf, getCompanyWideMembers, getMyWorkspaces, workspaceToday } from "@/lib/data/workspace";
import { displayName, formatDate, formatDateTime, priorityRank } from "@/lib/domain";
import { compareReport, hasSubmission, isExpectedReporter, mergeDuplicateReports, summarizeComparisons } from "@/lib/report-compare";
import { buildReportRoster, reportTaskLabel } from "@/lib/report-history";
import { createClient } from "@/lib/supabase/server";

import { NoWorkspace, getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "Daily Updates" };

const SELECT =
  "id, user_id, report_date, tasks_completed, tasks_in_progress, tasks_blocked, total_hours, accomplishments, blockers, tomorrow_plan, work_remaining, linked_task_ids, morning_plan, planned_task_ids, morning_submitted_at, evening_submitted_at, updated_at, evening_snapshot, reporter_team";

type ReportRow = {
  id: string;
  user_id: string;
  report_date: string;
  tasks_completed: number;
  tasks_in_progress: number;
  tasks_blocked: number;
  total_hours: number;
  accomplishments: string | null;
  blockers: string | null;
  tomorrow_plan: string | null;
  work_remaining: string | null;
  linked_task_ids: string[];
  morning_plan: string | null;
  planned_task_ids: string[];
  morning_submitted_at: string | null;
  evening_submitted_at: string | null;
  updated_at: string;
  evening_snapshot: unknown;
  reporter_team: string | null;
};

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Daily Updates: a dedicated, role-aware entry point for the morning/evening
 * workflow, replacing the sidebar's old "/reports" link. Reuses the exact
 * same submission actions, components and RLS as /reports -- nothing here
 * writes to daily_reports directly, and nothing here widens who can read
 * whose report (migration 055 is untouched). /reports itself is unchanged
 * and still reachable (full month-by-month history, deep links from the
 * dashboard); this page links out to it for that.
 */
export default async function DailyUpdatesPage({ searchParams }: PageProps<"/daily-updates">) {
  const { session, workspace } = await getPageContext();
  if (!workspace) return <NoWorkspace session={session} />;

  const today = workspaceToday(workspace);
  const canSubmit = session.permissions.submitDailyReports;
  const isSuperAdmin = session.profile.role === "SUPER_ADMIN";

  if (canSubmit) {
    const date = (await searchParams).date;
    return (
      <PersonalDailyUpdates
        userId={session.user.id}
        workspaceId={workspace.id}
        timeZone={workspace.timezone}
        today={today}
        teamDate={typeof date === "string" && DATE_RE.test(date) && date <= today ? date : today}
        manages={session.profile.role !== "INDIVIDUAL"}
      />
    );
  }
  if (isSuperAdmin) {
    const sp = await searchParams;
    return <SuperAdminDailyUpdates today={today} sp={sp} />;
  }
  // Neither submits nor reviews (shouldn't normally happen -- every role is one or the other).
  return (
    <>
      <PageHeader title="Daily Updates" description="Morning plans and evening reports." />
      <EmptyState icon={ClipboardList} title="Nothing to show" description="Your role doesn't submit or review daily updates." />
    </>
  );
}

/**
 * Admin, Operational Manager and Individual: submit their own and read only
 * their own (055). Whoever manages people also sees when each of them
 * submitted (078): times and status, never the report itself.
 */
async function PersonalDailyUpdates({
  userId,
  workspaceId,
  timeZone,
  today,
  teamDate,
  manages,
}: {
  userId: string;
  workspaceId: string;
  timeZone: string;
  today: string;
  teamDate: string;
  manages: boolean;
}) {
  const supabase = await createClient();
  const [day, mineRes, team] = await Promise.all([
    summarizeDay(workspaceId, userId, today, timeZone),
    supabase
      .from("daily_reports")
      .select(SELECT)
      .eq("workspace_id", workspaceId)
      .eq("user_id", userId)
      .order("report_date", { ascending: false })
      .limit(5),
    listReportSubmissions(teamDate),
  ]);
  if (mineRes.error) throw loadError("Failed to load your daily updates", mineRes.error);
  const mine = mineRes.data as unknown as ReportRow[];
  const todays = mine.find((r) => r.report_date === today) ?? null;

  const titles = await getTaskTitles(mine.flatMap((r) => [...(r.planned_task_ids ?? []), ...(r.linked_task_ids ?? [])]));
  const label = (id: string) => reportTaskLabel(id, titles, false);

  const planned = [...day.notCompleted, ...day.blocked]
    .sort((a, b) => priorityRank(a.priority) - priorityRank(b.priority))
    .map((t) => ({
      id: t.id,
      title: t.title,
      where: [t.clientName, t.projectName].filter(Boolean).join(" · "),
      priority: t.priority,
      carried: isCarriedForward(t, today),
    }));
  const ref = (list: { id: string; title: string }[]) => list.map((t) => ({ id: t.id, title: t.title }));
  const initial = {
    totalHours: todays && Number(todays.total_hours) > 0 ? String(todays.total_hours) : "",
    accomplishments: todays?.accomplishments ?? "",
    workRemaining: todays?.work_remaining ?? "",
    blockers: todays?.blockers ?? "",
    tomorrowPlan: todays?.tomorrow_plan ?? "",
  };

  const morningDone = Boolean(todays?.morning_submitted_at);
  const eveningDone = Boolean(todays?.evening_submitted_at);

  return (
    <>
      <PageHeader
        title="Daily Updates"
        description={
          <span className="flex flex-wrap items-center gap-x-2 gap-y-1">
            {formatDate(today)} · Share today&apos;s plan in the morning and how it went in the evening.
          </span>
        }
        actions={
          <div className="flex flex-wrap items-center gap-2">
            <Badge variant={morningDone ? "success" : "warning"}>
              <Sunrise aria-hidden="true" /> Morning {morningDone ? "submitted" : "pending"}
            </Badge>
            <Badge variant={eveningDone ? "success" : "warning"}>
              <Moon aria-hidden="true" /> Evening {eveningDone ? "submitted" : "pending"}
            </Badge>
          </div>
        }
      />

      <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <Section title="Morning Plan" icon={Sunrise} description="Today's priorities, planned tasks, and anything you'll need support with.">
          <MorningPlanForm
            workspaceId={workspaceId}
            tasks={planned}
            initialNotes={todays?.morning_plan ?? ""}
            submittedAt={todays?.morning_submitted_at ?? null}
            updatedAt={todays?.updated_at ?? null}
          />
        </Section>
        <Section title="Evening Report" icon={Moon} description="What got done, what's still open, and your plan for tomorrow.">
          <DailyReportForm
            workspaceId={workspaceId}
            initial={initial}
            isUpdate={Boolean(todays?.evening_submitted_at)}
            completed={ref(day.completed)}
            inProgress={ref(day.notCompleted.filter((t) => t.status === "IN_PROGRESS" || t.status === "IN_REVIEW"))}
            pendingTasks={ref(day.notCompleted.filter((t) => t.status !== "IN_PROGRESS" && t.status !== "IN_REVIEW"))}
            blocked={ref(day.blocked)}
          />
        </Section>
      </div>

      {manages || team.length ? (
        <Section
          title="Team submissions"
          icon={ClipboardList}
          className="mt-6"
          description={`${formatDate(teamDate)} · ${team.filter((r) => r.eveningSubmittedAt).length} of ${team.length} evening reports in`}
          action={
            <form action="/daily-updates" className="flex items-end gap-2">
              <input
                type="date"
                name="date"
                aria-label="Report date"
                defaultValue={teamDate}
                max={today}
                className="h-9 rounded-lg border border-input bg-background px-2.5 text-sm"
              />
              <button type="submit" className="h-9 rounded-lg border px-3 text-sm hover:bg-muted">
                Show
              </button>
            </form>
          }
        >
          {team.length ? (
            <SubmissionRegister rows={team} />
          ) : (
            <p className="text-sm text-muted-foreground">
              Nobody reports to you yet. A person&apos;s reporting manager is set on the Employees page.
            </p>
          )}
        </Section>
      ) : null}

      <Section
        title="Recent submissions"
        icon={FileText}
        className="mt-6"
        description="Only you and Super Admin can read these. Your manager sees when you submitted, not what you wrote."
        action={
          <Link href="/reports?view=history" className={sectionLinkClass}>
            View full history →
          </Link>
        }
      >
        {mine.length === 0 ? (
          <EmptyState icon={FileText} title="No submissions yet" description="Your morning plans and evening reports will appear here." />
        ) : (
          <ul className="-my-2 divide-y">
            {mine.map((r) => (
              <li key={r.id} className="py-2.5 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="font-medium">{formatDate(r.report_date)}</span>
                  <span className="flex flex-wrap items-center gap-1.5">
                    <Badge variant={r.morning_submitted_at ? "success" : "default"} className="text-[11px]">
                      Morning {r.morning_submitted_at ? formatDateTime(r.morning_submitted_at) : "—"}
                    </Badge>
                    <Badge variant={r.evening_submitted_at ? "success" : "default"} className="text-[11px]">
                      Evening {r.evening_submitted_at ? formatDateTime(r.evening_submitted_at) : "—"}
                    </Badge>
                  </span>
                </div>
                {r.accomplishments || r.morning_plan ? (
                  <p className="mt-1 truncate text-xs text-muted-foreground">{r.accomplishments || r.morning_plan}</p>
                ) : null}
                {r.planned_task_ids?.length ? (
                  <p className="mt-0.5 truncate text-xs text-muted-foreground">Planned: {r.planned_task_ids.map(label).join(", ")}</p>
                ) : null}
              </li>
            ))}
          </ul>
        )}
      </Section>
    </>
  );
}

/** Super Admin: read-only, company-wide, filterable -- never submits, never edits another employee's report (055). */
async function SuperAdminDailyUpdates({ today, sp }: { today: string; sp: Record<string, string | string[] | undefined> }) {
  const supabase = await createClient();
  const get = (k: string) => (typeof sp[k] === "string" ? (sp[k] as string) : "");
  const date = DATE_RE.test(get("date")) && get("date") <= today ? get("date") : today;
  const department = get("department");
  const employee = UUID.test(get("employee")) ? get("employee") : "";
  const departmentWorkspaceIds = departmentWorkspacesOf(await getMyWorkspaces()).map((w) => w.id);

  const [teamRes, members, submissions] = await Promise.all([
    supabase.from("daily_reports").select(SELECT).in("workspace_id", departmentWorkspaceIds).eq("report_date", date),
    getCompanyWideMembers(),
    listReportSubmissions(date),
  ]);
  const managerOf = new Map(submissions.map((r) => [r.userId, r.managerName]));
  if (teamRes.error) throw loadError("Failed to load daily updates", teamRes.error);

  const reportedIds = (teamRes.data as unknown as ReportRow[]).flatMap((r) => [...(r.planned_task_ids ?? []), ...(r.linked_task_ids ?? [])]);
  const titles = await getTaskTitles(reportedIds);
  const taskLabel = (id: string) => reportTaskLabel(id, titles, true);

  const reportsBy = mergeDuplicateReports(teamRes.data as unknown as ReportRow[]);
  const teamReports = [...reportsBy.values()];
  const rosterReportIds = teamReports.filter(hasSubmission).map((r) => r.user_id);
  const rosterEntries = buildReportRoster(members, rosterReportIds, { userId: "", role: "SUPER_ADMIN", team: null });
  const roster = rosterEntries
    .map((e) => {
      const name = e.member ? displayName({ full_name: e.member.fullName, email: e.member.email }) : "Former member";
      const team = e.member ? e.member.team : null;
      const badge = e.state === "inactive" ? "Inactive" : e.state === "removed" ? "Former member" : null;
      return { userId: e.userId, name, team, badge, role: e.member?.role ?? null, roleLabel: null, state: e.state };
    })
    // Former members have no role here and keep their history.
    .filter((m) => !m.role || isEmployeeRole(m.role));
  const departments = [...new Set(roster.map((m) => m.team).filter((t): t is string => Boolean(t)))].sort();

  const scopeRows = roster
    .filter((m) => !department || (department === "__none__" ? !m.team : m.team === department))
    .filter((m) => !employee || m.userId === employee)
    .sort((a, b) => (a.team ?? "~").localeCompare(b.team ?? "~") || a.name.localeCompare(b.name));

  const comparisonRows: (ComparisonRow & { expected: boolean })[] = scopeRows.map(({ userId, name, team, badge, role, state }) => {
    const r = reportsBy.get(userId);
    return {
      userId,
      name,
      roleLabel: role ? ROLE_LABELS[role] : null,
      team,
      badge,
      expected: isExpectedReporter(role, state),
      comparison: compareReport(
        r
          ? {
              morningSubmittedAt: r.morning_submitted_at,
              eveningSubmittedAt: r.evening_submitted_at,
              plannedTaskIds: r.planned_task_ids ?? [],
              snapshot: null,
            }
          : null,
        taskLabel,
      ),
      morningPlan: r?.morning_plan ?? null,
      accomplishments: r?.accomplishments ?? null,
      workRemaining: r?.work_remaining ?? null,
      blockers: r?.blockers ?? null,
      morningSubmittedAt: r?.morning_submitted_at ?? null,
      eveningSubmittedAt: r?.evening_submitted_at ?? null,
      managerName: managerOf.get(userId) ?? null,
      storedCounts: r?.evening_submitted_at
        ? { completed: r.tasks_completed, notCompleted: r.tasks_in_progress, blocked: r.tasks_blocked }
        : null,
    };
  });
  const summary = summarizeComparisons(comparisonRows);

  return (
    <>
      <PageHeader title="Daily Updates" description={`${formatDate(date)} · Company-wide, read-only. You cannot submit or edit anyone's report.`} />

      <div className="mb-6 flex flex-wrap items-end gap-2 rounded-xl border border-border/80 bg-card p-3 shadow-card">
        <form className="flex flex-wrap items-end gap-2" action="/daily-updates">
          <label className="grid gap-1 text-xs text-muted-foreground">
            Date
            <input type="date" name="date" defaultValue={date} max={today} className="h-9 rounded-lg border border-input bg-background px-2.5 text-sm" />
          </label>
          <label className="grid gap-1 text-xs text-muted-foreground">
            Department
            <select name="department" defaultValue={department} className="h-9 rounded-lg border border-input bg-background px-2 text-sm">
              <option value="">All departments</option>
              {departments.map((d) => (
                <option key={d} value={d}>
                  {d}
                </option>
              ))}
              <option value="__none__">No department</option>
            </select>
          </label>
          <label className="grid gap-1 text-xs text-muted-foreground">
            Employee
            <select name="employee" defaultValue={employee} className="h-9 rounded-lg border border-input bg-background px-2 text-sm">
              <option value="">All employees</option>
              {roster.map((m) => (
                <option key={m.userId} value={m.userId}>
                  {m.badge ? `${m.name} (${m.badge.toLowerCase()})` : m.name}
                </option>
              ))}
            </select>
          </label>
          <button type="submit" className="h-9 rounded-lg border px-3 text-sm hover:bg-muted">
            Apply
          </button>
          <Link href="/daily-updates" className="h-9 px-2 text-sm leading-9 text-muted-foreground hover:underline">
            Clear
          </Link>
        </form>
      </div>

      <div className="mb-6 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Morning plans submitted" value={`${summary.morningSubmitted} / ${summary.expected}`} icon={Sunrise} tone="info" />
        <StatCard label="Evening reports submitted" value={`${summary.eveningSubmitted} / ${summary.expected}`} icon={Moon} tone="info" />
        <StatCard label="Planned tasks completed" value={`${summary.plannedCompleted} / ${summary.plannedTasks}`} icon={CheckCircle2} tone="success" />
        <StatCard label="Open tasks in evening reports" value={summary.pendingTasks} icon={AlertTriangle} tone={summary.pendingTasks ? "danger" : "default"} />
      </div>

      <Section title={`Submissions (${comparisonRows.length})`} icon={ClipboardList} description={`${formatDate(date)} · across every department`}>
        {comparisonRows.length === 0 ? (
          <EmptyState icon={FileText} title="No employees match these filters" />
        ) : (
          <ReportComparison rows={comparisonRows} />
        )}
      </Section>
    </>
  );
}
