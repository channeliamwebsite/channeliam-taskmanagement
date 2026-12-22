import { CheckCircle2, Clock, Hammer, Inbox, Megaphone, Newspaper, Palette, Send, ShieldCheck, Workflow } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { NewWorkItemButton } from "@/components/workflow/new-work-item-button";
import { MyWorkflowTable } from "@/components/workflow/my-workflow-table";
import { isNewsDesk, newsDeskInfo } from "@/lib/data/news-desk";
import { listMyStages, listWorkItems } from "@/lib/data/workflow";
import { cn } from "@/lib/utils";
import { retentionHours } from "@/lib/verification-attachments";
import { PIPELINE_LABELS, WORKFLOW_LABELS, type PipelineStage, type WorkflowType } from "@/lib/workflow";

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
    const [mine, newsDesk] = await Promise.all([listMyStages(session.user.id), isNewsDesk(session)]);
    // News Desk: content type from the item's stage titles (UI only).
    const desk = newsDesk ? await newsDeskInfo(mine.map((m) => ({ id: m.id, parentTaskId: m.parentId, stageKind: m.stageKind }))) : new Map();
    const rows = mine.map((m) => ({ ...m, contentType: desk.get(m.id)?.contentType ?? null }));
    return (
      <>
        <PageHeader title="My workflow" description={newsDesk ? "Your writing, creative and publishing stages for each story. Mark a stage completed when it is done, or submit it for review first." : "Your writing, creative and publishing stages across every client. Mark a stage completed when it is done, or submit it for review first."} />
        {mine.length === 0 ? (
          <EmptyState icon={Workflow} title="No workflow stages" description="Stages assigned to you will appear here and in My Tasks." />
        ) : (
          <Section title={`Assigned to me (${mine.length})`} icon={Workflow}>
            <MyWorkflowTable rows={rows} newsDesk={newsDesk} retentionHours={retentionHours()} />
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
