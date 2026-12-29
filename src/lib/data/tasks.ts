import "server-only";

import { cache } from "react";

import type { Session } from "@/lib/auth/dal";
import { formatDateTime, priorityTarget, todayISO, type Priority, type TaskStatus, type TaskType } from "@/lib/domain";
import { isCarriedForward as isCarriedForwardPure, taskFlags as taskFlagsPure } from "@/lib/scheduling";
import { createClient } from "@/lib/supabase/server";
import { canAssignTaskAs, canEditOrDeleteOwnTaskAs, canManageTaskAs } from "@/lib/task-permissions";
import { PAGE_SIZE as PAGE_LIMIT, assigneeFilters, chunk, fetchAllPages, sortTaskRows, taskOrder, type TaskSort } from "@/lib/task-query";
import { canCompleteDirectly, type StageKind } from "@/lib/workflow";
import { listMyCollaborationProjectIds } from "./collaborators";
import { loadError } from "./errors";

export type AssigneeSummary = {
  userId: string;
  isPrimary: boolean;
  assignedBy: string | null;
  assignedAt: string;
  fullName: string | null;
  email: string | null;
  avatarUrl: string | null;
};

export type TaskSummary = {
  id: string;
  title: string;
  status: TaskStatus;
  priority: Priority;
  taskType: TaskType;
  startDate: string | null;
  /** Day the work is planned for (distinct from start and due dates). */
  scheduledDate: string | null;
  dueDate: string | null;
  /** Recurring occurrences only: time-of-day paired with scheduledDate, and the hour-precision instant dueDate was derived from. Null for every manually-created task. */
  scheduledTime: string | null;
  dueAt: string | null;
  /** Set only on a generated occurrence (migration 054); null for every manually-created task. */
  recurringScheduleId: string | null;
  progress: number;
  /** Workflow stage kind (063); null for every ordinary task and subtask. */
  stageKind: StageKind | null;
  parentTaskId: string | null;
  projectId: string;
  projectName: string | null;
  clientId: string | null;
  clientName: string | null;
  createdBy: string | null;
  /** The task's original creation time -- the priority SLA clock's anchor (see priorityTargetAnchor). Immutable: never touched by editing, reassigning, or rescheduling the task. */
  createdAt: string;
  updatedAt: string;
  /** Set by the database when the task becomes COMPLETED; null otherwise. */
  completedAt: string | null;
  assignees: AssigneeSummary[];
  /** Direct subtasks the caller can see. */
  subtaskTotal: number;
  subtaskDone: number;
};

const TASK_SUMMARY_SELECT = `
  id, title, status, priority, task_type, start_date, scheduled_date, due_date, scheduled_time, due_at,
  recurring_schedule_id, progress, stage_kind,
  parent_task_id, project_id, created_by, created_at, updated_at, completed_at,
  project:projects!tasks_project_id_fkey(name, client_id, client_name, client:clients!projects_client_id_fkey(name)),
  assignees:task_assignees!task_assignees_task_id_fkey(
    user_id, is_primary, assigned_by, assigned_at,
    profile:profiles!task_assignees_user_id_fkey(full_name, email, avatar_url)
  )
` as const;

type TaskSummaryRow = {
  id: string;
  title: string;
  status: TaskStatus;
  priority: Priority;
  task_type: TaskType;
  start_date: string | null;
  scheduled_date: string | null;
  due_date: string | null;
  scheduled_time: string | null;
  due_at: string | null;
  recurring_schedule_id: string | null;
  progress: number;
  stage_kind: StageKind | null;
  parent_task_id: string | null;
  project_id: string;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  completed_at: string | null;
  project: { name: string; client_id: string | null; client_name: string | null; client: { name: string } | null } | null;
  assignees: {
    user_id: string;
    is_primary: boolean;
    assigned_by: string | null;
    assigned_at: string;
    profile: { full_name: string | null; email: string | null; avatar_url: string | null } | null;
  }[];
};

function toSummary(row: TaskSummaryRow, counts?: Map<string, { total: number; done: number }>): TaskSummary {
  const c = counts?.get(row.id) ?? { total: 0, done: 0 };
  return {
    id: row.id,
    title: row.title,
    status: row.status,
    priority: row.priority,
    taskType: row.task_type,
    startDate: row.start_date,
    scheduledDate: row.scheduled_date,
    dueDate: row.due_date,
    scheduledTime: row.scheduled_time,
    dueAt: row.due_at,
    recurringScheduleId: row.recurring_schedule_id,
    progress: row.progress,
    stageKind: row.stage_kind ?? null,
    parentTaskId: row.parent_task_id,
    projectId: row.project_id,
    projectName: row.project?.name ?? null,
    clientId: row.project?.client_id ?? null,
    clientName: row.project?.client?.name ?? row.project?.client_name ?? null,
    createdBy: row.created_by,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    completedAt: row.completed_at,
    subtaskTotal: c.total,
    subtaskDone: c.done,
    assignees: row.assignees
      .map((a) => ({
        userId: a.user_id,
        isPrimary: a.is_primary,
        assignedBy: a.assigned_by,
        assignedAt: a.assigned_at,
        fullName: a.profile?.full_name ?? null,
        email: a.profile?.email ?? null,
        avatarUrl: a.profile?.avatar_url ?? null,
      }))
      .sort((a, b) => Number(b.isPrimary) - Number(a.isPrimary)),
  };
}

/**
 * Direct subtasks' statuses, embedded in the list queries so their progress
 * arrives with the tasks instead of in a second round trip. Embedded rows are
 * RLS-scoped exactly like the separate query in subtaskCounts.
 */
const SUBTASK_STATUS_EMBED = "subtasks:tasks!parent_task_id(status)";

/** Direct-subtask counts from SUBTASK_STATUS_EMBED (cancelled subtasks are left out). */
function embeddedSubtaskCounts(rows: (TaskSummaryRow & { subtasks?: { status: TaskStatus }[] | null })[]) {
  const counts = new Map<string, { total: number; done: number }>();
  for (const r of rows) {
    const live = (Array.isArray(r.subtasks) ? r.subtasks : []).filter((c) => c.status !== "CANCELLED");
    if (live.length) counts.set(r.id, { total: live.length, done: live.filter((c) => c.status === "COMPLETED").length });
  }
  return counts;
}

export type TaskFilters = {
  workspaceId: string;
  /**
   * Company-wide callers only (Super Admin): every department workspace to
   * search at once, as a single correctly-sorted/paginated/counted query
   * (`workspace_id in (...)`) instead of `workspaceId`. Takes priority over
   * `workspaceId` when present; still required on the type so every existing
   * single-workspace caller is unaffected.
   */
  workspaceIds?: string[];
  projectId?: string;
  projectIds?: string[];
  assigneeId?: string;
  /** Tasks where this user assigned at least one assignee (delegated work, regardless of who created the task). */
  assignedByMe?: string;
  createdBy?: string;
  status?: TaskStatus;
  priority?: Priority;
  /** Exclude completed and cancelled tasks. */
  openOnly?: boolean;
  search?: string;
  /** Tasks whose scheduled or due date falls in [from, to]. */
  dateRange?: { from: string; to: string };
  /** Tasks assigned to any of these users (e.g. everyone in a department). */
  assigneeIds?: string[];
  startFrom?: string;
  startTo?: string;
  dueFrom?: string;
  dueTo?: string;
  sort?: TaskSort;
  /** Only tasks completed at or after this instant (ISO timestamp). */
  completedAfter?: string;
  /** Recurring occurrences only (migration 054): tasks.recurring_schedule_id is not null. */
  occurrencesOnly?: boolean;
  occurrenceFrom?: string;
  occurrenceTo?: string;
};

type Supabase = Awaited<ReturnType<typeof createClient>>;

/** The filtered (RLS-scoped) tasks query shared by listTasks and listTasksPage; no ordering or paging. */
function filteredTasks(supabase: Supabase, filters: TaskFilters, options?: { count: "exact" }) {
  // Assignee filters run in the database as inner joins on task_assignees
  // (still subject to its RLS), instead of shipping task-id lists in the URL.
  const assignee = assigneeFilters(filters);
  const select = [TASK_SUMMARY_SELECT, SUBTASK_STATUS_EMBED, ...assignee.embeds].join(",");
  let query = supabase.from("tasks").select(select, options);
  query = filters.workspaceIds ? query.in("workspace_id", filters.workspaceIds) : query.eq("workspace_id", filters.workspaceId);
  for (const c of assignee.conditions) {
    query = c.op === "eq" ? query.eq(c.column, c.value as string) : query.in(c.column, c.value as string[]);
  }
  if (filters.projectId) query = query.eq("project_id", filters.projectId);
  if (filters.projectIds) query = query.in("project_id", filters.projectIds);
  if (filters.createdBy) query = query.eq("created_by", filters.createdBy);
  if (filters.status) query = query.eq("status", filters.status);
  if (filters.priority) query = query.eq("priority", filters.priority);
  if (filters.openOnly) query = query.not("status", "in", "(COMPLETED,CANCELLED)");
  if (filters.completedAfter) query = query.gte("completed_at", filters.completedAfter);
  if (filters.dateRange) {
    const { from, to } = filters.dateRange;
    query = query.or(
      `and(scheduled_date.gte.${from},scheduled_date.lte.${to}),and(due_date.gte.${from},due_date.lte.${to})`,
    );
  }
  if (filters.startFrom) query = query.gte("start_date", filters.startFrom);
  if (filters.startTo) query = query.lte("start_date", filters.startTo);
  if (filters.dueFrom) query = query.gte("due_date", filters.dueFrom);
  if (filters.dueTo) query = query.lte("due_date", filters.dueTo);
  if (filters.occurrencesOnly) query = query.not("recurring_schedule_id", "is", null);
  if (filters.occurrenceFrom) query = query.gte("occurrence_date", filters.occurrenceFrom);
  if (filters.occurrenceTo) query = query.lte("occurrence_date", filters.occurrenceTo);
  if (filters.search?.trim()) {
    const term = filters.search.trim().slice(0, 100).replace(/[\\%_]/g, (ch) => `\\${ch}`);
    query = query.ilike("title", `%${term}%`);
  }
  return query;
}

/**
 * Tasks visible to the caller (RLS-scoped), newest activity first unless
 * `sort` says otherwise. Every matching row is returned: pages are walked by
 * id, so nothing is silently cut off at the API's row limit.
 */
export async function listTasks(filters: TaskFilters): Promise<TaskSummary[]> {
  if (filters.assigneeIds?.length === 0 || filters.projectIds?.length === 0) return [];
  const supabase = await createClient();

  const rows = await fetchAllPages<TaskSummaryRow>((after) => {
    let query = filteredTasks(supabase, filters);
    if (after) query = query.gt("id", after);
    return query.order("id").limit(PAGE_LIMIT) as unknown as PromiseLike<{ data: TaskSummaryRow[] | null; error: unknown }>;
  }, "Failed to load tasks");

  const sorted = sortTaskRows(rows, filters.sort);
  const counts = embeddedSubtaskCounts(sorted);
  return sorted.map((r) => toSummary(r, counts));
}

/**
 * Every project id the caller has ever had a task in within the workspace
 * (open or closed, any age) -- RLS-scoped, id/project_id only, no joins. For
 * callers (e.g. the dashboard's "My projects") that need full assignment
 * history but not the full task rows listTasks would otherwise require to
 * cover the same ground.
 * @param opts.workspaceIds Company-wide callers only (Operational Manager):
 * every department workspace to search at once, instead of `workspaceId`,
 * matching listTasks's own `workspaceId`/`workspaceIds` convention. RLS still
 * applies per row, so this only ever widens the search to workspaces the
 * caller could already read -- it cannot add access.
 */
export async function listAssignedProjectIds(workspaceId: string, userId: string, opts: { workspaceIds?: string[] } = {}): Promise<string[]> {
  const supabase = await createClient();
  const assignee = assigneeFilters({ assigneeId: userId });
  const select = ["id", "project_id", ...assignee.embeds].join(",");

  const rows = await fetchAllPages<{ id: string; project_id: string }>((after) => {
    let query = supabase.from("tasks").select(select);
    query = opts.workspaceIds ? query.in("workspace_id", opts.workspaceIds) : query.eq("workspace_id", workspaceId);
    for (const c of assignee.conditions) {
      query = c.op === "eq" ? query.eq(c.column, c.value as string) : query.in(c.column, c.value as string[]);
    }
    if (after) query = query.gt("id", after);
    return query.order("id").limit(PAGE_LIMIT) as unknown as PromiseLike<{ data: { id: string; project_id: string }[] | null; error: unknown }>;
  }, "Failed to load assigned projects");

  return [...new Set(rows.map((r) => r.project_id))];
}

/**
 * Tasks assigned to the user in projects shared with them from workspaces they
 * don't belong to (030). My Tasks and My Day both use it, so work shared from
 * another department shows on both. RLS returns only those tasks; one query
 * per workspace. `myWorkspaceIds` are already covered by the caller's own query.
 */
export async function listCollaborationTasks(
  userId: string,
  myWorkspaceIds: string[],
  filters: Pick<TaskFilters, "openOnly" | "status" | "completedAfter"> = {},
): Promise<TaskSummary[]> {
  const projectIds = await listMyCollaborationProjectIds(userId);
  if (!projectIds.length) return [];
  const supabase = await createClient();
  const { data, error } = await supabase.from("projects").select("id, workspace_id").in("id", projectIds);
  if (error) throw loadError("Failed to load shared projects", error);
  const byWorkspace = new Map<string, string[]>();
  for (const p of data) {
    if (myWorkspaceIds.includes(p.workspace_id)) continue;
    byWorkspace.set(p.workspace_id, [...(byWorkspace.get(p.workspace_id) ?? []), p.id]);
  }
  const lists = await Promise.all(
    [...byWorkspace].map(([workspaceId, ids]) => listTasks({ ...filters, workspaceId, projectIds: ids, assigneeId: userId })),
  );
  return lists.flat();
}

/** Rows per page on the task list (/tasks). */
export const TASKS_PER_PAGE = 50;

/**
 * One page of listTasks, ordered and cut in the database (same ordering as
 * sortTaskRows), with the total number of matching tasks.
 */
export async function listTasksPage(
  filters: TaskFilters,
  page: number,
): Promise<{ tasks: TaskSummary[]; total: number; page: number; pageCount: number }> {
  if (filters.assigneeIds?.length === 0 || filters.projectIds?.length === 0) return { tasks: [], total: 0, page: 1, pageCount: 1 };
  const supabase = await createClient();
  const current = Number.isInteger(page) && page > 0 ? page : 1;

  let query = filteredTasks(supabase, filters, { count: "exact" });
  for (const o of taskOrder(filters.sort)) query = query.order(o.column, o.options);
  const from = (current - 1) * TASKS_PER_PAGE;
  const { data, error, count } = await query.range(from, from + TASKS_PER_PAGE - 1);
  if (error) {
    // A page past the end answers 416 (PGRST103); show the last page's state instead of failing.
    if ((error as { code?: string }).code === "PGRST103") return { tasks: [], total: 0, page: current, pageCount: current };
    console.error("[data] Failed to load tasks:", error.code ?? "no-code", error.message);
    throw new Error("Failed to load tasks");
  }
  const rows = (data ?? []) as unknown as TaskSummaryRow[];
  const counts = embeddedSubtaskCounts(rows);
  const total = count ?? rows.length;
  return {
    tasks: rows.map((r) => toSummary(r, counts)),
    total,
    page: current,
    pageCount: Math.max(1, Math.ceil(total / TASKS_PER_PAGE)),
  };
}

/** Titles of specific tasks the caller can see (missing or hidden ids are omitted). */
export async function getTaskTitles(ids: string[]): Promise<Map<string, string>> {
  const titles = new Map<string, string>();
  const unique = [...new Set(ids)];
  if (unique.length === 0) return titles;
  const supabase = await createClient();
  for (const part of chunk(unique)) {
    const { data, error } = await supabase.from("tasks").select("id, title").in("id", part);
    if (error) throw loadError("Failed to load task titles", error);
    for (const t of data) titles.set(t.id, t.title);
  }
  return titles;
}

export type TaskDetail = TaskSummary & {
  description: string | null;
  estimatedHours: number | null;
  actualHours: number;
  creatorName: string | null;
  workspaceId: string;
  subtasks: TaskSummary[];
  permissions: { canManage: boolean; canEdit: boolean; canAssign: boolean; canUpdateStatus: boolean; canComplete: boolean; canDelete: boolean };
};

export const getTask = cache(async (taskId: string, session: Session): Promise<TaskDetail | null> => {
  const supabase = await createClient();

  // The task and its direct subtasks only need the id: one round trip, not two.
  // Subtask progress is embedded (SUBTASK_STATUS_EMBED: RLS-scoped, cancelled
  // subtasks excluded, as on the list pages), so no second wave is needed.
  const [{ data, error }, { data: children, error: childError }] = await Promise.all([
    supabase
      .from("tasks")
      .select(
        `${TASK_SUMMARY_SELECT}, ${SUBTASK_STATUS_EMBED}, description, estimated_hours, actual_hours, workspace_id,
         creator:profiles!tasks_created_by_fkey(full_name, email),
         projectInfo:projects!tasks_project_id_fkey(owner_id, created_by)`,
      )
      .eq("id", taskId)
      .maybeSingle(),
    supabase.from("tasks").select(`${TASK_SUMMARY_SELECT}, ${SUBTASK_STATUS_EMBED}`).eq("parent_task_id", taskId).order("created_at"),
  ]);

  if (error) throw loadError("Failed to load task", error);
  if (!data) return null;
  if (childError) throw loadError("Failed to load subtasks", childError);
  const childRows = children as unknown as (TaskSummaryRow & { subtasks?: { status: TaskStatus }[] | null })[];

  const row = data as unknown as TaskSummaryRow & {
    subtasks?: { status: TaskStatus }[] | null;
    description: string | null;
    estimated_hours: number | null;
    actual_hours: number;
    workspace_id: string;
    creator: { full_name: string | null; email: string | null } | null;
    projectInfo: { owner_id: string | null; created_by: string | null } | null;
  };
  const counts = embeddedSubtaskCounts([row, ...childRows]);

  const summary = toSummary(row, counts);
  const userId = session.user.id;
  const role = session.profile.role;
  // Three separate mirrors (the database remains authoritative): canManage
  // (can_manage_task) gates subtask-parent eligibility and comment/attachment
  // moderation; canEdit (can_edit_or_delete_own_task) gates the Edit button
  // and deletion; canAssign (can_assign_task) gates the assignee picker.
  const manageFacts = {
    createdBy: row.created_by,
    projectOwnerId: row.projectInfo?.owner_id ?? null,
    projectCreatedBy: row.projectInfo?.created_by ?? null,
    assignees: summary.assignees,
  };
  const canManage = canManageTaskAs(role, userId, manageFacts);
  const canEdit = canEditOrDeleteOwnTaskAs(role, userId, manageFacts);
  const canAssign = canAssignTaskAs(role, userId, manageFacts);
  const isAssignee = summary.assignees.some((a) => a.userId === userId);

  return {
    ...summary,
    description: row.description,
    estimatedHours: row.estimated_hours,
    actualHours: row.actual_hours,
    creatorName: row.creator?.full_name || row.creator?.email || null,
    workspaceId: row.workspace_id,
    subtasks: childRows.map((c) => toSummary(c, counts)),
    permissions: {
      canManage,
      canEdit,
      canAssign,
      canUpdateStatus: canEdit || isAssignee,
      // Workflow stages: the stage's owner or an approver completes a production stage (067).
      canComplete: (canEdit || isAssignee) && canCompleteDirectly(summary.stageKind, role, canAssign || canEdit, isAssignee),
      // Mirrors the "tasks: creators can delete their own tasks" policy (045):
      // creator-only, AND-ed with manage rights. No Super Admin branch.
      canDelete: row.created_by === userId && canEdit,
    },
  };
});

/**
 * Breadcrumb chain above a task, nearest parent last. Separate from getTask so
 * the task page can load it alongside members and comments, and callers that
 * only need permissions (workflow page, approveTask) skip it entirely. Hidden
 * ancestors (RLS) simply end the chain.
 */
export const getTaskAncestors = cache(async (parentId: string | null): Promise<{ id: string; title: string }[]> => {
  const supabase = await createClient();
  const chain: { id: string; title: string }[] = [];
  for (let depth = 0; parentId && depth < 20; depth++) {
    const { data: parent } = await supabase.from("tasks").select("id, title, parent_task_id").eq("id", parentId).maybeSingle();
    if (!parent) break;
    chain.unshift({ id: parent.id, title: parent.title });
    parentId = parent.parent_task_id;
  }
  return chain;
});

export type Comment = {
  id: string;
  comment: string;
  createdAt: string;
  updatedAt: string;
  userId: string | null;
  authorName: string | null;
};

export async function getTaskComments(taskId: string): Promise<Comment[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("task_comments")
    .select("id, comment, created_at, updated_at, user_id")
    .eq("task_id", taskId)
    .order("created_at");
  if (error) throw loadError("Failed to load comments", error);
  // Authors are read separately (not embedded): the embed depends on PostgREST's
  // relationship cache, which failed with PGRST200 after the database move.
  // RLS applies as before; a missing user_id or hidden profile gives no name.
  const authorIds = [...new Set(data.map((c) => c.user_id).filter((id): id is string => id !== null))];
  const authors = new Map<string, { full_name: string | null; email: string | null }>();
  if (authorIds.length > 0) {
    const { data: rows, error: authorError } = await supabase.from("profiles").select("id, full_name, email").in("id", authorIds);
    if (authorError) throw loadError("Failed to load comments", authorError);
    for (const p of rows) authors.set(p.id, { full_name: p.full_name, email: p.email });
  }
  return data.map((c) => {
    const author = c.user_id ? authors.get(c.user_id) : undefined;
    return {
      id: c.id,
      comment: c.comment,
      createdAt: c.created_at,
      updatedAt: c.updated_at,
      userId: c.user_id,
      authorName: author?.full_name || author?.email || null,
    };
  });
}

/** Possible parents for a task: tasks in the same project, excluding itself and its descendants. */
export async function getParentCandidates(projectId: string, excludeTaskId?: string) {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("tasks")
    .select("id, title, parent_task_id")
    .eq("project_id", projectId)
    .order("title");
  if (error) throw loadError("Failed to load tasks", error);
  if (!excludeTaskId) return data.map(({ id, title }) => ({ id, title }));

  const excluded = new Set([excludeTaskId]);
  let grew = true;
  while (grew) {
    grew = false;
    for (const t of data) {
      if (t.parent_task_id && excluded.has(t.parent_task_id) && !excluded.has(t.id)) {
        excluded.add(t.id);
        grew = true;
      }
    }
  }
  return data.filter((t) => !excluded.has(t.id)).map(({ id, title }) => ({ id, title }));
}

/** Shapes tasks for list/board views, with a best-effort permission hint. */
export function toTaskRows(tasks: TaskSummary[], session: Session, today = todayISO()) {
  const userId = session.user.id;
  const role = session.profile.role;
  return tasks.map((t) => {
    const isAssignee = t.assignees.some((a) => a.userId === userId);
    const canUpdateStatus =
      role === "SUPER_ADMIN" ||
      isAssignee ||
      (role === "ADMIN" && (t.createdBy === userId || t.assignees.some((a) => a.assignedBy === userId))) ||
      // Mirrors canEditOrDeleteOwnTaskAs (045): Operational Manager only for
      // tasks it personally created.
      (role === "OPERATIONAL_MANAGER" && t.createdBy === userId);
    // Workflow stages (067): best-effort hint -- the stage's owner, an Operational
    // Manager, or an Admin on the stage may complete it (the database decides).
    const approver =
      role === "OPERATIONAL_MANAGER" ||
      (role === "ADMIN" && (isAssignee || t.createdBy === userId || t.assignees.some((a) => a.assignedBy === userId)));
    return {
      id: t.id,
      title: t.title,
      status: t.status,
      priority: t.priority,
      scheduledDate: t.scheduledDate,
      dueDate: t.dueDate,
      scheduledTime: t.scheduledTime,
      dueAt: t.dueAt,
      progress: t.progress,
      parentTaskId: t.parentTaskId,
      projectName: t.projectName,
      clientName: t.clientName,
      subtaskTotal: t.subtaskTotal,
      subtaskDone: t.subtaskDone,
      assignees: t.assignees.map((a) => ({ userId: a.userId, name: a.fullName || a.email || "Unknown user" })),
      flags: taskFlags(t, today),
      canUpdateStatus,
      canComplete: canUpdateStatus && canCompleteDirectly(t.stageKind, role, approver, isAssignee),
      // Mirrors the "tasks: creators can delete their own tasks" RLS policy
      // (045): creator-only, and only Admin/Operational Manager ever have
      // delete rights at all (same as getTask's own canDelete, which also
      // checks canEditOrDeleteOwnTaskAs -- redundant here, since createdBy ===
      // userId alone already satisfies that function for both roles).
      canDelete: (role === "ADMIN" || role === "OPERATIONAL_MANAGER") && t.createdBy === userId,
    };
  });
}

/** Carry-forward rules live in a pure module (unit-tested); re-exported here. */
export function isCarriedForward(t: Pick<TaskSummary, "scheduledDate" | "status">, today = todayISO()) {
  return isCarriedForwardPure(t, today);
}

/** When the task was first assigned (earliest task_assignees.assigned_at). */
export function assignedAtOf(t: Pick<TaskSummary, "assignees">): string | null {
  return t.assignees.reduce<string | null>((min, a) => (!min || a.assignedAt < min ? a.assignedAt : min), null);
}

/**
 * The instant the priority SLA clock starts from: the task's original
 * created_at timestamp, exclusively. Deliberately never the scheduled start
 * date, the assignment time, or anything else that can change later --
 * created_at never changes, so this is the one anchor that's guaranteed
 * stable no matter how many times the task is rescheduled, reassigned or
 * edited.
 */
export function priorityTargetAnchor(t: Pick<TaskSummary, "createdAt">): string {
  return t.createdAt;
}

/** Priority target for a task and whether it has passed (open tasks only). */
export function priorityTargetInfo(t: Pick<TaskSummary, "priority" | "status" | "createdAt">) {
  const target = priorityTarget(priorityTargetAnchor(t), t.priority);
  const open = t.status !== "COMPLETED" && t.status !== "CANCELLED";
  return { target, missed: Boolean(target) && open && target!.getTime() < Date.now() };
}

export function taskFlags(t: TaskSummary, today = todayISO()) {
  const flags = taskFlagsPure(t, today);
  // Priority target: original created_at + P1 2h / P2 6h / P3 48h / P4 120h.
  // Never the scheduled start date or assignment time -- created_at is the
  // one timestamp that can't change out from under the SLA clock. Shown
  // alongside — never instead of — the manually set due date.
  if (t.status !== "COMPLETED" && t.status !== "CANCELLED") {
    const target = priorityTarget(priorityTargetAnchor(t), t.priority);
    if (target) {
      flags.push(
        target.getTime() < Date.now()
          ? { label: "Target missed", tone: "red" }
          : { label: `Target ${formatDateTime(target.toISOString())}`, tone: "blue" },
      );
    }
  }
  return flags;
}