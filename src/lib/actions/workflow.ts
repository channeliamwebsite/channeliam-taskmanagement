"use server";

import { refresh } from "@/lib/refresh-all";

import { isPriority, type Priority } from "@/lib/domain";
import { FEEDBACK_PREFIX } from "@/lib/verification-attachments";
import { DESTINATIONS, isDestination, isStageKind, isWorkflowType, type Destination, type StageKind, type WorkflowType } from "@/lib/workflow";

import { NOT_PERMITTED, cleanText, dbError, fail, getActor, isUuid, ok, parseDate, resolveDefaultProjectId, type ActionResult } from "./shared";

/** Every workflow write refuses Super Admin here AND in the database (RLS + RPC checks). */
async function writer() {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  return actor;
}

export type WorkItemInput = {
  workflowType: WorkflowType;
  title: string;
  description?: string | null;
  projectId?: string | null;
  workspaceId?: string | null;
  ownerId: string;
  departmentId?: string | null;
  priority?: Priority | null;
  dueDate?: string | null;
  stages: { title: string; kind: StageKind; assigneeId: string; departmentId?: string | null; dueDate?: string | null }[];
  publications: { destination: Destination; assigneeId?: string | null; scheduledAt?: string | null; isRequired?: boolean }[];
};

/** Creates the item, its stages and its publishing plan in one transaction (public.create_work_item). */
export async function createWorkItem(input: WorkItemInput): Promise<ActionResult<{ id: string }>> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (actor.profile.role === "INDIVIDUAL") return fail(NOT_PERMITTED);
  if (!isWorkflowType(input.workflowType)) return fail("Choose News, Creative or Digital.");
  const title = cleanText(input.title, 500);
  if (!title) return fail("Title is required.");
  if (!isUuid(input.ownerId)) return fail("Choose who coordinates this item.");
  const priority = input.priority ?? null;
  if (priority !== null && !isPriority(priority)) return fail("Invalid priority.");
  const dueDate = parseDate(input.dueDate);
  if (dueDate === undefined) return fail("Due date must be valid.");
  if (input.departmentId && !isUuid(input.departmentId)) return fail("Invalid department.");
  if (input.stages.length > 12 || input.publications.length > DESTINATIONS.length) return fail("Too many stages or destinations.");

  const stages = [];
  for (const s of input.stages) {
    const t = cleanText(s.title, 200);
    if (!t || !isStageKind(s.kind) || s.kind === "PUBLISHING" || !isUuid(s.assigneeId)) return fail("Every stage needs a title, a type and an owner.");
    const due = parseDate(s.dueDate);
    if (due === undefined) return fail("Stage due dates must be valid.");
    stages.push({ title: t, kind: s.kind, assignee_id: s.assigneeId, department_id: s.departmentId && isUuid(s.departmentId) ? s.departmentId : null, due_date: due });
  }
  const seen = new Set<string>();
  const publications = [];
  for (const p of input.publications) {
    if (!isDestination(p.destination) || seen.has(p.destination)) return fail("Choose each destination once.");
    seen.add(p.destination);
    if (p.assigneeId && !isUuid(p.assigneeId)) return fail("Invalid publisher.");
    const at = p.scheduledAt ? new Date(p.scheduledAt) : null;
    if (at && Number.isNaN(at.getTime())) return fail("Scheduled time must be valid.");
    publications.push({ destination: p.destination, assignee_id: p.assigneeId || null, scheduled_at: at?.toISOString() ?? null, is_required: p.isRequired ?? true });
  }

  let projectId = input.projectId || null;
  if (projectId !== null && !isUuid(projectId)) return fail("Invalid project.");
  if (projectId === null) {
    if (!isUuid(input.workspaceId)) return fail("Choose a project or workspace.");
    const general = await resolveDefaultProjectId(actor.supabase, input.workspaceId);
    if (!general.ok) return general;
    projectId = general.data.id;
  }

  const { data, error } = await actor.supabase.rpc("create_work_item", {
    p_project_id: projectId,
    p_title: title,
    p_workflow_type: input.workflowType,
    p_owner_id: input.ownerId,
    p_department_id: input.departmentId || undefined,
    p_description: cleanText(input.description, 20000) ?? undefined,
    p_priority: priority ?? undefined,
    p_due_date: dueDate ?? undefined,
    p_stages: stages,
    p_publications: publications,
  });
  if (error || !data) return fail(dbError(error, "Could not create the item."));
  refresh();
  return ok({ id: data });
}

/** Adds one more stage (e.g. a reel next to a poster) to an existing item. */
export async function addStage(itemId: string, stage: { title: string; kind: StageKind; assigneeId: string; dueDate?: string | null }): Promise<ActionResult> {
  const actor = await writer();
  if (!actor.ok) return actor;
  const title = cleanText(stage.title, 200);
  if (!isUuid(itemId) || !title || !isStageKind(stage.kind) || stage.kind === "PUBLISHING" || !isUuid(stage.assigneeId)) return fail("Every stage needs a title, a type and an owner.");
  const due = parseDate(stage.dueDate);
  if (due === undefined) return fail("Due date must be valid.");
  const { data: item } = await actor.supabase.from("tasks").select("project_id, priority").eq("id", itemId).maybeSingle();
  if (!item) return fail(NOT_PERMITTED);
  const { data: dept } = await actor.supabase.from("profiles").select("department_id").eq("id", stage.assigneeId).maybeSingle();
  const { error } = await actor.supabase.rpc("create_workflow_task", {
    p_project_id: item.project_id,
    p_title: title,
    p_assignee_ids: [stage.assigneeId],
    p_primary_assignee_id: stage.assigneeId,
    p_stage_kind: stage.kind,
    p_department_id: dept?.department_id ?? undefined,
    p_parent_task_id: itemId,
    p_priority: item.priority ?? undefined,
    p_due_date: due ?? undefined,
  });
  if (error) return fail(dbError(error, "Could not add the stage."));
  refresh();
  return ok();
}

/**
 * Admin / Operational Manager sends a stage back to its owner -> IN_PROGRESS,
 * recorded as a revision in status history; optional feedback is saved as a
 * task comment. Writing and Creative hand off on submit (no approval), so a
 * completed Writing/Creative stage can be sent back until publishing starts;
 * a legacy stage still In review can be sent back as before.
 */
export async function requestChanges(stageId: string, feedback?: string | null): Promise<ActionResult> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (!isUuid(stageId) || actor.profile.role === "INDIVIDUAL") return fail(NOT_PERMITTED);
  const { data: stage } = await actor.supabase.from("tasks").select("status, stage_kind, parent_task_id").eq("id", stageId).maybeSingle();
  if (!stage?.parent_task_id) return fail(NOT_PERMITTED);
  let from: "IN_REVIEW" | "COMPLETED" = "IN_REVIEW";
  if (stage.status === "COMPLETED") {
    if (stage.stage_kind !== "WRITING" && stage.stage_kind !== "CREATIVE") return fail("Only writing and creative work can be sent back.");
    const { count } = await actor.supabase
      .from("tasks").select("id", { count: "exact", head: true })
      .eq("parent_task_id", stage.parent_task_id).eq("stage_kind", "PUBLISHING");
    if (count) return fail("Posting has already started, so this stage can no longer be sent back.");
    from = "COMPLETED";
  }
  const { data, error } = await actor.supabase.from("tasks").update({ status: "IN_PROGRESS" }).eq("id", stageId).eq("status", from).select("id");
  if (error) return fail(dbError(error, "Could not send the work back."));
  if (!data.length) return fail("This stage has changed; refresh and try again.");
  const note = cleanText(feedback, 4000);
  if (note) {
    const { error: noteError } = await actor.supabase.from("task_comments").insert({ task_id: stageId, user_id: actor.userId, comment: FEEDBACK_PREFIX + note });
    if (noteError) console.error("Feedback comment failed", noteError);
  }
  refresh();
  return ok();
}

export async function handoverWorkItem(itemId: string): Promise<ActionResult<{ created: number }>> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (!isUuid(itemId)) return fail("Invalid item.");
  const { data, error } = await actor.supabase.rpc("handover_work_item", { p_work_item: itemId });
  if (error) return fail(dbError(error, "Could not hand over."));
  refresh();
  return ok({ created: data ?? 0 });
}

/**
 * Records one or several platforms as published in one step. The link is
 * optional; the time is the server's now unless an earlier one is given.
 * Each platform is its own database call (064 re-checks every one), so a
 * refusal on one never undoes the others: the result names what failed.
 */
export async function markPublished(entries: { id: string; url?: string | null }[], publishedAt: string | null = null): Promise<ActionResult<{ published: string[] }>> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (!Array.isArray(entries) || !entries.length || entries.length > DESTINATIONS.length || entries.some((e) => !isUuid(e?.id))) return fail("Choose at least one platform.");
  const clean = entries.map((e) => ({ id: e.id, url: cleanText(e.url, 2000) }));
  if (clean.some((e) => e.url && !/^https?:\/\//i.test(e.url))) return fail("Links must start with http:// or https://");
  // Optional actual publishing time (e.g. posted earlier from the phone): not in the future, at most 30 days back.
  let at: string | undefined;
  if (publishedAt) {
    const t = new Date(publishedAt).getTime();
    if (!Number.isFinite(t) || t > Date.now() + 5 * 60_000 || t < Date.now() - 30 * 86_400_000)
      return fail("The publishing time must be within the last 30 days and not in the future.");
    at = new Date(t).toISOString();
  }
  const published: string[] = [];
  let problem: string | null = null;
  for (const e of clean) {
    const { error } = await actor.supabase.rpc("mark_publication_published", { p_publication: e.id, p_url: e.url ?? undefined, p_published_at: at });
    if (error) problem = dbError(error, "Could not record the publishing.");
    else published.push(e.id);
  }
  refresh();
  if (problem) return fail(published.length ? `${published.length} recorded, ${clean.length - published.length} not: ${problem}` : problem);
  return ok({ published });
}

export async function updatePublicationPlan(
  publicationId: string,
  plan: { assigneeId?: string | null; scheduledAt?: string | null; isRequired?: boolean },
): Promise<ActionResult> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (!isUuid(publicationId)) return fail("Invalid publication.");
  const update: { assignee_id?: string | null; scheduled_at?: string | null; is_required?: boolean } = {};
  if (plan.assigneeId !== undefined) {
    if (plan.assigneeId && !isUuid(plan.assigneeId)) return fail("Invalid publisher.");
    update.assignee_id = plan.assigneeId || null;
  }
  if (plan.scheduledAt !== undefined) {
    const at = plan.scheduledAt ? new Date(plan.scheduledAt) : null;
    if (at && Number.isNaN(at.getTime())) return fail("Scheduled time must be valid.");
    update.scheduled_at = at?.toISOString() ?? null;
  }
  if (plan.isRequired !== undefined) update.is_required = !!plan.isRequired;
  const { data, error } = await actor.supabase.from("task_publications").update(update).eq("id", publicationId).select("id");
  if (error) return fail(dbError(error, "Could not update the publishing plan."));
  if (!data.length) return fail(NOT_PERMITTED);
  refresh();
  return ok();
}

/** Adds one or more platforms with the same publisher and time (one insert: all or none). */
export async function addPublications(itemId: string, destinations: Destination[], assigneeId: string | null, scheduledAt: string | null): Promise<ActionResult> {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (!isUuid(itemId) || (assigneeId && !isUuid(assigneeId))) return fail("Invalid publishing plan.");
  const chosen = [...new Set(Array.isArray(destinations) ? destinations : [])];
  if (!chosen.length || !chosen.every(isDestination)) return fail("Choose at least one platform.");
  const at = scheduledAt ? new Date(scheduledAt) : null;
  if (at && Number.isNaN(at.getTime())) return fail("Scheduled time must be valid.");
  const { error } = await actor.supabase.from("task_publications").insert(
    chosen.map((destination) => ({ work_item_id: itemId, destination, assignee_id: assigneeId || null, scheduled_at: at?.toISOString() ?? null })),
  );
  if (error) return fail(dbError(error, "Could not add the platforms."));
  // Content already finished: the new publishers get their tasks now, without a separate hand-over click.
  const { data: open, error: openError } = await actor.supabase
    .from("tasks").select("id").eq("parent_task_id", itemId).neq("stage_kind", "PUBLISHING").not("status", "in", "(COMPLETED,CANCELLED)").limit(1);
  if (!openError && !open.length) {
    const { error: handover } = await actor.supabase.rpc("handover_work_item", { p_work_item: itemId });
    if (handover) console.error("Handover of added platforms failed", handover);
  }
  refresh();
  return ok();
}

// ---------------------------------------------------------------------------
// Work item edit / delete / cancel (073). Coordinators (Admin, Operational
// Manager) only; RLS decides which items each may change (validate_task full
// edit gate, 045 delete rule: creator only) and 073 blocks deleting an item
// with history, so these checks are not just hidden buttons.
// ---------------------------------------------------------------------------
async function coordinator() {
  const actor = await writer();
  if (!actor.ok) return actor;
  if (actor.profile.role !== "ADMIN" && actor.profile.role !== "OPERATIONAL_MANAGER") return fail(NOT_PERMITTED);
  return actor;
}

export type WorkItemEdit = { title?: string; description?: string | null; priority?: Priority | null; dueDate?: string | null };

/** Saves only the fields the form changed. */
export async function updateWorkItem(itemId: string, changes: WorkItemEdit): Promise<ActionResult> {
  const actor = await coordinator();
  if (!actor.ok) return actor;
  if (!isUuid(itemId)) return fail("Invalid item.");
  const update: { title?: string; description?: string | null; priority?: Priority | null; due_date?: string | null } = {};
  if (changes.title !== undefined) {
    const title = cleanText(changes.title, 500);
    if (!title) return fail("Title is required.");
    update.title = title;
  }
  if (changes.description !== undefined) update.description = cleanText(changes.description, 20000);
  if (changes.priority !== undefined) {
    if (changes.priority !== null && !isPriority(changes.priority)) return fail("Invalid priority.");
    update.priority = changes.priority;
  }
  if (changes.dueDate !== undefined) {
    const due = parseDate(changes.dueDate);
    if (due === undefined) return fail("Due date must be valid.");
    update.due_date = due;
  }
  if (!Object.keys(update).length) return ok();
  const { data, error } = await actor.supabase.from("tasks").update(update).eq("id", itemId).neq("workflow_type", "NONE").is("parent_task_id", null).select("id");
  if (error) return fail(dbError(error, "Could not save the item."));
  if (!data.length) return fail(NOT_PERMITTED);
  refresh();
  return ok();
}

/** Deletes an item that has no history yet (073 guard refuses otherwise). Stages and plan go with it; nothing else. */
export async function deleteWorkItem(itemId: string): Promise<ActionResult> {
  const actor = await coordinator();
  if (!actor.ok) return actor;
  if (!isUuid(itemId)) return fail("Invalid item.");
  const { data, error } = await actor.supabase.from("tasks").delete().eq("id", itemId).neq("workflow_type", "NONE").is("parent_task_id", null).select("id");
  if (error) return fail(dbError(error, "Could not delete the item."));
  if (!data.length) return fail("Only the coordinator who created this item can delete it.");
  refresh();
  return ok();
}

/** Archives an item: the item and its open stages become CANCELLED (existing status); history is kept. */
export async function cancelWorkItem(itemId: string): Promise<ActionResult> {
  const actor = await coordinator();
  if (!actor.ok) return actor;
  if (!isUuid(itemId)) return fail("Invalid item.");
  const open = ["TODO", "IN_PROGRESS", "IN_REVIEW", "BLOCKED"] as const;
  const { data, error } = await actor.supabase.from("tasks").update({ status: "CANCELLED" }).eq("id", itemId).neq("workflow_type", "NONE").is("parent_task_id", null).in("status", open).select("id");
  if (error) return fail(dbError(error, "Could not cancel the item."));
  if (!data.length) return fail(NOT_PERMITTED);
  // Stages this coordinator may edit; RLS skips the rest, which stay with their owners.
  await actor.supabase.from("tasks").update({ status: "CANCELLED" }).eq("parent_task_id", itemId).in("status", open);
  refresh();
  return ok();
}
