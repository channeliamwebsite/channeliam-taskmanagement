import { Briefcase, Building2, Clock, Gauge, Timer, Users } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { PageHeader, Section } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { loadTurnaround, type MetricRow } from "@/lib/data/workflow";
import { cn } from "@/lib/utils";
import { WORKFLOW_LABELS, average, formatDuration } from "@/lib/workflow";

import { getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "Turnaround" };
const RANGES = [7, 30, 90] as const;

function MetricTable({ rows, first, empty }: { rows: MetricRow[]; first: string; empty: string }) {
  if (!rows.length) return <p className="py-4 text-center text-sm text-muted-foreground">{empty}</p>;
  return (
    <div className="-mx-4 overflow-x-auto sm:-mx-5">
      <table className="w-full text-sm">
        <thead className="bg-surface/70 text-left text-xs text-muted-foreground">
          <tr>
            <th className="px-4 py-2 font-medium sm:px-5">{first}</th>
            <th className="px-3 py-2 text-right font-medium">Stages</th>
            <th className="px-3 py-2 text-right font-medium">Done</th>
            <th className="px-3 py-2 text-right font-medium" title="Timer time (time entries)">Active work</th>
            <th className="px-3 py-2 text-right font-medium" title="Assignment until work started">Avg waiting</th>
            <th className="px-3 py-2 text-right font-medium">Avg production</th>
            <th className="px-3 py-2 text-right font-medium">Revisions</th>
            <th className="px-3 py-2 text-right font-medium">Revision time</th>
            <th className="px-3 py-2 text-right font-medium" title="Time waiting in review -- not counted against the owner">Approval delay</th>
            <th className="px-4 py-2 text-right font-medium sm:px-5">Avg stage total</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-border/70">
          {rows.map((r) => (
            <tr key={r.key}>
              <td className="px-4 py-2.5 sm:px-5">
                <span className="font-medium">{r.label}</span>
                {r.sub ? <span className="block text-xs text-muted-foreground">{r.sub}</span> : null}
              </td>
              <td className="px-3 py-2.5 text-right tabular-nums">{r.items}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{r.completed}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(r.activeMs)}{r.unstagedMs ? <span className="block text-xs text-muted-foreground">+{formatDuration(r.unstagedMs)} unstaged</span> : null}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(average(r.waitingMs, r.items))}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(average(r.productionMs, r.items))}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{r.revisions || "—"}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(r.revisionMs)}</td>
              <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(r.approvalMs)}</td>
              <td className="px-4 py-2.5 text-right tabular-nums sm:px-5">{formatDuration(average(r.totalMs, r.items))}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export default async function AnalyticsPage({ searchParams }: PageProps<"/analytics">) {
  const params = await searchParams;
  await getPageContext(["SUPER_ADMIN", "ADMIN", "OPERATIONAL_MANAGER"]);
  const days = RANGES.find((r) => String(r) === params.days) ?? 30;
  const to = new Date();
  const from = new Date(to.getTime() - days * 86_400_000);
  const t = await loadTurnaround(from.toISOString(), to.toISOString());

  return (
    <>
      <PageHeader
        title="Turnaround"
        description={`Request-to-completion and time in each stage for work received in the last ${days} days. Active work comes from timers; approval waiting is shown separately.`}
        actions={
          <nav className="flex gap-1" aria-label="Period">
            {RANGES.map((r) => (
              <Link key={r} href={`/analytics?days=${r}`} aria-current={r === days ? "page" : undefined}
                className={cn("rounded-lg border px-3 py-1.5 text-sm", r === days ? "border-primary bg-brand-soft text-brand-soft-foreground" : "border-border bg-card hover:bg-accent")}>
                {r} days
              </Link>
            ))}
          </nav>
        }
      />
      <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-3 lg:grid-cols-6">
        <StatCard label="Workflow items" value={t.totals.items} icon={Gauge} hint={`${t.totals.completed} completed`} />
        <StatCard label="Avg request → done" value={formatDuration(t.totals.avgTotalMs)} icon={Clock} tone="info" />
        <StatCard label="Avg production" value={formatDuration(t.totals.avgProductionMs)} icon={Timer} />
        <StatCard label="Avg approval delay" value={formatDuration(t.totals.avgApprovalMs)} icon={Timer} tone="warning" />
        <StatCard label="Avg publishing" value={formatDuration(t.totals.avgPublishingMs)} icon={Timer} tone="violet" />
        <StatCard label="Avg verification" value={formatDuration(t.totals.avgVerificationMs)} icon={Timer} tone="warning" />
      </div>
      <div className="grid gap-6">
        <Section title="By department" icon={Building2}>
          <MetricTable rows={t.byDepartment} first="Department" empty="No workflow stages in this period." />
        </Section>
        <Section title="By employee (stage owner)" icon={Users} description="Approval delay is waiting on reviewers and is excluded from the owner's own time.">
          <MetricTable rows={t.byEmployee} first="Employee" empty="No workflow stages in this period." />
        </Section>
        <Section title="By client (workflow)" icon={Briefcase}>
          <MetricTable rows={t.byClient} first="Client" empty="No workflow items in this period." />
        </Section>
        <Section title="Slowest items" icon={Clock} description="Where the time went for each request (longest first).">
          {t.items.length === 0 ? (
            <p className="py-4 text-center text-sm text-muted-foreground">No workflow items in this period.</p>
          ) : (
            <div className="-mx-4 overflow-x-auto sm:-mx-5">
              <table className="w-full text-sm">
                <thead className="bg-surface/70 text-left text-xs text-muted-foreground">
                  <tr>
                    <th className="px-4 py-2 font-medium sm:px-5">Item</th>
                    <th className="px-3 py-2 text-right font-medium">Production</th>
                    <th className="px-3 py-2 text-right font-medium">Approval delay</th>
                    <th className="px-3 py-2 text-right font-medium">Revisions</th>
                    <th className="px-3 py-2 text-right font-medium">Publishing</th>
                    <th className="px-3 py-2 text-right font-medium">Verification</th>
                    <th className="px-4 py-2 text-right font-medium sm:px-5">Total</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-border/70">
                  {t.items.slice(0, 25).map((i) => (
                    <tr key={i.id}>
                      <td className="px-4 py-2.5 sm:px-5">
                        <Link href={`/workflow/${i.id}`} className="font-medium hover:underline">{i.title}</Link>
                        <span className="block text-xs text-muted-foreground">{WORKFLOW_LABELS[i.workflowType]} · {i.clientName ?? "Internal"}{i.completedAt ? "" : " · open"}</span>
                      </td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(i.productionMs)}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(i.approvalMs)}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{i.revisions || "—"}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(i.publishingMs)}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(i.verificationMs)}</td>
                      <td className="px-4 py-2.5 text-right font-medium tabular-nums sm:px-5">{formatDuration(i.totalMs)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Section>
        <Section title="Every client project: request → completion" icon={Briefcase} description="All other top-level tasks received in this period (non-workflow work included).">
          {t.clientProjects.length === 0 ? (
            <p className="py-4 text-center text-sm text-muted-foreground">No tasks in this period.</p>
          ) : (
            <div className="-mx-4 overflow-x-auto sm:-mx-5">
              <table className="w-full text-sm">
                <thead className="bg-surface/70 text-left text-xs text-muted-foreground">
                  <tr>
                    <th className="px-4 py-2 font-medium sm:px-5">Client</th>
                    <th className="px-3 py-2 font-medium">Project</th>
                    <th className="px-3 py-2 text-right font-medium">Tasks</th>
                    <th className="px-3 py-2 text-right font-medium">Completed</th>
                    <th className="px-3 py-2 text-right font-medium">Open</th>
                    <th className="px-4 py-2 text-right font-medium sm:px-5">Avg request → done</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-border/70">
                  {t.clientProjects.map((r) => (
                    <tr key={r.key}>
                      <td className="px-4 py-2.5 font-medium sm:px-5">{r.client}</td>
                      <td className="px-3 py-2.5">{r.project}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{r.tasks}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{r.completed}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{r.open}</td>
                      <td className="px-4 py-2.5 text-right tabular-nums sm:px-5">{formatDuration(r.avgCompletionMs)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Section>
      </div>
    </>
  );
}
