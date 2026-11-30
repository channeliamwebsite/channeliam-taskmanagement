import { AlertTriangle, CheckCircle2, CircleDashed, ClipboardCheck, ListTodo } from "lucide-react";
import Link from "next/link";

import { Section, sectionLinkClass } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { formatDate, type TaskStatus } from "@/lib/domain";
import type { EmployeeSubmissionRow, DailySubmissionStats } from "@/lib/daily-tasks";
import type { TaskSummary } from "@/lib/data/tasks";

const STATUS_LABEL: Record<TaskStatus, string> = {
  TODO: "Not started",
  IN_PROGRESS: "In progress",
  IN_REVIEW: "Submitted",
  BLOCKED: "Blocked",
  COMPLETED: "Verified",
  CANCELLED: "Cancelled",
};

/**
 * Step 2: Admin / Operational Manager daily submission overview. Data is
 * already bounded to today's occurrences by the caller (listTodaysOccurrences,
 * src/lib/data/recurring-schedules.ts) -- the stat/employee-wise breakdown
 * below is pure client-side aggregation over that already-small set
 * (src/lib/daily-tasks.ts), not a new database round trip.
 */
export function DailySubmissionOverview({
  today,
  stats,
  employeeRows,
  taskRows,
}: {
  today: string;
  stats: DailySubmissionStats;
  employeeRows: EmployeeSubmissionRow[];
  taskRows: TaskSummary[];
}) {
  const head = "text-left text-[11px] font-medium tracking-wide text-muted-foreground uppercase";

  return (
    <div className="grid gap-6">
      <Section title="Daily Task Submission" icon={ClipboardCheck} description={`Recurring occurrences scheduled for ${formatDate(today)}`}>
        <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
          <StatCard label="Total scheduled" value={stats.total} icon={ListTodo} tone="info" />
          <StatCard label="Pending" value={stats.pending} icon={CircleDashed} tone="warning" />
          <StatCard label="Submitted for review" value={stats.submittedForReview} icon={ClipboardCheck} tone="violet" />
          <StatCard label="Awaiting verification" value={stats.awaitingVerification} icon={ClipboardCheck} tone="violet" />
          <StatCard label="Verified" value={stats.verified} icon={CheckCircle2} tone="success" />
          <StatCard label="Overdue" value={stats.overdue} icon={AlertTriangle} tone={stats.overdue ? "danger" : "default"} />
        </div>

        <div className="grid gap-6 xl:grid-cols-2">
          <div>
            <h3 className="mb-2 text-sm font-medium">Employee-wise progress</h3>
            {employeeRows.length ? (
              <div className="-mx-4 overflow-x-auto sm:-mx-5">
                <table className="w-full min-w-[28rem] text-sm">
                  <thead className={head}>
                    <tr className="border-b border-border/70">
                      <th className="px-4 py-2 font-medium sm:px-5">Employee</th>
                      <th className="px-3 py-2 text-right font-medium">Total</th>
                      <th className="px-3 py-2 text-right font-medium">Pending</th>
                      <th className="px-3 py-2 text-right font-medium">Submitted</th>
                      <th className="px-3 py-2 text-right font-medium">Verified</th>
                      <th className="px-4 py-2 text-right font-medium sm:px-5">Overdue</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-border/70">
                    {employeeRows.map((r) => (
                      <tr key={r.userId}>
                        <td className="px-4 py-2.5 font-medium sm:px-5">
                          <Link href={`/reports?employee=${r.userId}`} className="hover:underline">
                            {r.name}
                          </Link>
                        </td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{r.total}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{r.pending}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{r.submittedForReview}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums text-success-foreground">{r.verified}</td>
                        <td className={`px-4 py-2.5 text-right tabular-nums sm:px-5 ${r.overdue ? "font-semibold text-danger-foreground" : "text-muted-foreground"}`}>
                          {r.overdue}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <p className="text-sm text-muted-foreground">No recurring tasks scheduled today.</p>
            )}
          </div>

          <div>
            <div className="mb-2 flex items-center justify-between">
              <h3 className="text-sm font-medium">Task-wise submission status</h3>
              <Link href="/tasks?scope=all" className={sectionLinkClass}>
                View all →
              </Link>
            </div>
            {taskRows.length ? (
              <ul className="-my-1 divide-y divide-border/70">
                {taskRows.slice(0, 10).map((t) => (
                  <li key={t.id} className="flex items-center gap-3 py-2 text-sm">
                    <Link href={`/tasks/${t.id}`} className="min-w-0 flex-1 truncate font-medium hover:underline">
                      {t.title}
                    </Link>
                    <span className="shrink-0 truncate text-xs text-muted-foreground">
                      {t.assignees.map((a) => a.fullName || a.email || "Unknown").join(", ")}
                    </span>
                    <span className="shrink-0 rounded px-1.5 py-0.5 text-[11px] font-medium text-muted-foreground">{STATUS_LABEL[t.status]}</span>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="text-sm text-muted-foreground">Nothing to review yet.</p>
            )}
          </div>
        </div>
      </Section>
    </div>
  );
}
