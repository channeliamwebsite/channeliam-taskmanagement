import "server-only";

import { cache } from "react";

import type { Priority, TaskStatus } from "@/lib/domain";
import { createClient } from "@/lib/supabase/server";
import { chunk } from "@/lib/task-query";
import {
  changesRequested,
  itemPhases,
  pipelineStage,
  stageMetrics,
  type DepartmentCode,
  type Destination,
  type HistoryRow,
  type PipelineStage,
  type StageKind,
  type StageMetrics,
  type TimeEntryLite,
  type WorkflowType,
} from "@/lib/workflow";

export type Department = { id: string; code: DepartmentCode; name: string };

export type WorkflowStage = {
  id: string;
  title: string;
  status: TaskStatus;
  stageKind: StageKind;
  ownerId: string | null;
  ownerName: string | null;
  assignedAt: string | null;
  departmentId: string | null;
  dueDate: string | null;
  createdAt: string;
  completedAt: string | null;
  revisions: number;
  changesRequested: boolean;
  history: HistoryRow[];
};

export type Publication = {
  id: string;
  destination: Destination;
  isRequired: boolean;
  assigneeId: string | null;
  assigneeName: string | null;
  taskId: string | null;
  taskStatus: TaskStatus | null;
  taskOwnerId: string | null;
  taskOwnerName: string | null;
  scheduledAt: string | null;
  publishedAt: string | null;
  publishedBy: string | null;
  publishedByName: string | null;
  publishedUrl: string | null;
  verifiedAt: string | null;
  verifiedBy: string | null;
  verifiedByName: string | null;
};

export type WorkItem = {
  id: string;
  title: string;
  description: string | null;
  status: TaskStatus;
  priority: Priority | null;
  workflowType: WorkflowType;
  departmentId: string | null;
  workspaceId: string;
  projectId: string;
  projectName: string | null;
  clientName: string | null;
  ownerId: string | null;
  ownerName: string | null;
  createdBy: string | null;
  dueDate: string | null;
  createdAt: string;
  completedAt: string | null;
  stages: WorkflowStage[];
  publications: Publication[];
  pipeline: PipelineStage;
};

type Supabase = Awaited<ReturnType<typeof createClient>>;
type Person = { full_name: string | null; email: string | null } | null;
const nameOf = (p: Person) => p?.full_name || p?.email || null;

export const listDepartments = cache(async (): Promise<Department[]> => {
  const supabase = await createClient();
  const { data, error } = await supabase.from("departments").select("id, code, name").order("sort_order");
  if (error) throw new Error("Failed to load departments");
  return (data ?? []) as Department[];
});

/**
 * Every active employee (no Super Admins) for the workflow form: id, name and
 * department only (066, restricted to Admins and Operational Managers in the
 * database). Choosing someone from another department gives them access to
 * that one project, never to the department workspace.
 */
export async function listWorkflowAssignableEmployees(): Promise<{ id: string; name: string; departmentId: string | null }[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("list_workflow_assignable_employees");
  if (error) throw new Error("Failed to load employees");
  return (data ?? []).map((e) => ({ id: e.id, name: e.full_name?.trim() || "Unnamed employee", departmentId: e.department_id }));
}

const ITEM_SELECT = `
  id, title, description, status, priority, workflow_type, department_id, workspace_id, project_id, created_by,
  due_date, created_at, completed_at,
  project:projects!tasks_project_id_fkey(name, client_name, client:clients!projects_client_id_fkey(name)),
  assignees:task_assignees!task_assignees_task_id_fkey(user_id, is_primary, assigned_at, profile:profiles!task_assignees_user_id_fkey(full_name, email))
`;
const STAGE_SELECT = `
  id, title, status, stage_kind, parent_task_id, department_id, due_date, created_at, completed_at,
  assignees:task_assignees!task_assignees_task_id_fkey(user_id, is_primary, assigned_at, profile:profiles!task_assignees_user_id_fkey(full_name, email)),
  history:task_status_history(from_status, to_status, changed_at)
`;
const PUB_SELECT = `
  id, work_item_id, destination, is_required, assignee_id, task_id, scheduled_at, published_at, published_by, published_url, verified_at, verified_by,
  assignee:profiles!task_publications_assignee_id_fkey(full_name, email),
  publisher:profiles!task_publications_published_by_fkey(full_name, email),
  verifier:profiles!task_publications_verified_by_fkey(full_name, email)
`;

type AssigneeRow = { user_id: string; is_primary: boolean; assigned_at: string; profile: Person };
type ItemRow = {
  id: string; title: string; description: string | null; status: TaskStatus; priority: Priority | null; workflow_type: WorkflowType;
  department_id: string | null; workspace_id: string; project_id: string; created_by: string | null; due_date: string | null;
  created_at: string; completed_at: string | null;
  project: { name: string; client_name: string | null; client: { name: string } | null } | null;
  assignees: AssigneeRow[];
};
type StageRow = {
  id: string; title: string; status: TaskStatus; stage_kind: StageKind; parent_task_id: string; department_id: string | null;
  due_date: string | null; created_at: string; completed_at: string | null; assignees: AssigneeRow[];
  /** Embedded task_status_history rows (same RLS as a direct read); unordered. */
  history: { from_status: TaskStatus | null; to_status: TaskStatus; changed_at: string }[] | null;
};
type PubRow = {
  id: string; work_item_id: string; destination: Destination; is_required: boolean; assignee_id: string | null; task_id: string | null;
  scheduled_at: string | null; published_at: string | null; published_by: string | null; published_url: string | null;
  verified_at: string | null; verified_by: string | null; assignee: Person; publisher: Person; verifier: Person;
};

const primaryOf = (a: AssigneeRow[]) => a.find((x) => x.is_primary) ?? a[0] ?? null;

async function inChunks<T>(ids: string[], load: (part: string[]) => PromiseLike<{ data: unknown; error: unknown }>, what: string): Promise<T[]> {
  if (!ids.length) return [];
  const results = await Promise.all(chunk([...new Set(ids)]).map(load));
  const out: T[] = [];
  for (const r of results) {
    if (r.error) {
      console.error(`[data] ${what}:`, r.error);
      throw new Error(`Failed to load ${what}`);
    }
    out.push(...((r.data ?? []) as T[]));
  }
  return out;
}

async function loadHistory(supabase: Supabase, taskIds: string[]) {
  const rows = await inChunks<{ task_id: string; from_status: TaskStatus | null; to_status: TaskStatus; changed_at: string }>(
    taskIds,
    (part) => supabase.from("task_status_history").select("task_id, from_status, to_status, changed_at").in("task_id", part).order("changed_at"),
    "status history",
  );
  const map = new Map<string, HistoryRow[]>();
  for (const r of rows) map.set(r.task_id, [...(map.get(r.task_id) ?? []), { fromStatus: r.from_status, toStatus: r.to_status, changedAt: r.changed_at }]);
  return map;
}

/**
 * Stages (with their status history embedded), publications and the items'
 * own history: three queries in one parallel round trip.
 */
async function assemble(supabase: Supabase, items: ItemRow[]): Promise<{ items: WorkItem[]; history: Map<string, HistoryRow[]> }> {
  const ids = items.map((i) => i.id);
  const [stages, pubs, history] = await Promise.all([
    inChunks<StageRow>(ids, (part) => supabase.from("tasks").select(STAGE_SELECT).in("parent_task_id", part).not("stage_kind", "is", null).order("created_at"), "workflow stages"),
    inChunks<PubRow>(ids, (part) => supabase.from("task_publications").select(PUB_SELECT).in("work_item_id", part).order("destination"), "publications"),
    loadHistory(supabase, ids),
  ]);
  for (const s of stages) {
    const rows = [...(s.history ?? [])].sort((a, b) => a.changed_at.localeCompare(b.changed_at));
    history.set(s.id, rows.map((r) => ({ fromStatus: r.from_status, toStatus: r.to_status, changedAt: r.changed_at })));
  }
  const stageById = new Map(stages.map((s) => [s.id, s]));

  const result = items.map((i): WorkItem => {
    const owner = primaryOf(i.assignees);
    const myStages = stages.filter((s) => s.parent_task_id === i.id).map((s): WorkflowStage => {
      const o = primaryOf(s.assignees);
      const h = history.get(s.id) ?? [];
      return {
        id: s.id, title: s.title, status: s.status, stageKind: s.stage_kind, ownerId: o?.user_id ?? null, ownerName: o ? nameOf(o.profile) : null,
        assignedAt: o?.assigned_at ?? null, departmentId: s.department_id, dueDate: s.due_date, createdAt: s.created_at, completedAt: s.completed_at,
        revisions: h.filter((x) => x.fromStatus === "IN_REVIEW" && x.toStatus === "IN_PROGRESS").length, changesRequested: changesRequested(h), history: h,
      };
    });
    const myPubs = pubs.filter((p) => p.work_item_id === i.id).map((p): Publication => {
      const task = p.task_id ? stageById.get(p.task_id) : undefined;
      const to = task ? primaryOf(task.assignees) : null;
      return {
        id: p.id, destination: p.destination, isRequired: p.is_required, assigneeId: p.assignee_id, assigneeName: nameOf(p.assignee),
        taskId: p.task_id, taskStatus: task?.status ?? null, taskOwnerId: to?.user_id ?? null, taskOwnerName: to ? nameOf(to.profile) : null,
        scheduledAt: p.scheduled_at, publishedAt: p.published_at, publishedBy: p.published_by, publishedByName: nameOf(p.publisher),
        publishedUrl: p.published_url, verifiedAt: p.verified_at, verifiedBy: p.verified_by, verifiedByName: nameOf(p.verifier),
      };
    });
    return {
      id: i.id, title: i.title, description: i.description, status: i.status, priority: i.priority, workflowType: i.workflow_type,
      departmentId: i.department_id, workspaceId: i.workspace_id, projectId: i.project_id, projectName: i.project?.name ?? null,
      clientName: i.project?.client?.name ?? i.project?.client_name ?? null, ownerId: owner?.user_id ?? null, ownerName: owner ? nameOf(owner.profile) : null,
      createdBy: i.created_by, dueDate: i.due_date, createdAt: i.created_at, completedAt: i.completed_at, stages: myStages, publications: myPubs,
      pipeline: pipelineStage(i.status, myStages, myPubs),
    };
  });
  return { items: result, history };
}

/**
 * Workflow items the caller can see (RLS-scoped, across every workspace and
 * client): open ones plus those closed in the last `closedDays` days.
 */
export async function listWorkItems(opts: { type?: WorkflowType; closedDays?: number } = {}): Promise<WorkItem[]> {
  const supabase = await createClient();
  const since = new Date(Date.now() - (opts.closedDays ?? 14) * 86_400_000).toISOString();
  let q = supabase.from("tasks").select(ITEM_SELECT).neq("workflow_type", "NONE")
    .or(`status.not.in.(COMPLETED,CANCELLED),completed_at.gte.${since},updated_at.gte.${since}`)
    .order("created_at", { ascending: false }).limit(500);
  if (opts.type) q = q.eq("workflow_type", opts.type);
  const { data, error } = await q;
  if (error) {
    console.error("[data] work items:", error.code, error.message);
    throw new Error("Failed to load workflow items");
  }
  return (await assemble(supabase, (data ?? []) as unknown as ItemRow[])).items;
}

export async function getWorkItem(id: string): Promise<{ item: WorkItem; itemHistory: HistoryRow[] } | null> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("tasks").select(ITEM_SELECT).eq("id", id).neq("workflow_type", "NONE").maybeSingle();
  if (error) throw new Error("Failed to load the workflow item");
  if (!data) return null;
  const { items, history } = await assemble(supabase, [data as unknown as ItemRow]);
  return { item: items[0]!, itemHistory: history.get(id) ?? [] };
}

/** Publishing queue: every publication of items the caller can see that is not yet verified (plus recently verified). */
export async function listPublishingQueue(): Promise<WorkItem[]> {
  const items = await listWorkItems({ closedDays: 3 });
  return items.filter((i) => i.publications.length > 0);
}

// ---------------------------------------------------------------------------
// Turnaround analytics
// ---------------------------------------------------------------------------
export type MetricRow = { key: string; label: string; sub?: string | null; items: number; completed: number } & Omit<StageMetrics, "completed" | "revisions"> & {
  revisions: number;
  unstagedMs: number;
};
export type ItemTurnaround = {
  id: string; title: string; workflowType: WorkflowType; clientName: string | null; projectName: string | null; status: TaskStatus;
  createdAt: string; completedAt: string | null; productionMs: number; publishingMs: number; verificationMs: number; totalMs: number;
  approvalMs: number; revisions: number; unstagedMs: number;
};
export type ClientTurnaround = { key: string; client: string; project: string; tasks: number; completed: number; avgCompletionMs: number; open: number };

export type Turnaround = {
  from: string;
  to: string;
  items: ItemTurnaround[];
  byEmployee: MetricRow[];
  byDepartment: MetricRow[];
  byClient: MetricRow[];
  clientProjects: ClientTurnaround[];
  totals: { items: number; completed: number; avgTotalMs: number; avgProductionMs: number; avgApprovalMs: number; avgPublishingMs: number; avgVerificationMs: number };
};

function emptyRow(key: string, label: string, sub?: string | null): MetricRow {
  return { key, label, sub, items: 0, completed: 0, waitingMs: 0, productionMs: 0, revisionMs: 0, approvalMs: 0, blockedMs: 0, activeMs: 0, totalMs: 0, revisions: 0, unstagedMs: 0 };
}
function add(row: MetricRow, m: StageMetrics) {
  row.items += 1;
  if (m.completed) row.completed += 1;
  row.waitingMs += m.waitingMs;
  row.productionMs += m.productionMs;
  row.revisionMs += m.revisionMs;
  row.approvalMs += m.approvalMs;
  row.blockedMs += m.blockedMs;
  row.activeMs += m.activeMs;
  row.totalMs += m.totalMs;
  row.revisions += m.revisions;
}

/**
 * Request-to-completion and per-stage time for workflow items created in
 * [from, to), plus request-to-completion for every other top-level task
 * (per client/project). All reads are RLS-scoped: callers only measure work
 * they can already see.
 */
export async function loadTurnaround(from: string, to: string): Promise<Turnaround> {
  const supabase = await createClient();
  const [{ data: itemData, error: itemErr }, { data: taskData, error: taskErr }, departments, { data: people }] = await Promise.all([
    supabase.from("tasks").select(ITEM_SELECT).neq("workflow_type", "NONE").gte("created_at", from).lt("created_at", to).order("created_at").limit(2000),
    supabase.from("tasks")
      .select("id, status, created_at, completed_at, project:projects!tasks_project_id_fkey(name, client_name, client:clients!projects_client_id_fkey(name)), workspace:workspaces!tasks_workspace_id_fkey(is_personal)")
      .is("parent_task_id", null).eq("workflow_type", "NONE").gte("created_at", from).lt("created_at", to).limit(5000),
    listDepartments(),
    supabase.from("profiles").select("id, full_name, email, department_id"),
  ]);
  if (itemErr || taskErr) {
    console.error("[data] turnaround:", itemErr ?? taskErr);
    throw new Error("Failed to load turnaround data");
  }
  const { items, history } = await assemble(supabase, (itemData ?? []) as unknown as ItemRow[]);
  const stageIds = items.flatMap((i) => i.stages.map((s) => s.id));
  const entries = await inChunks<{ task_id: string; started_at: string; ended_at: string | null; duration_minutes: number | null }>(
    [...stageIds, ...items.map((i) => i.id)],
    (part) => supabase.from("time_entries").select("id, task_id, started_at, ended_at, duration_minutes").in("task_id", part),
    "time entries",
  );
  const entriesBy = new Map<string, TimeEntryLite[]>();
  for (const e of entries) entriesBy.set(e.task_id, [...(entriesBy.get(e.task_id) ?? []), { startedAt: e.started_at, endedAt: e.ended_at, durationMinutes: e.duration_minutes }]);
  const activeOf = (taskId: string) => stageMetrics({ createdAt: new Date(0).toISOString(), completedAt: null, history: [], timeEntries: entriesBy.get(taskId), now: 0 }).activeMs;

  const personById = new Map((people ?? []).map((p) => [p.id, p]));
  const deptById = new Map(departments.map((d) => [d.id, d]));
  const employees = new Map<string, MetricRow>();
  const depts = new Map<string, MetricRow>();
  const clients = new Map<string, MetricRow>();
  const itemRows: ItemTurnaround[] = [];

  for (const item of items) {
    const unstagedMs = activeOf(item.id);
    let approvalMs = 0;
    let revisions = 0;
    const clientKey = item.clientName ?? "Internal / no client";
    const clientRow = clients.get(clientKey) ?? emptyRow(clientKey, clientKey);
    for (const s of item.stages) {
      const m = stageMetrics({ createdAt: s.createdAt, assignedAt: s.assignedAt, completedAt: s.completedAt, history: history.get(s.id) ?? [], timeEntries: entriesBy.get(s.id) });
      approvalMs += m.approvalMs;
      revisions += m.revisions;
      if (s.ownerId) {
        const p = personById.get(s.ownerId);
        const row = employees.get(s.ownerId) ?? emptyRow(s.ownerId, s.ownerName ?? "Unknown", p?.department_id ? deptById.get(p.department_id)?.name : null);
        add(row, m);
        employees.set(s.ownerId, row);
      }
      const deptId = s.departmentId ?? (s.ownerId ? personById.get(s.ownerId)?.department_id ?? null : null) ?? item.departmentId;
      const dKey = deptId ?? "none";
      const drow = depts.get(dKey) ?? emptyRow(dKey, deptId ? deptById.get(deptId)?.name ?? "Department" : "No department");
      add(drow, m);
      depts.set(dKey, drow);
      add(clientRow, m);
    }
    clientRow.unstagedMs += unstagedMs;
    clients.set(clientKey, clientRow);
    const production = item.stages.filter((s) => s.stageKind !== "PUBLISHING");
    const productionDoneAt = production.length && production.every((s) => s.completedAt || s.status === "CANCELLED")
      ? production.map((s) => s.completedAt).filter(Boolean).sort().at(-1) ?? null
      : null;
    const req = item.publications.filter((p) => p.isRequired);
    const ph = itemPhases({
      createdAt: item.createdAt, completedAt: item.completedAt, productionDoneAt,
      publishedAts: req.map((p) => p.publishedAt), verifiedAts: req.map((p) => p.verifiedAt),
    });
    itemRows.push({
      id: item.id, title: item.title, workflowType: item.workflowType, clientName: item.clientName, projectName: item.projectName, status: item.status,
      createdAt: item.createdAt, completedAt: item.completedAt, ...ph, approvalMs, revisions, unstagedMs,
    });
  }

  type TaskRow = { id: string; status: TaskStatus; created_at: string; completed_at: string | null; project: ItemRow["project"]; workspace: { is_personal: boolean } | null };
  const cp = new Map<string, ClientTurnaround & { sum: number }>();
  for (const t of (taskData ?? []) as unknown as TaskRow[]) {
    if (t.workspace?.is_personal || t.status === "CANCELLED") continue;
    const client = t.project?.client?.name ?? t.project?.client_name ?? "Internal / no client";
    const project = t.project?.name ?? "—";
    const key = `${client}::${project}`;
    const row = cp.get(key) ?? { key, client, project, tasks: 0, completed: 0, avgCompletionMs: 0, open: 0, sum: 0 };
    row.tasks += 1;
    if (t.completed_at) {
      row.completed += 1;
      row.sum += Date.parse(t.completed_at) - Date.parse(t.created_at);
    } else row.open += 1;
    cp.set(key, row);
  }
  const clientProjects = [...cp.values()]
    .map(({ sum, ...r }) => ({ ...r, avgCompletionMs: r.completed ? sum / r.completed : 0 }))
    .sort((a, b) => a.client.localeCompare(b.client) || a.project.localeCompare(b.project));

  const done = itemRows.filter((i) => i.completedAt);
  const avg = (f: (i: ItemTurnaround) => number, list = itemRows) => (list.length ? list.reduce((s, i) => s + f(i), 0) / list.length : 0);
  const byLabel = (a: MetricRow, b: MetricRow) => a.label.localeCompare(b.label);
  return {
    from,
    to,
    items: itemRows.sort((a, b) => b.totalMs - a.totalMs),
    byEmployee: [...employees.values()].sort(byLabel),
    byDepartment: [...depts.values()].sort(byLabel),
    byClient: [...clients.values()].sort(byLabel),
    clientProjects,
    totals: {
      items: itemRows.length,
      completed: done.length,
      avgTotalMs: avg((i) => i.totalMs, done),
      avgProductionMs: avg((i) => i.productionMs),
      avgApprovalMs: avg((i) => i.approvalMs),
      avgPublishingMs: avg((i) => i.publishingMs),
      avgVerificationMs: avg((i) => i.verificationMs),
    },
  };
}

export type MyStage = {
  id: string; title: string; status: TaskStatus; stageKind: StageKind; dueDate: string | null; createdAt: string;
  priority: Priority | null; scheduledDate: string | null; projectName: string | null;
  parentId: string | null; parentTitle: string | null; parentBrief: string | null; references: number; clientName: string | null; publication: { id: string; destination: Destination; scheduledAt: string | null; publishedAt: string | null } | null;
};

/** Stages and publishing tasks owned by this user, across every client (open + last 7 days). */
export async function listMyStages(userId: string): Promise<MyStage[]> {
  const supabase = await createClient();
  const since = new Date(Date.now() - 7 * 86_400_000).toISOString();
  const { data, error } = await supabase
    .from("tasks")
    .select(`id, title, status, priority, scheduled_date, stage_kind, due_date, created_at, parent_task_id,
      project:projects!tasks_project_id_fkey(name, client_name, client:clients!projects_client_id_fkey(name)),
      mine:task_assignees!task_assignees_task_id_fkey!inner(user_id)`)
    .not("stage_kind", "is", null)
    .eq("mine.user_id", userId)
    .or(`status.not.in.(COMPLETED,CANCELLED),completed_at.gte.${since}`)
    .order("created_at", { ascending: false })
    .limit(300);
  if (error) {
    console.error("[data] my stages:", error.code, error.message);
    throw new Error("Failed to load your workflow stages");
  }
  type Row = { id: string; title: string; status: TaskStatus; priority: Priority | null; scheduled_date: string | null; stage_kind: StageKind; due_date: string | null; created_at: string; parent_task_id: string | null; project: ItemRow["project"] };
  const rows = (data ?? []) as unknown as Row[];
  const [parents, refs, pubs] = await Promise.all([
    inChunks<{ id: string; title: string; description: string | null }>(rows.map((r) => r.parent_task_id!).filter(Boolean), (part) => supabase.from("tasks").select("id, title, description").in("id", part), "parent titles"),
    inChunks<{ task_id: string }>(rows.map((r) => r.parent_task_id!).filter(Boolean), (part) => supabase.from("task_attachments").select("task_id").in("task_id", part).neq("kind", "FILE"), "reference counts"),
    inChunks<{ id: string; task_id: string; destination: Destination; scheduled_at: string | null; published_at: string | null }>(
      rows.filter((r) => r.stage_kind === "PUBLISHING").map((r) => r.id),
      (part) => supabase.from("task_publications").select("id, task_id, destination, scheduled_at, published_at").in("task_id", part),
      "publications",
    ),
  ]);
  const titleOf = new Map(parents.map((p) => [p.id, p.title]));
  const briefOf = new Map(parents.map((p) => [p.id, p.description]));
  const refCount = new Map<string, number>();
  for (const r of refs) refCount.set(r.task_id, (refCount.get(r.task_id) ?? 0) + 1);
  const pubOf = new Map(pubs.map((p) => [p.task_id, p]));
  return rows.map((r) => {
    const p = pubOf.get(r.id);
    return {
      id: r.id, title: r.title, status: r.status, stageKind: r.stage_kind, dueDate: r.due_date, createdAt: r.created_at,
      priority: r.priority, scheduledDate: r.scheduled_date, projectName: r.project?.name ?? null,
      parentId: r.parent_task_id,
      parentTitle: r.parent_task_id ? titleOf.get(r.parent_task_id) ?? null : null,
      parentBrief: r.parent_task_id ? briefOf.get(r.parent_task_id) ?? null : null,
      references: r.parent_task_id ? refCount.get(r.parent_task_id) ?? 0 : 0,
      clientName: r.project?.client?.name ?? r.project?.client_name ?? null,
      publication: p ? { id: p.id, destination: p.destination, scheduledAt: p.scheduled_at, publishedAt: p.published_at } : null,
    };
  });
}
