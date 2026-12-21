import { CheckCircle2, Clock, Hammer, Inbox, Megaphone, Newspaper, Palette, Send, ShieldCheck, Workflow } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { StatusBadge } from "@/components/app/badges";
import { StatCard } from "@/components/dashboard/widgets";
import { NewWorkItemButton } from "@/components/workflow/new-work-item-button";
import { PlatformIcon } from "@/components/workflow/platform-icon";
import { MarkPublishedButton, StageOwnerActions } from "@/components/workflow/workflow-actions";
import { listMyStages, listWorkItems } from "@/lib/data/workflow";
import { formatDate } from "@/lib/domain";
import { cn } from "@/lib/utils";
import { retentionHours } from "@/lib/verification-attachments";
import { DESTINATION_LABELS, PIPELINE_LABELS, STAGE_LABELS, WORKFLOW_LABELS, type PipelineStage, type WorkflowType } from "@/lib/workflow";

import { getPageContext } from "../_components/context";
import { countAttachments } from "@/lib/data/verification";
import { WorkItemRow, canCoordinate, loadFormOptions } from "./_shared";

export const metadata: Metadata = { title: "Workflow" };

const TABS: { key: string; type: WorkflowType; icon: typeof Newspaper; blurb: string }[] = [
  { key: "news", type: "NEWS", icon: Newspaper, blurb: "Receipt → writing → creatives → approval → publishing" },
  { key: "creative", type: "CREATIVE", icon: Palette, blurb: "Request → design → approval → handover to publishing" },
  { key: "digital", type: "DIGITAL", icon: Megaphone, blurb: "Website and social publishing, verification" },
];
const STAGE_ICONS = { RECEIVED: Inbox, PRODUCTION: Hammer, APPROVAL: Clock, PUBLISHING: Send, VERIFICATION: ShieldCheck, DONE: CheckCircle2, CANCELLED: Inbox } as const;
const ORDER: PipelineStage[] = ["RECEIVED", "PRODUCTION", "APPROVAL", "PUBLISHING", "VERIFICATION", "DONE"];

export default async function WorkflowPage({ searchParams }: PageProps<"/workflow">) {
  const params = await searchParams;
  const { session } = await getPageContext();
  const role = session.profile.role;

  // Individuals: their own stages and publishing tasks across every client.
  if (role === "INDIVIDUAL") {
    const mine = await listMyStages(session.user.id);
    return (
      <>
        <PageHeader title="My workflow" description="Your writing, creative and publishing stages across every client. Mark a stage completed when it is done, or submit it for review first." />
        {mine.length === 0 ? (
          <EmptyState icon={Workflow} title="No workflow stages" description="Stages assigned to you will appear here and in My Tasks." />
        ) : (
          <Section title={`Assigned to me (${mine.length})`} icon={Workflow}>
            <ul className="-my-2 divide-y divide-border/70">
              {mine.map((s) => (
                <li key={s.id} className="flex flex-wrap items-center justify-between gap-3 py-2.5">
                  <Link href={`/tasks/${s.id}`} className="min-w-0">
                    <span className="block text-xs text-muted-foreground">
                      {STAGE_LABELS[s.stageKind]} · {s.clientName ?? "Internal"}
                      {s.parentTitle ? ` · ${s.parentTitle}` : ""}
                      {s.publication?.scheduledAt ? ` · scheduled ${new Date(s.publication.scheduledAt).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" })}` : ""}
                      {s.dueDate ? ` · due ${formatDate(s.dueDate)}` : ""}
                    </span>
                    <span className="font-medium hover:underline">{s.title}</span>
                    {s.parentBrief ? <span className="line-clamp-2 block text-sm text-muted-foreground whitespace-pre-line">{s.parentBrief}</span> : null}
                    {s.references ? <span className="block text-xs text-info-foreground">{s.references} reference{s.references === 1 ? "" : "s"} from the coordinator</span> : null}
                  </Link>
                  <span className="flex items-center gap-2">
                    {s.parentId ? <Link href={`/workflow/${s.parentId}`} className="text-xs font-medium text-primary hover:underline">Shared workspace →</Link> : null}
                    {s.publication ? <PlatformIcon destination={s.publication.destination} className="size-5" /> : null}
                    <StatusBadge status={s.status} />
                    {s.publication && !s.publication.publishedAt && s.status !== "COMPLETED" ? (
                      <MarkPublishedButton publicationId={s.publication.id} destination={DESTINATION_LABELS[s.publication.destination]} />
                    ) : s.stageKind !== "PUBLISHING" ? (
                      <StageOwnerActions stageId={s.id} status={s.status} retentionHours={retentionHours()} kind={s.stageKind} />
                    ) : null}
                  </span>
                </li>
              ))}
            </ul>
          </Section>
        )}
      </>
    );
  }

  const tab = TABS.find((t) => t.key === params.dept) ?? TABS[0]!;
  const coordinator = canCoordinate(session);
  const [items, options] = await Promise.all([listWorkItems({ type: tab.type }), coordinator ? loadFormOptions() : null]);
  const files = await countAttachments(items.flatMap((i) => [i.id, ...i.stages.map((s) => s.id)]));
  const counts = new Map<PipelineStage, number>();
  for (const i of items) counts.set(i.pipeline, (counts.get(i.pipeline) ?? 0) + 1);
  const stageFilter = ORDER.find((s) => s.toLowerCase() === params.stage);
  const visible = stageFilter ? items.filter((i) => i.pipeline === stageFilter) : items.filter((i) => i.pipeline !== "CANCELLED");

  return (
    <>
      <PageHeader
        title="Workflow"
        description={role === "SUPER_ADMIN" ? "Read-only oversight of every request from receipt to verified publishing." : "Every request from receipt to verified publishing, in one place."}
        actions={
          <>
            <Link href="/workflow/publishing" className="text-sm font-medium text-primary hover:underline">Publishing queue →</Link>
            {options ? <NewWorkItemButton defaultType={tab.type} currentUserId={session.user.id} {...options} /> : null}
          </>
        }
      />
      <nav className="-mx-4 mb-5 flex gap-2 overflow-x-auto px-4 pb-1 sm:mx-0 sm:flex-wrap sm:overflow-visible sm:px-0 sm:pb-0" aria-label="Departments">
        {TABS.map((t) => (
          <Link
            key={t.key}
            href={`/workflow?dept=${t.key}`}
            aria-current={t.key === tab.key ? "page" : undefined}
            className={cn(
              "inline-flex min-h-11 shrink-0 items-center gap-2 rounded-lg border px-3 py-2 text-sm font-medium sm:min-h-0",
              t.key === tab.key ? "border-primary bg-brand-soft text-brand-soft-foreground" : "border-border bg-card hover:bg-accent",
            )}
          >
            <t.icon className="size-4" aria-hidden="true" /> {WORKFLOW_LABELS[t.type]}
          </Link>
        ))}
      </nav>
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
        {ORDER.map((s) => (
          <div key={s} className={cn("rounded-xl", stageFilter === s && "ring-2 ring-primary")}>
            <StatCard
              label={PIPELINE_LABELS[s]}
              value={counts.get(s) ?? 0}
              icon={STAGE_ICONS[s]}
              href={`/workflow?dept=${tab.key}${stageFilter === s ? "" : `&stage=${s.toLowerCase()}`}`}
              tone={s === "APPROVAL" || s === "VERIFICATION" ? "warning" : s === "DONE" ? "success" : "default"}
            />
          </div>
        ))}
      </div>
      <Section title={`${WORKFLOW_LABELS[tab.type]} items (${visible.length})`} icon={tab.icon} description={tab.blurb}>
        {visible.length === 0 ? (
          <p className="py-6 text-center text-sm text-muted-foreground">Nothing here{stageFilter ? " at this stage" : " yet"}.</p>
        ) : (
          <ul className="-mx-4 -my-4 divide-y divide-border/70 sm:-mx-5 sm:-my-5">
            {visible.map((i) => <WorkItemRow key={i.id} item={i} references={files.get(i.id) ?? 0} submissions={i.stages.reduce((n, s) => n + (files.get(s.id) ?? 0), 0)} />)}
          </ul>
        )}
      </Section>
    </>
  );
}
