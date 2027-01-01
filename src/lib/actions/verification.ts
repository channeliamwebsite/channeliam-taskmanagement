"use server";

import { refresh } from "@/lib/refresh-all";
import { supabaseAttachmentStorage } from "@/lib/attachment-storage";
import { isExpired, retentionHours, validateSubmission } from "@/lib/verification-attachments";
import { cleanWriting, encodeWriting } from "@/lib/workflow-workspace";

import { NOT_PERMITTED, dbError, fail, getActor, isUuid, ok, type ActionResult } from "./shared";
import { updateTaskStatus } from "./tasks";

/** Workflow production stages hand off on submit; no approval step. */
const HANDOFF_KINDS = new Set(["WRITING", "CREATIVE"]);

/**
 * Hands a submitted stage off: IN_REVIEW -> COMPLETED by its owner (067). The
 * IN_REVIEW step stays so the status history records the submission (the
 * revision timeline and 074's file retention read it); completing it shares
 * the work with the next stage and, after the last production stage, starts
 * the publishing handover (064).
 */
async function handOff(stageId: string): Promise<ActionResult> {
  const done = await updateTaskStatus(stageId, "COMPLETED");
  if (done.ok) return done;
  return fail(`Your work was submitted, but the stage could not be completed: ${done.error} Use Mark completed to hand it off.`);
}

/**
 * Sends a stage for verification (existing IN_PROGRESS -> IN_REVIEW
 * transition) together with uploaded images and links. Attachments are
 * recorded first (public.add_verification_attachments re-checks access,
 * ownership, type and size); if the status change then fails they are
 * removed again so no half-submitted records remain.
 */
export async function submitForVerification(stageId: string, items: unknown): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  if (!isUuid(stageId)) return fail("Invalid task.");
  const parsed = validateSubmission(stageId, items);
  if (!parsed.ok) return fail(parsed.error);
  const { data: stage } = await actor.supabase.from("tasks").select("stage_kind, parent_task_id, status").eq("id", stageId).maybeSingle();
  const handsOff = Boolean(stage?.parent_task_id && stage.stage_kind && HANDOFF_KINDS.has(stage.stage_kind));
  // Any other step is simply done when its owner submits it: no "in review"
  // stop, which would ask someone to approve it.
  const next = stage?.parent_task_id && !handsOff ? "COMPLETED" : "IN_REVIEW";

  const submission = crypto.randomUUID();
  if (parsed.items.length) {
    const { error } = await actor.supabase.rpc("add_verification_attachments", {
      p_task: stageId,
      p_submission: submission,
      p_items: parsed.items,
      p_retention_hours: retentionHours(),
    });
    if (error) return fail(dbError(error, "Could not save the attachments."));
  }

  // No separate Start step: submitting untouched work starts it first.
  const started = stage?.status === "TODO" ? await updateTaskStatus(stageId, "IN_PROGRESS") : ok();
  const status = started.ok ? await updateTaskStatus(stageId, next) : started;
  if (!status.ok && parsed.items.length) {
    await actor.supabase.from("task_attachments").delete().eq("task_id", stageId).eq("submission_id", submission);
    const paths = parsed.items.flatMap((i) => (i.kind !== "LINK" ? [i.path] : []));
    await supabaseAttachmentStorage(actor.supabase).remove(paths);
  }
  if (!status.ok || !handsOff) return status;
  return handOff(stageId);
}

/**
 * Writing stage (074): submits headline / caption / description and hands it
 * off to the creative and posting team (no approval step).
 * Stored as a comment on the stage (permanent, visible to every workflow
 * participant through 074's read policies), then the same IN_PROGRESS ->
 * IN_REVIEW transition as any submission. Only the stage's own assignee may
 * submit; on a failed status change the comment is removed again.
 */
export async function submitWriting(stageId: string, input: unknown, items: unknown = []): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  if (!isUuid(stageId)) return fail("Invalid task.");
  const writing = cleanWriting(input);
  if (!writing.ok) return fail(writing.error);
  const parsed = validateSubmission(stageId, items);
  if (!parsed.ok) return fail(parsed.error);

  const { data: stage } = await actor.supabase
    .from("tasks")
    .select("id, stage_kind, status, assignees:task_assignees!task_assignees_task_id_fkey(user_id)")
    .eq("id", stageId)
    .maybeSingle();
  const assignees = (stage?.assignees ?? []) as { user_id: string }[];
  if (!stage || stage.stage_kind !== "WRITING" || !assignees.some((a) => a.user_id === actor.userId)) return fail(NOT_PERMITTED);
  if (stage.status !== "IN_PROGRESS" && stage.status !== "TODO") return fail("This writing is already submitted or blocked. Refresh the page and try again.");

  const { data: note, error } = await actor.supabase
    .from("task_comments")
    .insert({ task_id: stageId, user_id: actor.userId, comment: encodeWriting(writing.writing) })
    .select("id")
    .single();
  if (error || !note) return fail(dbError(error, "Could not save the writing."));

  const submission = crypto.randomUUID();
  if (parsed.items.length) {
    const { error: rpcError } = await actor.supabase.rpc("add_verification_attachments", {
      p_task: stageId, p_submission: submission, p_items: parsed.items, p_retention_hours: retentionHours(),
    });
    if (rpcError) {
      await actor.supabase.from("task_comments").delete().eq("id", note.id);
      return fail(dbError(rpcError, "Could not save the attachments."));
    }
  }
  const started = stage.status === "TODO" ? await updateTaskStatus(stageId, "IN_PROGRESS") : ok();
  const status = started.ok ? await updateTaskStatus(stageId, "IN_REVIEW") : started;
  if (!status.ok) {
    await actor.supabase.from("task_comments").delete().eq("id", note.id);
    if (parsed.items.length) {
      await actor.supabase.from("task_attachments").delete().eq("task_id", stageId).eq("submission_id", submission);
      await supabaseAttachmentStorage(actor.supabase).remove(parsed.items.flatMap((i) => (i.kind !== "LINK" ? [i.path] : [])));
    }
    return status;
  }
  return handOff(stageId);
}

/**
 * The stage's owner corrects work already handed off, without reopening the
 * stage: new text (null = unchanged), added files and links, and removal of
 * files they uploaded. Later stages and the publisher see the latest version;
 * earlier texts stay in the history. Possible until the item is completed.
 */
export async function reviseSubmission(stageId: string, input: unknown, items: unknown = [], removeIds: unknown = []): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  if (!isUuid(stageId)) return fail("Invalid task.");
  const writing = input === null || input === undefined ? null : cleanWriting(input);
  if (writing && !writing.ok) return fail(writing.error);
  const parsed = validateSubmission(stageId, items);
  if (!parsed.ok) return fail(parsed.error);
  const remove = Array.isArray(removeIds) ? [...new Set(removeIds)] : [];
  if (remove.length > 50 || !remove.every((id): id is string => typeof id === "string" && isUuid(id))) return fail("Invalid files.");
  if (!writing && !parsed.items.length && !remove.length) return ok();

  const { data: stage } = await actor.supabase
    .from("tasks")
    .select("id, stage_kind, status, parent_task_id, assignees:task_assignees!task_assignees_task_id_fkey(user_id)")
    .eq("id", stageId)
    .maybeSingle();
  const assignees = (stage?.assignees ?? []) as { user_id: string }[];
  if (!stage?.parent_task_id || !assignees.some((a) => a.user_id === actor.userId)) return fail(NOT_PERMITTED);
  if (stage.stage_kind !== "WRITING" && stage.stage_kind !== "CREATIVE") return fail(NOT_PERMITTED);
  if (writing && stage.stage_kind !== "WRITING") return fail("Only a writing step has text.");
  if (stage.status !== "COMPLETED") return fail("Submit this step first; it can be edited afterwards.");
  const { data: item } = await actor.supabase.from("tasks").select("status").eq("id", stage.parent_task_id).maybeSingle();
  if (!item || item.status === "COMPLETED" || item.status === "CANCELLED") return fail("This item is finished, so its content can no longer be edited.");

  // Only the caller's own files on this very stage can be removed.
  const { data: gone, error: goneError } = remove.length
    ? await actor.supabase.from("task_attachments").select("id, storage_path").eq("task_id", stageId).eq("uploaded_by", actor.userId).in("id", remove)
    : { data: [], error: null };
  if (goneError) return fail(dbError(goneError));
  if ((gone ?? []).length !== remove.length) return fail("Some files have changed. Refresh the page and try again.");

  const submission = crypto.randomUUID();
  if (parsed.items.length) {
    const { error } = await actor.supabase.rpc("add_verification_attachments", {
      p_task: stageId, p_submission: submission, p_items: parsed.items, p_retention_hours: retentionHours(),
    });
    if (error) return fail(dbError(error, "Could not save the files."));
  }
  if (writing?.ok) {
    const { error } = await actor.supabase.from("task_comments").insert({ task_id: stageId, user_id: actor.userId, comment: encodeWriting(writing.writing) });
    if (error) {
      if (parsed.items.length) {
        await actor.supabase.from("task_attachments").delete().eq("task_id", stageId).eq("submission_id", submission);
        await supabaseAttachmentStorage(actor.supabase).remove(parsed.items.flatMap((i) => (i.kind !== "LINK" ? [i.path] : [])));
      }
      return fail(dbError(error, "Could not save the text."));
    }
  }
  if (remove.length) {
    const { error } = await actor.supabase.from("task_attachments").delete().eq("task_id", stageId).in("id", remove);
    if (error) return fail(dbError(error, "Your changes were saved, but the old files could not be removed."));
    await supabaseAttachmentStorage(actor.supabase).remove((gone ?? []).flatMap((g) => (g.storage_path ? [g.storage_path] : [])));
  }
  refresh();
  return ok();
}

/** Removes images the caller uploaded but did not submit (storage RLS: own, unused objects only). */
export async function discardUploads(taskId: string, paths: string[]): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId) || !Array.isArray(paths)) return fail("Invalid request.");
  const own = paths.filter((p) => typeof p === "string" && p.startsWith(`${taskId}/`)).slice(0, 20);
  await supabaseAttachmentStorage(actor.supabase).remove(own);
  return ok();
}

/** Short-lived signed URL for one image the caller can see (RLS on the row and the object). */
export async function getAttachmentUrl(attachmentId: string, download: boolean): Promise<ActionResult<{ url: string }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(attachmentId)) return fail("Invalid attachment.");
  const { data: row } = await actor.supabase
    .from("task_attachments")
    .select("storage_path, file_name, expires_at, expired_at")
    .eq("id", attachmentId)
    .in("kind", ["IMAGE", "VIDEO"])
    .maybeSingle();
  if (!row?.storage_path) return fail(NOT_PERMITTED);
  if (isExpired({ expiresAt: row.expires_at, expiredAt: row.expired_at }))
    return fail("This attachment has expired and is no longer available.");
  const url = await supabaseAttachmentStorage(actor.supabase).signedUrl(row.storage_path, 120, download ? row.file_name : undefined);
  if (!url) return fail("This attachment is no longer available.");
  return ok({ url });
}

/**
 * Admin / Operational Manager: reference images and links on a workflow item
 * (the root task). Stage owners read them through task access (ancestors).
 * The database re-checks role, access, ownership, type and size.
 */
export async function addReferenceMaterials(itemId: string, items: unknown): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role !== "ADMIN" && actor.profile.role !== "OPERATIONAL_MANAGER") return fail(NOT_PERMITTED);
  if (!isUuid(itemId)) return fail("Invalid item.");
  const parsed = validateSubmission(itemId, items);
  if (!parsed.ok) return fail(parsed.error);
  if (!parsed.items.length) return fail("Add at least one image or link.");
  const { data: item } = await actor.supabase.from("tasks").select("id").eq("id", itemId).neq("workflow_type", "NONE").is("parent_task_id", null).maybeSingle();
  if (!item) return fail(NOT_PERMITTED);
  const { error } = await actor.supabase.rpc("add_verification_attachments", {
    p_task: itemId,
    p_submission: crypto.randomUUID(),
    p_items: parsed.items,
    p_retention_hours: retentionHours(),
  });
  if (error) return fail(dbError(error, "Could not save the reference materials."));
  refresh();
  return ok();
}
