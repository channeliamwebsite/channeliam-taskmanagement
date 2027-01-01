/**
 * TaskManagement 2.0 workflow vocabulary and turnaround maths (pure: no I/O).
 * The database (063/064) is the source of truth; these helpers only label
 * and measure what it recorded.
 */
import type { TaskStatus } from "@/lib/domain";

export const WORKFLOW_TYPES = ["NEWS", "CREATIVE", "DIGITAL"] as const;
export type WorkflowType = (typeof WORKFLOW_TYPES)[number];
export const STAGE_KINDS = ["WRITING", "CREATIVE", "REVIEW", "PUBLISHING", "OTHER"] as const;
export type StageKind = (typeof STAGE_KINDS)[number];
export const DESTINATIONS = ["WEBSITE", "INSTAGRAM", "FACEBOOK", "YOUTUBE", "LINKEDIN", "TWITTER"] as const;
export type Destination = (typeof DESTINATIONS)[number];
export type DepartmentCode = "NEWS" | "CREATIVE" | "DIGITAL";

export const WORKFLOW_LABELS: Record<WorkflowType, string> = { NEWS: "News", CREATIVE: "Creative", DIGITAL: "Digital & Website" };
export const STAGE_LABELS: Record<StageKind, string> = {
  WRITING: "Writing",
  CREATIVE: "Creative",
  REVIEW: "Review",
  PUBLISHING: "Publishing",
  OTHER: "Other",
};
export const DESTINATION_LABELS: Record<Destination, string> = {
  WEBSITE: "Website",
  INSTAGRAM: "Instagram",
  FACEBOOK: "Facebook",
  YOUTUBE: "YouTube",
  LINKEDIN: "LinkedIn",
  TWITTER: "X (Twitter)",
};
export const DEPARTMENT_FOR_WORKFLOW: Record<WorkflowType, DepartmentCode> = { NEWS: "NEWS", CREATIVE: "CREATIVE", DIGITAL: "DIGITAL" };

export const isWorkflowType = (v: unknown): v is WorkflowType => WORKFLOW_TYPES.includes(v as WorkflowType);
export const isStageKind = (v: unknown): v is StageKind => STAGE_KINDS.includes(v as StageKind);
export const isDestination = (v: unknown): v is Destination => DESTINATIONS.includes(v as Destination);

/**
 * Whether the viewer may set a task to Completed directly (Mark complete, the
 * status menu, the board). Mirrors validate_task_workflow (067): a production
 * stage is completed by its own assignee (owner), or by an Admin or Operational
 * Manager who manages the item; never by a Super Admin or anyone else. A
 * publishing stage completes through "Mark published". Ordinary tasks and
 * subtasks are unchanged. The database stays authoritative.
 */
export function canCompleteDirectly(stageKind: StageKind | null, role: string, managesItem: boolean, ownsStage = false): boolean {
  if (!stageKind) return true;
  if (stageKind === "PUBLISHING" || role === "SUPER_ADMIN") return false;
  return ownsStage || ((role === "ADMIN" || role === "OPERATIONAL_MANAGER") && managesItem);
}

/** Default stages offered when creating an item (editable in the form). */
export const STAGE_TEMPLATES: Record<WorkflowType, { kind: StageKind; title: string }[]> = {
  NEWS: [
    { kind: "WRITING", title: "Content writing" },
    { kind: "CREATIVE", title: "Poster" },
  ],
  CREATIVE: [{ kind: "CREATIVE", title: "Design" }],
  DIGITAL: [{ kind: "OTHER", title: "Prepare content" }],
};

// ---------------------------------------------------------------------------
// Pipeline position of a workflow item
// ---------------------------------------------------------------------------
export type PipelineStage = "RECEIVED" | "PRODUCTION" | "APPROVAL" | "PUBLISHING" | "VERIFICATION" | "DONE" | "CANCELLED";
export const PIPELINE_LABELS: Record<PipelineStage, string> = {
  RECEIVED: "Received",
  PRODUCTION: "In production",
  APPROVAL: "Submitted",
  PUBLISHING: "Publishing",
  VERIFICATION: "Ready to complete",
  DONE: "Published",
  CANCELLED: "Cancelled",
};

/** Step types offered for new work. Existing REVIEW steps keep working; new items have no approval step. */
export const NEW_STAGE_KINDS = STAGE_KINDS.filter((k) => k !== "PUBLISHING" && k !== "REVIEW");

export type PublicationState = { label: "Published" | "In progress" | "Pending"; note: string | null; late: boolean };
/** One platform's publishing status in three words, with the reason when it is still pending. */
export function publicationState(
  p: { publishedAt: string | null; taskId: string | null; taskStatus: TaskStatus | null; scheduledAt: string | null },
  now = Date.now(),
): PublicationState {
  if (p.publishedAt) return { label: "Published", note: null, late: false };
  if (!p.taskId) return { label: "Pending", note: "content not ready yet", late: false };
  const late = p.scheduledAt !== null && Date.parse(p.scheduledAt) < now;
  const note = late ? "past its scheduled time" : null;
  return { label: p.taskStatus === "IN_PROGRESS" ? "In progress" : "Pending", note, late };
}

export type StageLite = { stageKind: StageKind; status: TaskStatus };
export type PublicationLite = { isRequired: boolean; taskId: string | null; publishedAt: string | null; verifiedAt: string | null };

const closed = (s: TaskStatus) => s === "COMPLETED" || s === "CANCELLED";

export function pipelineStage(itemStatus: TaskStatus, stages: StageLite[], pubs: PublicationLite[]): PipelineStage {
  if (itemStatus === "CANCELLED") return "CANCELLED";
  if (itemStatus === "COMPLETED") return "DONE";
  const production = stages.filter((s) => s.stageKind !== "PUBLISHING");
  const required = pubs.filter((p) => p.isRequired);
  if (production.some((s) => !closed(s.status))) {
    if (production.every((s) => s.status === "TODO")) return "RECEIVED";
    if (production.filter((s) => !closed(s.status)).every((s) => s.status === "IN_REVIEW")) return "APPROVAL";
    return "PRODUCTION";
  }
  if (required.some((p) => !p.publishedAt)) return "PUBLISHING";
  if (required.some((p) => !p.verifiedAt)) return "VERIFICATION";
  return production.length || required.length ? "VERIFICATION" : "RECEIVED";
}

/** "Changes requested": a stage that went back from review to work and is not yet resubmitted. */
export function changesRequested(history: HistoryRow[]): boolean {
  const last = [...history].sort(byTime).at(-1);
  return !!last && last.fromStatus === "IN_REVIEW" && last.toStatus === "IN_PROGRESS";
}

// ---------------------------------------------------------------------------
// Durations
// ---------------------------------------------------------------------------
export type HistoryRow = { fromStatus: TaskStatus | null; toStatus: TaskStatus; changedAt: string };
export type TimeEntryLite = { startedAt: string; endedAt: string | null; durationMinutes: number | null };

const ms = (iso: string) => Date.parse(iso);
const byTime = (a: HistoryRow, b: HistoryRow) => ms(a.changedAt) - ms(b.changedAt);

export type StageMetrics = {
  /** From assignment (or creation) until work first started. */
  waitingMs: number;
  /** Time in IN_PROGRESS before the first revision. */
  productionMs: number;
  /** Time in IN_PROGRESS after a reviewer sent it back. */
  revisionMs: number;
  /** Time in IN_REVIEW (approval delay -- excluded from employee performance). */
  approvalMs: number;
  blockedMs: number;
  revisions: number;
  /** Timer time (time_entries), the only "active working time". */
  activeMs: number;
  /** Creation -> completion (or -> now when open). */
  totalMs: number;
  completed: boolean;
};

/**
 * Splits a task's recorded status history into the turnaround buckets.
 * `assignedAt` is the primary assignee's assigned_at (falls back to creation).
 */
export function stageMetrics(input: {
  createdAt: string;
  assignedAt?: string | null;
  completedAt: string | null;
  history: HistoryRow[];
  timeEntries?: TimeEntryLite[];
  now?: number;
}): StageMetrics {
  const now = input.now ?? Date.now();
  const rows = [...input.history].sort(byTime);
  const m: StageMetrics = {
    waitingMs: 0,
    productionMs: 0,
    revisionMs: 0,
    approvalMs: 0,
    blockedMs: 0,
    revisions: 0,
    activeMs: 0,
    totalMs: 0,
    completed: !!input.completedAt,
  };
  const start = Math.max(ms(input.createdAt), input.assignedAt ? ms(input.assignedAt) : 0);
  const firstWork = rows.find((r) => r.toStatus === "IN_PROGRESS" || r.toStatus === "IN_REVIEW" || r.toStatus === "COMPLETED");
  m.waitingMs = Math.max(0, (firstWork ? ms(firstWork.changedAt) : input.completedAt ? ms(input.completedAt) : now) - start);

  let revised = false;
  rows.forEach((r, i) => {
    if (r.fromStatus === "IN_REVIEW" && r.toStatus === "IN_PROGRESS") {
      m.revisions += 1;
      revised = true;
    }
    const end = i + 1 < rows.length ? ms(rows[i + 1]!.changedAt) : r.toStatus === "COMPLETED" || r.toStatus === "CANCELLED" ? ms(r.changedAt) : now;
    const span = Math.max(0, end - ms(r.changedAt));
    if (r.toStatus === "IN_PROGRESS") {
      if (revised) m.revisionMs += span;
      else m.productionMs += span;
    } else if (r.toStatus === "IN_REVIEW") m.approvalMs += span;
    else if (r.toStatus === "BLOCKED") m.blockedMs += span;
  });

  for (const e of input.timeEntries ?? []) {
    if (e.durationMinutes != null) m.activeMs += e.durationMinutes * 60_000;
    else if (!e.endedAt) m.activeMs += Math.max(0, now - ms(e.startedAt));
    else m.activeMs += Math.max(0, ms(e.endedAt) - ms(e.startedAt));
  }
  m.totalMs = Math.max(0, (input.completedAt ? ms(input.completedAt) : now) - ms(input.createdAt));
  return m;
}

export function sumMetrics(list: StageMetrics[]): StageMetrics & { count: number; completedCount: number } {
  const z = { waitingMs: 0, productionMs: 0, revisionMs: 0, approvalMs: 0, blockedMs: 0, revisions: 0, activeMs: 0, totalMs: 0, completed: false, count: 0, completedCount: 0 };
  for (const m of list) {
    z.waitingMs += m.waitingMs;
    z.productionMs += m.productionMs;
    z.revisionMs += m.revisionMs;
    z.approvalMs += m.approvalMs;
    z.blockedMs += m.blockedMs;
    z.revisions += m.revisions;
    z.activeMs += m.activeMs;
    z.totalMs += m.totalMs;
    z.count += 1;
    if (m.completed) z.completedCount += 1;
  }
  return z;
}

/** Work-item phases from stage/publishing timestamps. */
export function itemPhases(input: {
  createdAt: string;
  completedAt: string | null;
  productionDoneAt: string | null;
  publishedAts: (string | null)[];
  verifiedAts: (string | null)[];
  now?: number;
}) {
  const now = input.now ?? Date.now();
  const created = ms(input.createdAt);
  const prod = input.productionDoneAt ? ms(input.productionDoneAt) : null;
  const published = input.publishedAts.length && input.publishedAts.every(Boolean) ? Math.max(...input.publishedAts.map((p) => ms(p!))) : null;
  const verified = input.verifiedAts.length && input.verifiedAts.every(Boolean) ? Math.max(...input.verifiedAts.map((p) => ms(p!))) : null;
  return {
    productionMs: (prod ?? now) - created,
    publishingMs: prod === null ? 0 : (published ?? now) - prod,
    verificationMs: published === null ? 0 : (verified ?? now) - published,
    totalMs: (input.completedAt ? ms(input.completedAt) : now) - created,
  };
}

/** "3h 20m", "2d 4h", "45m", "—" for zero. */
export function formatDuration(msValue: number): string {
  if (!Number.isFinite(msValue) || msValue <= 0) return "—";
  const minutes = Math.round(msValue / 60_000);
  if (minutes < 60) return `${minutes}m`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours}h${minutes % 60 ? ` ${minutes % 60}m` : ""}`;
  const days = Math.floor(hours / 24);
  return `${days}d${hours % 24 ? ` ${hours % 24}h` : ""}`;
}

export const average = (totalMs: number, count: number) => (count ? totalMs / count : 0);
