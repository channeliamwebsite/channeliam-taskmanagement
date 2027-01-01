import "server-only";

import { supabaseAttachmentStorage } from "@/lib/attachment-storage";
import { createClient } from "@/lib/supabase/server";
import { WRITING_PREFIX, type Writing, approvedSubmission, decodeWriting, withRevisions } from "@/lib/workflow-workspace";
import { FEEDBACK_PREFIX, isExpired, isKept } from "@/lib/verification-attachments";

export type VerificationAttachment = {
  id: string;
  taskId: string;
  kind: "IMAGE" | "VIDEO" | "LINK";
  name: string;
  url: string | null; // LINK: the https URL; IMAGE/VIDEO: short-lived signed URL (null once expired)
  description: string | null;
  sizeBytes: number | null;
  uploadedById: string | null;
  uploadedByName: string | null;
  createdAt: string;
  expiresAt: string | null; // null when kept permanently (approved or awaiting review)
  expired: boolean;
  submissionId: string | null;
};

const THUMB_SECONDS = 600;

/** Verification images and links on the given tasks, newest first (RLS: task access). */
export async function listVerificationAttachments(taskIds: string[]): Promise<VerificationAttachment[]> {
  if (!taskIds.length) return [];
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("task_attachments")
    .select("id, task_id, kind, file_name, file_url, storage_path, description, file_size, created_at, expires_at, expired_at, submission_id, uploaded_by, uploader:profiles!task_attachments_uploaded_by_fkey(full_name, email)")
    .in("task_id", taskIds.slice(0, 200))
    .in("kind", ["IMAGE", "VIDEO", "LINK"])
    .order("created_at", { ascending: false })
    .limit(300);
  if (error) {
    console.error("Verification attachments failed to load", error);
    return [];
  }
  const now = Date.now();
  const live = data.filter((r) => r.kind !== "LINK" && r.storage_path && !isExpired({ expiresAt: r.expires_at, expiredAt: r.expired_at }, now));
  const thumbs = await supabaseAttachmentStorage(supabase).signedUrls(live.map((r) => r.storage_path!), THUMB_SECONDS);
  return data.map((r) => {
    const expired = r.kind !== "LINK" && isExpired({ expiresAt: r.expires_at, expiredAt: r.expired_at }, now);
    const uploader = r.uploader as { full_name: string | null; email: string | null } | null;
    return {
      id: r.id,
      taskId: r.task_id,
      kind: r.kind as "IMAGE" | "VIDEO" | "LINK",
      name: r.file_name,
      url: r.kind === "LINK" ? r.file_url : expired ? null : (thumbs.get(r.storage_path ?? "") ?? null),
      description: r.description,
      sizeBytes: r.file_size,
      uploadedById: r.uploaded_by,
      uploadedByName: uploader?.full_name || uploader?.email || null,
      createdAt: r.created_at,
      expiresAt: isKept(r.expires_at) ? null : r.expires_at,
      expired,
      submissionId: r.submission_id,
    };
  });
}

export type TimelineEntry =
  | { type: "SUBMITTED"; at: string; round: number; attachments: VerificationAttachment[]; writing: Writing | null }
  | { type: "SHARED"; at: string; attachments: VerificationAttachment[] }
  /** The owner corrected the step after submitting it. */
  | { type: "REVISED"; at: string; attachments: VerificationAttachment[]; writing: Writing | null }
  | { type: "CHANGES"; at: string; feedback: string | null; by: string | null }
  | { type: "APPROVED"; at: string };
export type StageInput = { id: string; title: string; ownerName: string | null; ownerId?: string | null; kind?: string | null; status?: string | null };
export type StageAttachments = StageInput & {
  entries: TimelineEntry[];
  /** The submission later stages use, including the owner's corrections since. */
  approved: Extract<TimelineEntry, { type: "SUBMITTED" }> | null;
};
export type WorkflowAttachments = { brief: { title: string; description: string | null } | null; references: VerificationAttachment[]; stages: StageAttachments[] };

/**
 * Reference materials (attachments on the work item) and, per stage, a
 * revision timeline: submissions with their files, send-backs with reviewer
 * feedback, approval. Newest first. RLS decides what the caller sees.
 */
export async function loadWorkflowAttachments(
  itemId: string | null,
  stages: StageInput[],
): Promise<WorkflowAttachments> {
  const stageIds = stages.map((s) => s.id);
  const supabase = await createClient();
  const [attachments, history, comments, item, writings] = await Promise.all([
    listVerificationAttachments(itemId ? [itemId, ...stageIds] : stageIds),
    stageIds.length
      ? supabase.from("task_status_history").select("task_id, from_status, to_status, changed_at").in("task_id", stageIds).order("changed_at")
      : Promise.resolve({ data: [] as { task_id: string; from_status: string | null; to_status: string; changed_at: string }[] }),
    stageIds.length
      ? supabase
          .from("task_comments")
          .select("task_id, comment, created_at, author:profiles!task_comments_user_id_fkey(full_name, email)")
          .in("task_id", stageIds)
          .like("comment", `${FEEDBACK_PREFIX}%`)
          .order("created_at")
      : Promise.resolve({ data: [] as { task_id: string; comment: string; created_at: string; author: unknown }[] }),
    // The work brief; RLS returns it only to people with access to the item
    // (its stage owners reach it through 047's ancestor access).
    itemId ? supabase.from("tasks").select("title, description").eq("id", itemId).maybeSingle() : Promise.resolve({ data: null }),
    // Writing submissions (074): comments on WRITING stages by their owner.
    stageIds.length
      ? supabase.from("task_comments").select("task_id, user_id, comment, created_at").in("task_id", stageIds).like("comment", `${WRITING_PREFIX}%`).order("created_at")
      : Promise.resolve({ data: [] as { task_id: string; user_id: string; comment: string; created_at: string }[] }),
  ]);

  const result: StageAttachments[] = stages.map((stage) => {
    const groups = new Map<string, VerificationAttachment[]>();
    for (const a of attachments) if (a.taskId === stage.id) groups.set(a.submissionId ?? a.id, [...(groups.get(a.submissionId ?? a.id) ?? []), a]);
    const pending = [...groups.values()].map((g) => ({ at: g.reduce((m, a) => (a.createdAt < m ? a.createdAt : m), g[0].createdAt), files: g }));
    // Only the stage owner's own writing counts (anyone with access may comment).
    const drafts = (writings.data ?? [])
      .filter((c) => c.task_id === stage.id && (!stage.ownerId || c.user_id === stage.ownerId))
      .map((c) => ({ at: c.created_at, writing: decodeWriting(c.comment) }))
      .filter((d): d is { at: string; writing: Writing } => d.writing !== null);
    const notes = (comments.data ?? []).filter((c) => c.task_id === stage.id).map((c) => ({ ...c, used: false }));
    const entries: TimelineEntry[] = [];
    let round = 0;
    for (const h of (history.data ?? []).filter((r) => r.task_id === stage.id)) {
      if (h.to_status === "IN_REVIEW") {
        round++;
        const files = pending.filter((p) => p.at <= h.changed_at).flatMap((p) => p.files);
        for (let i = pending.length - 1; i >= 0; i--) if (pending[i].at <= h.changed_at) pending.splice(i, 1);
        const text = drafts.filter((d) => d.at <= h.changed_at).at(-1)?.writing ?? null;
        for (let i = drafts.length - 1; i >= 0; i--) if (drafts[i].at <= h.changed_at) drafts.splice(i, 1);
        entries.push({ type: "SUBMITTED", at: h.changed_at, round, attachments: files, writing: text });
      } else if ((h.from_status === "IN_REVIEW" || h.from_status === "COMPLETED") && h.to_status === "IN_PROGRESS") {
        const t = new Date(h.changed_at).getTime();
        const note = notes.find((n) => !n.used && Math.abs(new Date(n.created_at).getTime() - t) < 5 * 60_000);
        if (note) note.used = true;
        const author = note?.author as { full_name: string | null; email: string | null } | null | undefined;
        entries.push({ type: "CHANGES", at: h.changed_at, feedback: note ? note.comment.slice(FEEDBACK_PREFIX.length) : null, by: author?.full_name || author?.email || null });
      } else if (h.to_status === "COMPLETED") {
        entries.push({ type: "APPROVED", at: h.changed_at });
      }
    }
    // Files or text added after the last hand-off are corrections by the owner;
    // on a step that is not handed off they are simply shared files.
    const handedOff = entries.at(-1)?.type === "APPROVED" ? entries.at(-1)!.at : null;
    for (const p of pending) {
      if (handedOff && p.at > handedOff) entries.push({ type: "REVISED", at: p.at, attachments: p.files, writing: null });
      else entries.push({ type: "SHARED", at: p.at, attachments: p.files });
    }
    for (const d of drafts) if (handedOff && d.at > handedOff) entries.push({ type: "REVISED", at: d.at, attachments: [], writing: d.writing });
    for (const n of notes.filter((x) => !x.used)) {
      const author = n.author as { full_name: string | null; email: string | null } | null;
      entries.push({ type: "CHANGES", at: n.created_at, feedback: n.comment.slice(FEEDBACK_PREFIX.length), by: author?.full_name || author?.email || null });
    }
    entries.sort((a, b) => (a.at < b.at ? 1 : -1));
    const approved = approvedSubmission(entries) as Extract<TimelineEntry, { type: "SUBMITTED" }> | null;
    return { ...stage, entries, approved: withRevisions(approved, entries.filter((e) => e.type === "REVISED")) };
  });
  const brief = item.data as { title: string; description: string | null } | null;
  return { brief: brief ?? null, references: itemId ? attachments.filter((a) => a.taskId === itemId) : [], stages: result };
}

/** Attachment counts per task (rows, expired included), for list views. RLS-scoped. */
export async function countAttachments(taskIds: string[]): Promise<Map<string, number>> {
  const counts = new Map<string, number>();
  if (!taskIds.length) return counts;
  const supabase = await createClient();
  for (let i = 0; i < taskIds.length; i += 200) {
    const { data, error } = await supabase.from("task_attachments").select("task_id").in("task_id", taskIds.slice(i, i + 200)).neq("kind", "FILE");
    if (error) {
      console.error("[data] attachment counts:", error.code, error.message);
      return counts;
    }
    for (const r of data ?? []) counts.set(r.task_id, (counts.get(r.task_id) ?? 0) + 1);
  }
  return counts;
}
