import { ChevronRight, Clock, FileText, History, Layers, Palette, Paperclip, PenLine, Send } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";

import { PriorityBadge, StatusBadge } from "@/components/app/badges";
import { PageHeader, Section } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { Badge } from "@/components/ui/badge";
import { PlatformLabel } from "@/components/workflow/platform-icon";
import { AddPublicationButton, EditPublicationButton } from "@/components/workflow/publication-plan";
import { AttachmentGrid, SubmissionTimeline, WritingView } from "@/components/workflow/verification-attachments";
import { AddReferenceButton } from "@/components/workflow/verification-submit";
import { WorkItemManage } from "@/components/workflow/work-item-manage";
import { HandoverButton, MarkPublishedButton, StageOwnerActions, StageReviewActions, VerifyButton } from "@/components/workflow/workflow-actions";
import { getTask } from "@/lib/data/tasks";
import { loadWorkflowAttachments } from "@/lib/data/verification";
import { retentionHours } from "@/lib/verification-attachments";
import { workspacePhases } from "@/lib/workflow-workspace";
import { getWorkItem } from "@/lib/data/workflow";
import { formatDate, formatDateTime } from "@/lib/domain";
import { DESTINATIONS, DESTINATION_LABELS, STAGE_LABELS, WORKFLOW_LABELS, formatDuration, itemPhases, stageMetrics } from "@/lib/workflow";

import { getPageContext } from "../../_components/context";
import { PipelineBadge, canCoordinate, loadFormOptions, pubState } from "../_shared";

export const metadata: Metadata = { title: "Workflow item" };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default async function WorkItemPage({ params, searchParams }: PageProps<"/workflow/[itemId]">) {
  const { itemId } = await params;
  const openReferences = (await searchParams).references === "1";
  if (!UUID.test(itemId)) notFound();
  const { session } = await getPageContext();
  const found = await getWorkItem(itemId);
  if (!found) notFound(); // missing or not visible (RLS)
  const { item } = found;
  const me = session.user.id;
  const readOnly = session.profile.role === "SUPER_ADMIN";
  const coordinator = canCoordinate(session);

  const production = item.stages.filter((s) => s.stageKind !== "PUBLISHING");
  // Approve / Request changes only for someone the database will let approve
  // this stage (063 guard + task edit rights), never a button that can only fail.
  const reviewable = readOnly || !coordinator ? [] : production.filter((s) => s.status === "IN_REVIEW" && s.ownerId !== me);
  const approvable = new Set(
    (await Promise.all(reviewable.map((s) => getTask(s.id, session)))).filter((t) => t?.permissions.canComplete).map((t) => t!.id),
  );
  const productionDoneAt =
    production.length && production.every((s) => s.status === "COMPLETED" || s.status === "CANCELLED")
      ? production.map((s) => s.completedAt).filter(Boolean).sort().at(-1) ?? null
      : null;
  const required = item.publications.filter((p) => p.isRequired);
  const phases = itemPhases({
    createdAt: item.createdAt, completedAt: item.completedAt, productionDoneAt,
    publishedAts: required.map((p) => p.publishedAt), verifiedAts: required.map((p) => p.verifiedAt),
  });
  // Plan editing (064 guard: the item's manager only, before publication).
  const planOpen = !readOnly && coordinator && item.status !== "COMPLETED" && item.status !== "CANCELLED";
  const members = planOpen ? (await loadFormOptions()).members : [];
  const unplanned = DESTINATIONS.filter((d) => !item.publications.some((p) => p.destination === d));
  const files = await loadWorkflowAttachments(
    item.id,
    production.map((s) => ({ id: s.id, title: s.title, ownerName: s.ownerName, ownerId: s.ownerId, kind: s.stageKind, status: s.status })),
  );
  const writingStages = files.stages.filter((s) => s.kind === "WRITING");
  const creativeStages = files.stages.filter((s) => s.kind === "CREATIVE");
  const approvedWriting = writingStages.map((s) => s.approved?.writing).filter((w) => w != null);
  const approvedCreative = creativeStages.flatMap((s) => s.approved?.attachments ?? []);
  const lastWriting = (id: string) => {
    const e = files.stages.find((s) => s.id === id)?.entries.find((x) => x.type === "SUBMITTED" && x.writing);
    return e && e.type === "SUBMITTED" ? e.writing : null;
  };
  const steps = workspacePhases({
    writing: production.filter((s) => s.stageKind === "WRITING").map((s) => s.status),
    creative: production.filter((s) => s.stageKind === "CREATIVE").map((s) => s.status),
    publications: item.publications,
    completed: item.status === "COMPLETED",
  });
  const submitted = files.stages.some((s) => s.entries.some((e) => e.type !== "APPROVED"));
  // Delete only before any work (073 guard re-checks comments/attachments too); otherwise cancel.
  const hasHistory = production.some((s) => s.status !== "TODO" || s.revisions > 0) || item.publications.some((p) => p.publishedAt) || files.references.length > 0 || submitted;
  const manage = !readOnly && coordinator;
  const closed = item.status === "COMPLETED" || item.status === "CANCELLED";
  const pendingHandover = item.publications.some((p) => !p.taskId) && item.status !== "COMPLETED" && item.status !== "CANCELLED";

  return (
    <>
      <PageHeader
        title={item.title}
        description={`${WORKFLOW_LABELS[item.workflowType]} · ${item.clientName ?? "Internal"} · ${item.projectName ?? ""}${item.ownerName ? ` · coordinator ${item.ownerName}` : ""}`}
        actions={
          <span className="flex flex-wrap items-center gap-2">
            <PipelineBadge stage={item.pipeline} />
            <PriorityBadge priority={item.priority} />
            {readOnly ? <Badge variant="neutral">Read-only</Badge> : null}
            {manage ? (
              <WorkItemManage
                item={{ id: item.id, title: item.title, description: item.description, priority: item.priority, dueDate: item.dueDate, stageCount: item.stages.length, publicationCount: item.publications.length }}
                canDelete={!hasHistory && item.createdBy === me}
                canCancel={!closed}
              />
            ) : null}
          </span>
        }
      >
        <Link href={`/workflow?dept=${item.workflowType.toLowerCase()}`} className="mb-2 inline-block text-xs font-medium text-muted-foreground hover:text-foreground hover:underline">
          ← {WORKFLOW_LABELS[item.workflowType]} workflow
        </Link>
      </PageHeader>

      <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-4">
        <StatCard label="Production" value={formatDuration(phases.productionMs)} icon={Layers} hint="Received → last stage approved" />
        <StatCard label="Publishing" value={formatDuration(phases.publishingMs)} icon={Send} hint="Approved → last required post live" />
        <StatCard label="Verification" value={formatDuration(phases.verificationMs)} icon={Clock} hint="Live → verified" tone="warning" />
        <StatCard label={item.completedAt ? "Total turnaround" : "Open for"} value={formatDuration(phases.totalMs)} icon={Clock} tone={item.completedAt ? "success" : "info"} hint={`Received ${formatDateTime(item.createdAt)}`} />
      </div>

      <div className="grid gap-6">
        <Section title="Overview & brief" icon={FileText} description="One shared workspace: everyone on this item sees the same brief, materials and approved work.">
          <ol className="mb-4 flex flex-wrap items-center gap-1.5 text-sm" aria-label="Workflow progress">
            {steps.map((p, i) => (
              <li key={p.key} className="flex items-center gap-1.5">
                <span className={`rounded-full px-2.5 py-1 font-medium ${p.state === "done" ? "bg-emerald-500/15 text-emerald-700 dark:text-emerald-300" : p.state === "active" ? "bg-primary/15 text-primary" : "bg-muted text-muted-foreground"}`}>
                  {p.state === "done" ? "✓ " : ""}{p.label}
                </span>
                {i < steps.length - 1 ? <ChevronRight className="size-4 text-muted-foreground" aria-hidden="true" /> : null}
              </li>
            ))}
          </ol>
          {item.description ? (
            <p className="text-sm whitespace-pre-wrap break-words">{item.description}</p>
          ) : (
            <p className="text-sm text-muted-foreground">No brief written yet.</p>
          )}
        </Section>

        <Section
          title={`Reference materials${files.references.length ? ` (${files.references.length})` : ""}`}
          icon={Paperclip}
          description={`Briefing images and links from the coordinator for everyone on this item. Reference images are available for ${retentionHours()} hours; links stay.`}
          action={manage && !closed ? <AddReferenceButton itemId={item.id} retentionHours={retentionHours()} defaultOpen={openReferences} /> : null}
        >
          <AttachmentGrid items={files.references} empty="No reference materials yet." />
        </Section>

        <Section title="Stage assignments and progress" icon={Layers} description="Each stage has one accountable owner. Approval delay is shown separately and never counted against the owner.">
          {production.length === 0 ? (
            <p className="text-sm text-muted-foreground">No production stages.</p>
          ) : (
            <div className="-mx-4 overflow-x-auto sm:-mx-5">
              <table className="w-full text-sm">
                <thead className="bg-surface/70 text-left text-xs text-muted-foreground">
                  <tr>
                    <th className="px-4 py-2 font-medium sm:px-5">Stage</th>
                    <th className="px-3 py-2 font-medium">Owner</th>
                    <th className="px-3 py-2 font-medium">Status</th>
                    <th className="px-3 py-2 text-right font-medium">Waiting</th>
                    <th className="px-3 py-2 text-right font-medium">Working</th>
                    <th className="px-3 py-2 text-right font-medium">Revisions</th>
                    <th className="px-3 py-2 text-right font-medium">Approval delay</th>
                    <th className="px-4 py-2 sm:px-5"><span className="sr-only">Actions</span></th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-border/70">
                  {production.map((s) => {
                    const m = stageMetrics({ createdAt: s.createdAt, assignedAt: s.assignedAt, completedAt: s.completedAt, history: s.history });
                    return (
                      <tr key={s.id}>
                        <td className="px-4 py-2.5 sm:px-5">
                          <Link href={`/tasks/${s.id}`} className="font-medium hover:underline">{s.title}</Link>
                          <span className="block text-xs text-muted-foreground">{STAGE_LABELS[s.stageKind]}{s.dueDate ? ` · due ${formatDate(s.dueDate)}` : ""}</span>
                        </td>
                        <td className="px-3 py-2.5">{s.ownerName ?? "—"}</td>
                        <td className="px-3 py-2.5">
                          {s.changesRequested ? <Badge variant="warning">Changes requested</Badge> : <StatusBadge status={s.status} />}
                        </td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(m.waitingMs)}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(m.productionMs + m.revisionMs)}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{m.revisions || "—"}</td>
                        <td className="px-3 py-2.5 text-right tabular-nums">{formatDuration(m.approvalMs)}</td>
                        <td className="px-4 py-2.5 text-right sm:px-5">
                          {readOnly ? null : approvable.has(s.id) ? (
                            <StageReviewActions stageId={s.id} />
                          ) : s.ownerId === me ? (
                            <StageOwnerActions stageId={s.id} status={s.status} retentionHours={retentionHours()} revision={s.changesRequested} kind={s.stageKind} lastWriting={lastWriting(s.id)} />
                          ) : null}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </Section>

        {writingStages.length ? (
          <Section title="Writing" icon={PenLine} description="Headlines, captions and copy. Once approved, the writing is available here to the creative and posting team.">
            <div className="grid gap-4">
              {writingStages.map((s) => {
                const draft = lastWriting(s.id);
                return (
                  <div key={s.id} className="grid gap-2">
                    <p className="text-sm font-medium">{s.title} <span className="font-normal text-muted-foreground">· {s.ownerName ?? "Unassigned"}</span></p>
                    {s.approved?.writing ? (
                      <><Badge variant="success" className="w-fit">Approved writing</Badge><WritingView writing={s.approved.writing} prominent /></>
                    ) : draft ? (
                      <><Badge variant="warning" className="w-fit">Latest version · awaiting approval</Badge><WritingView writing={draft} /></>
                    ) : (
                      <p className="text-sm text-muted-foreground">Nothing submitted yet.</p>
                    )}
                  </div>
                );
              })}
            </div>
          </Section>
        ) : null}

        {creativeStages.length ? (
          <Section title="Creative" icon={Palette} description="Final images, videos and design links. Approved creative is kept and shared with the posting team.">
            <div className="grid gap-4">
              {approvedWriting.length ? (
                <details className="rounded-lg border border-border/70 p-3">
                  <summary className="cursor-pointer text-sm font-medium">Approved writing to use in the design</summary>
                  <div className="mt-3 grid gap-3">{approvedWriting.map((w, i) => <WritingView key={i} writing={w} />)}</div>
                </details>
              ) : null}
              {creativeStages.map((s) => {
                const latest = s.entries.find((e) => e.type === "SUBMITTED");
                return (
                  <div key={s.id} className="grid gap-2">
                    <p className="text-sm font-medium">{s.title} <span className="font-normal text-muted-foreground">· {s.ownerName ?? "Unassigned"}</span></p>
                    {s.approved ? (
                      <><Badge variant="success" className="w-fit">Approved creative</Badge><AttachmentGrid items={s.approved.attachments} empty="Approved without files." /></>
                    ) : latest && latest.type === "SUBMITTED" ? (
                      <><Badge variant="warning" className="w-fit">Latest version · awaiting approval</Badge><AttachmentGrid items={latest.attachments} empty="No files in this submission." /></>
                    ) : (
                      <p className="text-sm text-muted-foreground">Nothing submitted yet.</p>
                    )}
                  </div>
                );
              })}
            </div>
          </Section>
        ) : null}

        <Section
          title="Posting"
          icon={Send}
          description="One posting stage for every selected platform. Each platform is still published and verified separately; the item completes when every required platform is verified by someone other than its publisher."
          action={
            <span className="flex flex-wrap gap-1.5">
              {planOpen ? <AddPublicationButton itemId={item.id} available={unplanned} members={members} /> : null}
              {!readOnly && coordinator && pendingHandover ? <HandoverButton itemId={item.id} /> : null}
            </span>
          }
        >
          {item.publications.length === 0 ? (
            <p className="text-sm text-muted-foreground">No platforms selected for posting.</p>
          ) : (
            <>
            <div className="mb-4 grid gap-3 rounded-lg border border-primary/30 bg-primary/5 p-3">
              <p className="text-sm font-medium">Ready to post: everything the posting team needs</p>
              {approvedWriting.length ? approvedWriting.map((w, i) => <WritingView key={i} writing={w} prominent />) : <p className="text-xs text-muted-foreground">Caption: waiting for approved writing.</p>}
              {approvedCreative.length ? <AttachmentGrid items={approvedCreative} /> : <p className="text-xs text-muted-foreground">Creative: waiting for approved creative.</p>}
              {files.references.some((a) => a.kind === "LINK") ? (
                <div className="grid gap-1"><span className="text-xs font-medium text-muted-foreground uppercase">Reference links</span><AttachmentGrid items={files.references.filter((a) => a.kind === "LINK")} /></div>
              ) : null}
              <p className="text-xs text-muted-foreground">Publishing instructions: follow the brief above; the scheduled time for each platform is shown below.</p>
            </div>
            <div className="mb-3 grid gap-2 rounded-lg border border-border/70 bg-surface/50 p-3">
              <div className="flex flex-wrap items-center gap-2 text-sm">
                <span className="font-medium">Posting</span>
                <span className="text-muted-foreground">
                  · {item.publications.length === DESTINATIONS.length ? "All platforms" : `${item.publications.length} platform${item.publications.length === 1 ? "" : "s"}`}
                  {` · ${item.publications.filter((p) => p.verifiedAt).length}/${item.publications.length} verified`}
                </span>
              </div>
              <div className="flex flex-wrap gap-1.5">
                {item.publications.map((p) => (
                  <Badge key={p.id} variant={pubState(p).tone} className="gap-1">
                    <PlatformLabel destination={p.destination} /> · {pubState(p).label}
                  </Badge>
                ))}
              </div>
            </div>
            <ul className="-my-2 divide-y divide-border/70">
              {item.publications.map((p) => {
                const st = pubState(p);
                const owner = p.taskOwnerId ?? p.assigneeId;
                return (
                  <li key={p.id} className="grid gap-2 py-3 sm:grid-cols-[1fr_auto] sm:items-center">
                    <div className="grid gap-0.5 text-sm">
                      <span className="flex flex-wrap items-center gap-2">
                        <PlatformLabel destination={p.destination} className="font-medium" />
                        <Badge variant={st.tone}>{st.label}</Badge>
                        {!p.isRequired ? <Badge variant="neutral">Optional</Badge> : null}
                        {p.taskId ? <Link href={`/tasks/${p.taskId}`} className="text-xs text-primary hover:underline">task →</Link> : null}
                      </span>
                      <span className="text-xs text-muted-foreground">
                        Publisher: {p.taskOwnerName ?? p.assigneeName ?? "coordinator"}
                        {p.scheduledAt ? ` · scheduled ${formatDateTime(p.scheduledAt)}` : ""}
                        {p.publishedAt ? ` · published ${formatDateTime(p.publishedAt)} by ${p.publishedByName ?? "—"}` : ""}
                        {p.verifiedAt ? ` · verified ${formatDateTime(p.verifiedAt)} by ${p.verifiedByName ?? "—"}` : ""}
                      </span>
                      {p.publishedUrl ? (
                        <a href={p.publishedUrl} target="_blank" rel="noopener noreferrer" className="truncate text-xs text-primary hover:underline">{p.publishedUrl}</a>
                      ) : null}
                    </div>
                    {readOnly ? null : (
                      <span className="flex flex-wrap gap-1.5">
                        {planOpen && !p.publishedAt ? <EditPublicationButton publication={p} members={members} /> : null}
                        {p.taskId && !p.publishedAt && (owner === me || coordinator) ? <MarkPublishedButton publicationId={p.id} destination={DESTINATION_LABELS[p.destination]} /> : null}
                        {p.publishedAt && !p.verifiedAt && coordinator && p.publishedBy !== me ? <VerifyButton publicationId={p.id} /> : null}
                        {p.publishedAt && !p.verifiedAt && p.publishedBy === me ? <span className="text-xs text-muted-foreground">Awaiting another verifier</span> : null}
                      </span>
                    )}
                  </li>
                );
              })}
            </ul>
            </>
          )}
        </Section>

        <Section title="Activity & revision history" icon={History} description="Every submission and revision with its writing and files, the reviewer's requested changes and approvals, newest first. Expired files keep their record.">
          <SubmissionTimeline stages={files.stages} />
        </Section>

        <p className="text-xs text-muted-foreground">
          Status <StatusBadge status={item.status} /> · <Link href={`/tasks/${item.id}`} className="hover:underline">open as a task (comments, files, timer)</Link>
        </p>
      </div>
    </>
  );
}
