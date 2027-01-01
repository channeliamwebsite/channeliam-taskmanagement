"use server";

import { refresh } from "@/lib/refresh-all";

import { requireSession } from "@/lib/auth/dal";
import { taskSetImpact } from "@/lib/data/deletion-impact";
import { getTask } from "@/lib/data/tasks";
import type { DeletionImpact } from "@/lib/deletion";
import { isPriority, isTaskStatus, isTaskType, type Priority, type TaskStatus, type TaskType } from "@/lib/domain";
import { EDITABLE_TASK_FIELDS, TASK_FIELD_LABELS, planTaskEdit, type EditableTaskValues } from "@/lib/task-edit";
import { canManageTaskAs } from "@/lib/task-permissions";
import type { Database } from "@/types/database";

import {
  NOT_PERMITTED,
  cleanText,
  dbError,
  fail,
  getActor,
  isUuid,
  ok,
  parseDate,
  resolveDefaultProjectId,
  validateAssignees,
  type ActionResult,
} from "./shared";

export type TaskInput = {
  /** Optional: defaults to the workspace's General project. */
  projectId?: string | null;
  /** Required when no project is given. */
  workspaceId?: string | null;
  parentTaskId?: string | null;
  title: string;
  description?: string | null;
  status?: TaskStatus;
  /** Optional: null or omitted means "no priority". */
  priority?: Priority | null;
  taskType?: TaskType;
  startDate?: string | null;
  scheduledDate?: string | null;
  dueDate?: string | null;
  estimatedHours?: number | string | null;
  assigneeIds?: string[];
  primaryAssigneeId?: string | null;
};

type ValidatedFields = {
  title: string;
  description: string | null;
  status: TaskStatus;
  priority: Priority | null;
  task_type: TaskType;
  start_date: string | null;
  scheduled_date: string | null;
  due_date: string | null;
  estimated_hours: number | null;
  parent_task_id: string | null;
};

function validateFields(input: Omit<TaskInput, "projectId">): ActionResult<ValidatedFields> {
  const title = cleanText(input.title, 500);
  if (!title) return fail("Title is required.");

  const status = input.status ?? "TODO";
  const priority = input.priority ?? null;
  const taskType = input.taskType ?? "TASK";
  if (!isTaskStatus(status) || (priority !== null && !isPriority(priority)) || !isTaskType(taskType)) {
    return fail("Invalid status, priority or type.");
  }

  const startDate = parseDate(input.startDate);
  const scheduledDate = parseDate(input.scheduledDate);
  const dueDate = parseDate(input.dueDate);
  if (startDate === undefined || scheduledDate === undefined || dueDate === undefined) return fail("Dates must be valid.");
  if (startDate && dueDate && dueDate < startDate) return fail("Due date cannot be before the start date.");

  let estimated: number | null = null;
  if (input.estimatedHours !== null && input.estimatedHours !== undefined && input.estimatedHours !== "") {
    estimated = Number(input.estimatedHours);
    if (!Number.isFinite(estimated) || estimated < 0 || estimated > 99999) {
      return fail("Estimated hours must be a positive number.");
    }
    estimated = Math.round(estimated * 100) / 100;
  }

  const parent = input.parentTaskId || null;
  if (parent !== null && !isUuid(parent)) return fail("Invalid parent task.");

  return ok({
    title,
    description: cleanText(input.description, 20000),
    status,
    priority,
    task_type: taskType,
    start_date: startDate,
    scheduled_date: scheduledDate,
    due_date: dueDate,
    estimated_hours: estimated,
    parent_task_id: parent,
  });
}

/**
 * Creates a task and its assignees atomically (public.create_task runs as the
 * caller, so RLS and triggers still decide). Without a project, the task goes
 * into the workspace's default General project. Individuals may only create
 * tasks assigned to themselves in the General project — enforced here and by
 * the database policies.
 */
export async function createTask(input: TaskInput): Promise<ActionResult<{ id: string }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const { supabase, userId, profile } = actor;
  const isIndividual = profile.role === "INDIVIDUAL";

  const fields = validateFields(input);
  if (!fields.ok) return fields;
  // Priority and dates are optional. The day the work is planned for (which
  // also starts the priority clock) defaults to its start date.
  fields.data.scheduled_date ??= fields.data.start_date;

  let assignees: { ids: string[]; primary: string | null };
  if (isIndividual) {
    const requested = (input.assigneeIds ?? []).filter(Boolean);
    if (requested.some((id) => id !== userId)) return fail("You can only create tasks assigned to yourself.");
    assignees = { ids: [userId], primary: userId };
  } else {
    const parsed = validateAssignees(input.assigneeIds, input.primaryAssigneeId);
    if (!parsed.ok) return parsed;
    if (parsed.data.ids.length === 0) return fail("Assign at least one person.");
    assignees = parsed.data;
  }

  let projectId = input.projectId || null;
  if (projectId !== null && !isUuid(projectId)) return fail("Invalid project.");
  if (isIndividual && fields.data.parent_task_id) {
    const { data: parent } = await supabase.from("tasks").select("created_by").eq("id", fields.data.parent_task_id).maybeSingle();
    if (parent?.created_by !== userId) return fail("You can only add subtasks to tasks you created.");
  } else if (fields.data.parent_task_id) {
    // Admins: only under tasks they manage (migration 018 enforces the same rule).
    const { rows, error: parentError } = await withManageFacts(supabase, { taskId: fields.data.parent_task_id });
    if (parentError) return fail(dbError(parentError));
    const parent = rows[0];
    if (!parent || !canManageTaskAs(profile.role, userId, parent)) return fail(SUBTASK_NOT_PERMITTED);
    if (projectId !== null && parent.projectId !== projectId) return fail("Parent task must belong to the same project");
    projectId = parent.projectId;
  }
  if (isIndividual && projectId !== null) {
    // Individuals may use the General project or any project they can already see (RLS-scoped read).
    const { data: chosen } = await supabase.from("projects").select("id").eq("id", projectId).maybeSingle();
    if (!chosen) return fail("You can't add tasks to that project.");
  }
  if (projectId === null) {
    if (!isUuid(input.workspaceId)) return fail("Choose a workspace.");
    const general = await resolveDefaultProjectId(supabase, input.workspaceId);
    if (!general.ok) return general;
    projectId = general.data.id;
  }

  const { data: taskId, error } = await supabase.rpc("create_task", {
    p_project_id: projectId,
    p_title: fields.data.title,
    p_assignee_ids: assignees.ids,
    p_primary_assignee_id: assignees.primary ?? undefined,
    p_parent_task_id: fields.data.parent_task_id ?? undefined,
    p_description: fields.data.description ?? undefined,
    p_status: fields.data.status,
    p_priority: fields.data.priority ?? undefined,
    p_task_type: fields.data.task_type,
    p_start_date: fields.data.start_date ?? undefined,
    p_scheduled_date: fields.data.scheduled_date ?? undefined,
    p_due_date: fields.data.due_date ?? undefined,
    p_estimated_hours: fields.data.estimated_hours ?? undefined,
  });
  if (error || !taskId) return fail(dbError(error, "Could not create the task."));

  refresh();
  return ok({ id: taskId });
}
type EditInput = Omit<TaskInput, "projectId" | "assigneeIds" | "primaryAssigneeId">;
type TaskUpdate = Database["public"]["Tables"]["tasks"]["Update"];

/**
 * Saves the edit form. `base` is what the form showed when it opened: only
 * fields the user changed are written, so newer changes made by someone else
 * to other fields (e.g. the status) are kept. If someone else changed the same
 * field to a different value, nothing is saved and a CONFLICT is returned.
 */
export async function updateTask(taskId: string, input: EditInput, base: EditInput): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId)) return fail("Invalid task.");

  const fields = validateFields(input);
  if (!fields.ok) return fields;
  if (fields.data.parent_task_id === taskId) return fail("A task cannot be its own parent.");
  const original = validateFields(base);
  if (!original.ok) return fail("Reload the task and try again.");

  // Read the current version, decide what to write, and write only if the row
  // is still that version (updated_at is set by trigger on every update). One
  // retry covers an unrelated change landing between the read and the write.
  for (let attempt = 0; attempt < 2; attempt++) {
    const { data: current, error: readError } = await actor.supabase
      .from("tasks")
      .select(`${EDITABLE_TASK_FIELDS.join(", ")}, updated_at`)
      .eq("id", taskId)
      .maybeSingle();
    if (readError) return fail(dbError(readError, "Could not update the task."));
    if (!current) return fail(NOT_PERMITTED);

    const row = current as unknown as EditableTaskValues & { updated_at: string };
    const { changes, conflicts } = planTaskEdit(original.data, fields.data, row);
    if (conflicts.length) {
      return {
        ok: false,
        code: "CONFLICT",
        error: `Someone else changed the ${conflicts.map((f) => TASK_FIELD_LABELS[f]).join(", ")} of this task since you opened it. Reload the task to see the latest version, then make your change again.`,
      };
    }
    if (Object.keys(changes).length === 0) return ok();

    const update = { ...changes, ...(changes.status === "COMPLETED" ? { progress: 100 } : {}) };
    const { data, error } = await actor.supabase
      .from("tasks")
      .update(update as TaskUpdate)
      .eq("id", taskId)
      .eq("updated_at", row.updated_at)
      .select("id");
    if (error) return fail(dbError(error, "Could not update the task."));
    if (data.length) {
      refresh();
      return ok();
    }
    // No row updated: either the task changed after our read (retry) or it is
    // no longer visible/editable (the next read returns nothing).
  }
  return {
    ok: false,
    code: "CONFLICT",
    error: "This task is being changed by someone else right now. Reload the task and try again.",
  };
}

/**
 * Approves a task that is awaiting review (IN_REVIEW -> COMPLETED). Only
 * someone who manages the task may approve it: super admins, and admins who
 * created it, assigned it, own its project or are on it — the same rule as
 * private.can_manage_task, which RLS still enforces on the update. The update
 * only applies while the task is still IN_REVIEW.
 */
export async function approveTask(taskId: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId)) return fail("Invalid task.");
  if (actor.profile.role === "INDIVIDUAL") return fail(NOT_PERMITTED);

  const task = await getTask(taskId, await requireSession());
  // A workflow stage is approved by an Admin or Operational Manager who can
  // edit it (063 guard + 045 edit rights); every other task keeps canManage.
  if (!task || !(task.stageKind ? task.permissions.canComplete : task.permissions.canManage)) return fail(NOT_PERMITTED);
  if (task.status !== "IN_REVIEW") return fail("This task is no longer awaiting review.");

  // Same transition as updateTaskStatus(…, "COMPLETED").
  const { data, error } = await actor.supabase
    .from("tasks")
    .update({ status: "COMPLETED", progress: 100 })
    .eq("id", taskId)
    .eq("status", "IN_REVIEW")
    .select("id");
  if (error) return fail(dbError(error, "Could not approve the task."));
  if (!data.length) return fail("This task changed before it could be approved. Reload and try again.");

  refresh();
  return ok();
}

export async function updateTaskStatus(taskId: string, status: TaskStatus): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId) || !isTaskStatus(status)) return fail("Invalid request.");

  const update: { status: TaskStatus; progress?: number } = { status };
  if (status === "COMPLETED") update.progress = 100;

  const { data, error } = await actor.supabase.from("tasks").update(update).eq("id", taskId).select("id");
  if (error) return fail(dbError(error, "Could not update the status."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok();
}

export async function updateTaskProgress(taskId: string, progress: number): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const value = Math.round(Number(progress));
  if (!isUuid(taskId) || !Number.isFinite(value) || value < 0 || value > 100) return fail("Invalid progress.");

  const { data, error } = await actor.supabase.from("tasks").update({ progress: value }).eq("id", taskId).select("id");
  if (error) return fail(dbError(error, "Could not update progress."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok();
}

/** Read-only: what deleting this task also removes (shown before confirming). */
export async function getTaskDeletionImpact(taskId: string): Promise<ActionResult<DeletionImpact>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId)) return fail("Invalid task.");
  const { data: task, error } = await actor.supabase.from("tasks").select("id, project_id").eq("id", taskId).maybeSingle();
  if (error) return fail(dbError(error));
  if (!task) return fail(NOT_PERMITTED);
  try {
    const impact = await taskSetImpact(actor.supabase, task.project_id, [task.id]);
    return ok(impact);
  } catch (e) {
    console.error("Task deletion impact failed", e);
    return fail("Could not check what this task contains.");
  }
}

/**
 * Deletes a task and its whole subtask subtree, along with their comments,
 * attachments and time entries (056). If the task or a descendant is named
 * in a daily report or meeting follow-up, that reference is removed instead
 * of blocking the delete (060) -- those columns have no foreign key to a
 * task, so this is what keeps nothing dangling there.
 */
export async function deleteTask(taskId: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId)) return fail("Invalid task.");

  const { data, error } = await actor.supabase.from("tasks").delete().eq("id", taskId).select("id");
  if (error) return fail(dbError(error, "Could not delete the task."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok();
}

/** Read-only: what deleting all of these tasks together would also remove. */
export async function getBulkTaskDeletionImpact(taskIds: string[]): Promise<ActionResult<DeletionImpact>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const ids = [...new Set(taskIds)].filter(isUuid);
  if (!ids.length) return fail("No tasks selected.");

  const { data: tasks, error } = await actor.supabase.from("tasks").select("id, project_id").in("id", ids);
  if (error) return fail(dbError(error));
  if (!tasks.length) return fail(NOT_PERMITTED);

  try {
    // taskSetImpact walks one project's tree at a time; a bulk selection can
    // span several projects, so it's called once per project and the results
    // (each already counting that project's selected roots and their
    // subtasks, comments, attachments, time and dependency links) are summed.
    const byProject = new Map<string, string[]>();
    for (const t of tasks) byProject.set(t.project_id, [...(byProject.get(t.project_id) ?? []), t.id]);
    const impacts = await Promise.all(
      [...byProject].map(([projectId, rootIds]) => taskSetImpact(actor.supabase, projectId, rootIds)),
    );
    const totals = impacts.reduce(
      (sum, i) => ({
        subtasks: sum.subtasks + i.subtasks,
        comments: sum.comments + i.comments,
        attachments: sum.attachments + i.attachments,
        timeEntries: sum.timeEntries + i.timeEntries,
        outsideDependencies: sum.outsideDependencies + i.outsideDependencies,
      }),
      { subtasks: 0, comments: 0, attachments: 0, timeEntries: 0, outsideDependencies: 0 },
    );
    // The selected tasks themselves, not counted by any per-project call above.
    return ok({ tasks: tasks.length, ...totals });
  } catch (e) {
    console.error("Bulk task deletion impact failed", e);
    return fail("Could not check what these tasks contain.");
  }
}

/**
 * Deletes every selected task (and, per task, its own subtask subtree,
 * comments, attachments and time entries -- same rules as deleteTask). RLS
 * silently skips any task the caller isn't allowed to delete. Any selected
 * task or descendant named in a daily report or meeting follow-up has that
 * reference removed instead of blocking the delete (060, same as a single
 * delete).
 */
export async function bulkDeleteTasks(taskIds: string[]): Promise<ActionResult<{ deleted: number }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const ids = [...new Set(taskIds)].filter(isUuid);
  if (!ids.length) return fail("No tasks selected.");

  const { data, error } = await actor.supabase.from("tasks").delete().in("id", ids).select("id");
  if (error) return fail(dbError(error, "Could not delete the selected tasks."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok({ deleted: data.length });
}

/**
 * Removes one person from a task. The user, the task and the other assignees
 * are kept; if the primary assignee is removed, the longest-assigned remaining
 * person becomes primary. RLS: task managers only.
 */
export async function removeTaskAssignee(taskId: string, userId: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "INDIVIDUAL") return fail("Only admins can change assignees.");
  if (!isUuid(taskId) || !isUuid(userId)) return fail("Invalid assignee.");
  const { supabase } = actor;

  const { data, error } = await supabase
    .from("task_assignees")
    .delete()
    .eq("task_id", taskId)
    .eq("user_id", userId)
    .select("is_primary");
  if (error) return fail(dbError(error, "Could not remove the assignee."));
  if (!data.length) return fail("That person is no longer assigned to this task, or you don't have permission to change it.");

  if (data[0].is_primary) {
    const { data: next } = await supabase
      .from("task_assignees")
      .select("user_id")
      .eq("task_id", taskId)
      .order("assigned_at")
      .limit(1)
      .maybeSingle();
    if (next) {
      const { error: promoteError } = await supabase
        .from("task_assignees")
        .update({ is_primary: true })
        .eq("task_id", taskId)
        .eq("user_id", next.user_id);
      if (promoteError) console.error("Primary assignee promotion failed", promoteError.code);
    }
  }

  refresh();
  return ok();
}

/** Replaces the assignee set (assign / reassign / unassign / change primary). */
export async function setTaskAssignees(taskId: string, assigneeIds: string[], primaryId: string | null): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "INDIVIDUAL") return fail("Only admins can assign tasks.");
  if (!isUuid(taskId)) return fail("Invalid task.");
  const parsed = validateAssignees(assigneeIds, primaryId);
  if (!parsed.ok) return parsed;
  // A task always keeps at least one assignee (migration 022 enforces this too).
  if (parsed.data.ids.length === 0) return fail("Assign at least one person.");

  // One database transaction: removals, additions and the primary change all
  // succeed together or not at all (public.set_task_assignees, RLS applies).
  const { error } = await actor.supabase.rpc("set_task_assignees", {
    p_task_id: taskId,
    p_user_ids: parsed.data.ids,
    p_primary_id: parsed.data.primary ?? undefined,
  });
  if (error) return fail(dbError(error, "Could not update the assignees."));

  refresh();
  return ok();
}
export async function addComment(taskId: string, text: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  const comment = cleanText(text, 10000);
  if (!isUuid(taskId)) return fail("Invalid task.");
  if (!comment) return fail("Comment cannot be empty.");

  const { error } = await actor.supabase
    .from("task_comments")
    .insert({ task_id: taskId, comment, user_id: actor.userId });
  if (error) return fail(dbError(error, "Could not add the comment."));

  refresh();
  return ok();
}

export async function deleteComment(commentId: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role === "SUPER_ADMIN") return fail("Super Admin is read-only.");
  if (!isUuid(commentId)) return fail("Invalid comment.");

  const { data, error } = await actor.supabase.from("task_comments").delete().eq("id", commentId).select("id");
  if (error) return fail(dbError(error, "Could not delete the comment."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok();
}

/** Plans a task for a day (or clears it). Assignees may schedule their own work; RLS enforces it. */
export async function setTaskSchedule(taskId: string, scheduledDate: string | null): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(taskId)) return fail("Invalid task.");
  const date = parseDate(scheduledDate);
  if (date === undefined) return fail("Choose a valid date.");

  const { data, error } = await actor.supabase
    .from("tasks")
    .update({ scheduled_date: date })
    .eq("id", taskId)
    .select("id");
  if (error) return fail(dbError(error, "Could not schedule the task."));
  if (!data.length) return fail(NOT_PERMITTED);

  refresh();
  return ok();
}

const SUBTASK_NOT_PERMITTED = "You can only add subtasks to tasks you manage.";

type Actor = Extract<Awaited<ReturnType<typeof getActor>>, { ok: true }>;

const MANAGE_FACTS =
  "id, title, project_id, created_by, projectInfo:projects!tasks_project_id_fkey(owner_id, created_by), assignees:task_assignees!task_assignees_task_id_fkey(user_id, assigned_by)";

type ManageFactsRow = {
  id: string;
  title: string;
  project_id: string;
  created_by: string | null;
  projectInfo: { owner_id: string | null; created_by: string | null } | null;
  assignees: { user_id: string; assigned_by: string | null }[];
};

/** Tasks (RLS-scoped) with what canManageTaskAs needs: one task by id, or a project's open tasks. */
async function withManageFacts(supabase: Actor["supabase"], by: { taskId: string } | { projectId: string }) {
  const base = supabase.from("tasks").select(MANAGE_FACTS);
  const { data, error } = await ("taskId" in by
    ? base.eq("id", by.taskId)
    : base.eq("project_id", by.projectId).not("status", "in", "(COMPLETED,CANCELLED)").order("title").limit(500));
  const rows = ((data ?? []) as unknown as ManageFactsRow[]).map((r) => ({
    id: r.id,
    title: r.title,
    projectId: r.project_id,
    createdBy: r.created_by,
    projectOwnerId: r.projectInfo?.owner_id ?? null,
    projectCreatedBy: r.projectInfo?.created_by ?? null,
    assignees: r.assignees.map((a) => ({ userId: a.user_id, assignedBy: a.assigned_by })),
  }));
  return { rows, error };
}

/** Tasks in a project that the caller may choose as a parent when creating a task. */
export async function getParentTaskOptions(projectId: string): Promise<ActionResult<{ id: string; title: string }[]>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(projectId)) return fail("Invalid project.");
  const { supabase, userId, profile } = actor;
  const { rows, error } = await withManageFacts(supabase, { projectId });
  if (error) return fail(dbError(error));
  // Individuals nest only under tasks they created; admins only under tasks
  // they manage (both enforced by the database too).
  const allowed = rows.filter((r) => (profile.role === "INDIVIDUAL" ? r.createdBy === userId : canManageTaskAs(profile.role, userId, r)));
  return ok(allowed.map((r) => ({ id: r.id, title: r.title })));
}