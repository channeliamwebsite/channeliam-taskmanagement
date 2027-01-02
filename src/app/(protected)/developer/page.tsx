import type { Metadata } from "next";

import { PageHeader, Section } from "@/components/app/page-header";
import { ScheduledJobs } from "@/components/settings/scheduled-jobs";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { ROUTE_ROLES } from "@/lib/auth/roles";
import { getDiagnostics, listAppErrors, listOpenBugs } from "@/lib/data/diagnostics";
import { getScheduledJobs } from "@/lib/data/jobs";
import { formatDateTime } from "@/lib/domain";
import { cn } from "@/lib/utils";

import { getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "System health" };

const CHECKS: Record<string, string> = {
  logins_without_profile: "Logins without a profile",
  employees_without_hr_record: "Employees without an HR record",
  active_employees_without_workspace: "Active employees in no workspace",
  open_tasks_without_assignee: "Open tasks nobody is assigned to",
  attendance_open_since_an_earlier_day: "Attendance left open since an earlier day",
  leave_emails_failed_7_days: "Leave emails that failed (7 days)",
  browser_notification_devices_failing: "Devices failing to get notifications",
};

const mb = (bytes: number) => `${(bytes / 1024 / 1024).toFixed(1)} MB`;

/** Read-only diagnostics (081). Counts and sizes only: no employee, attendance or leave details. */
export default async function DeveloperPage() {
  await getPageContext(ROUTE_ROLES["/developer"]);
  const [d, errors, jobs, bugs] = await Promise.all([getDiagnostics(), listAppErrors(), getScheduledJobs(), listOpenBugs()]);

  return (
    <>
      <PageHeader title="System health" description="Read-only technical diagnostics. Nothing here changes data." />
      <div className="grid gap-4">
        <Section title="Database">
          <dl className="grid gap-3 text-sm sm:grid-cols-4">
            {[
              ["Migration level", d.migration ?? "Unknown"],
              ["Size", mb(d.database_bytes)],
              ["Connections", `${d.connections} of ${d.max_connections}`],
              ["App version", process.env.VERCEL_GIT_COMMIT_SHA?.slice(0, 7) ?? "Local"],
            ].map(([label, value]) => (
              <div key={label}>
                <dt className="text-muted-foreground">{label}</dt>
                <dd className="font-medium">{value}</dd>
              </div>
            ))}
          </dl>
        </Section>

        <Section title="Data checks">
          <ul className="divide-y text-sm">
            {Object.entries(d.checks).map(([key, count]) => (
              <li key={key} className="flex justify-between gap-3 py-2">
                <span>{CHECKS[key] ?? key}</span>
                <span className={cn("font-medium", count > 0 ? "text-amber-700" : "text-emerald-700")}>{count === 0 ? "OK" : count}</span>
              </li>
            ))}
          </ul>
        </Section>

        <Section title="Scheduled jobs">
          <ScheduledJobs jobs={jobs} readOnly />
        </Section>

        <Section title="Server errors" description="Last 30 days, grouped by hour. Personal data is removed before an error is stored.">
          {errors.length === 0 ? (
            <p className="text-sm text-muted-foreground">No errors recorded.</p>
          ) : (
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Last seen</TableHead>
                  <TableHead>Route</TableHead>
                  <TableHead>Error</TableHead>
                  <TableHead>Reference</TableHead>
                  <TableHead className="text-right">Times</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {errors.map((e) => (
                  <TableRow key={e.id}>
                    <TableCell className="whitespace-nowrap">{formatDateTime(e.last_seen_at)}</TableCell>
                    <TableCell className="font-mono text-xs">{e.route} ({e.kind})</TableCell>
                    <TableCell className="whitespace-normal">{e.message}{e.code ? ` · ${e.code}` : ""}</TableCell>
                    <TableCell className="font-mono text-xs">{e.digest ?? "—"}</TableCell>
                    <TableCell className="text-right">{e.occurrences}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </Section>

        <Section title={`Open bug reports (${bugs.length})`}>
          {bugs.length === 0 ? (
            <p className="text-sm text-muted-foreground">No open bug reports.</p>
          ) : (
            <ul className="grid gap-3 text-sm">
              {bugs.map((b) => (
                <li key={b.id} className="rounded-lg border p-3">
                  <p className="font-medium">{b.title}</p>
                  <p className="text-xs text-muted-foreground">{[formatDateTime(b.created_at), b.page].filter(Boolean).join(" · ")}</p>
                  <p className="mt-2 whitespace-pre-wrap">{b.description}</p>
                  {b.steps ? <p className="mt-2 whitespace-pre-wrap text-muted-foreground">{b.steps}</p> : null}
                </li>
              ))}
            </ul>
          )}
        </Section>

        <Section title="Largest tables">
          <ul className="divide-y text-sm">
            {d.tables.map((t) => (
              <li key={t.name} className="flex justify-between gap-3 py-2">
                <span className="font-mono text-xs">{t.name}</span>
                <span className="text-muted-foreground">about {t.rows} rows · {mb(t.bytes)}</span>
              </li>
            ))}
          </ul>
        </Section>
      </div>
    </>
  );
}
