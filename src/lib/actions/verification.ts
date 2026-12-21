"use server";

import { refresh } from "@/lib/refresh-all";
import { supabaseAttachmentStorage } from "@/lib/attachment-storage";
import { retentionHours, validateSubmission } from "@/lib/verification-attachments";

import { NOT_PERMITTED, dbError, fail, getActor, isUuid, ok, type ActionResult } from "./shared";
import { updateTaskStatus } from "./tasks";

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

  const status = await updateTaskStatus(stageId, "IN_REVIEW");
  if (!status.ok && parsed.items.length) {
    await actor.supabase.from("task_attachments").delete().eq("task_id", stageId).eq("submission_id", submission);
    const paths = parsed.items.flatMap((i) => (i.kind === "IMAGE" ? [i.path] : []));
    await supabaseAttachmentStorage(actor.supabase).remove(paths);
  }
  return status;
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
    .eq("kind", "IMAGE")
    .maybeSingle();
  if (!row?.storage_path) return fail(NOT_PERMITTED);
  if (row.expired_at || (row.expires_at && new Date(row.expires_at).getTime() <= Date.now()))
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
