"use client";

import { ChevronRight, CornerDownRight, Trash2 } from "lucide-react";
import Link from "next/link";
import { useMemo, useState, useTransition } from "react";
import { toast } from "sonner";

import { ConfirmDialog } from "@/components/app/confirm-dialog";
import { ImpactSummary, useDeletionImpact } from "@/components/app/deletion-impact";
import { PriorityBadge } from "@/components/app/badges";
import { AvatarStack } from "@/components/app/user-avatar";
import { Button } from "@/components/ui/button";
import { bulkDeleteTasks, getBulkTaskDeletionImpact } from "@/lib/actions/tasks";
import { describeImpact } from "@/lib/deletion";
import { formatDate, formatDateTime, isOverdue, type Priority, type TaskStatus } from "@/lib/domain";
import { cn } from "@/lib/utils";
import { NewsDeskTags } from "@/components/workflow/news-desk-tags";
import { useRowLink } from "@/components/app/row-link";

import { ScheduleInput } from "./schedule-input";
import { TaskStatusSelect } from "./task-status-select";

export type TaskRow = {
  id: string;
  title: string;
  status: TaskStatus;
  priority: Priority;
  scheduledDate?: string | null;
  dueDate: string | null;
  /** Recurring occurrences only (migration 054): time-of-day paired with scheduledDate, and the hour-precision instant dueDate was derived from. Undefined for a manually-created task. */
  scheduledTime?: string | null;
  dueAt?: string | null;
  progress: number;
  parentTaskId: string | null;
  projectName: string | null;
  clientName?: string | null;
  subtaskTotal?: number;
  subtaskDone?: number;
  assignees: { userId: string; name: string }[];
  canUpdateStatus: boolean;
  /** False for a workflow stage the viewer may not approve (063); defaults to canUpdateStatus. */
  canComplete?: boolean;
  /** Optional labels such as "Carried forward" or "Overdue". */
  flags?: { label: string; tone: "red" | "amber" | "blue" }[];
  /** Whether the viewer may delete this task (mirrors the RLS delete policy). Only used when `selectable`. */
  canDelete?: boolean;
  /** News Desk view (UI only): the workflow item's headline, content type and the viewer's stage. */
  headline?: string | null;
  contentType?: string | null;
  stageLabel?: string | null;
  /** News Desk: the item's shared workflow workspace, opened by the headline and the row. */
  workspaceHref?: string | null;
};

type Node = TaskRow & { children: Node[] };

/** Builds a forest; tasks whose parent is not in the list become roots. */
function buildTree(rows: TaskRow[]): Node[] {
  const byId = new Map<string, Node>(rows.map((r) => [r.id, { ...r, children: [] }]));
  const roots: Node[] = [];
  for (const node of byId.values()) {
    const parent = node.parentTaskId ? byId.get(node.parentTaskId) : undefined;
    if (parent) parent.children.push(node);
    else roots.push(node);
  }
  return roots;
}

const GRID =
  "xl:grid-cols-[minmax(14rem,1fr)_minmax(8rem,11rem)_6.5rem_6.5rem_8rem_9rem_6.5rem]";
/** News Desk: no Client / project column; the task column takes the space. */
const NEWS_GRID = "xl:grid-cols-[minmax(18rem,1fr)_6.5rem_6.5rem_8rem_9rem_6.5rem]";

const TONES = {
  red: "bg-red-50 text-red-700",
  amber: "bg-amber-50 text-amber-800",
  blue: "bg-blue-50 text-blue-700",
};

export function TaskList({
  tasks,
  showProject = true,
  today,
  /** Opt-in: checkboxes, a "select all" + delete toolbar, and a bulk-delete confirmation. Off everywhere this isn't passed, so every other page using TaskList is unchanged. */
  selectable = false,
  /** News Desk employees: headline, content type and stage instead of client / project. */
  newsDesk = false,
}: {
  tasks: TaskRow[];
  showProject?: boolean;
  today: string;
  selectable?: boolean;
  newsDesk?: boolean;
}) {
  const grid = newsDesk ? NEWS_GRID : GRID;
  const rowLink = useRowLink();
  const tree = useMemo(() => buildTree(tasks), [tasks]);
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set());
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [pending, startTransition] = useTransition();

  function toggle(id: string) {
    setCollapsed((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  // Only tasks the viewer may actually delete (mirrors the RLS policy) are selectable at all.
  const deletableIds = useMemo(() => tasks.filter((t) => t.canDelete).map((t) => t.id), [tasks]);
  const allSelected = deletableIds.length > 0 && deletableIds.every((id) => selected.has(id));

  function toggleOne(id: string) {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  function toggleAll() {
    setSelected((prev) => (prev.size === deletableIds.length ? new Set() : new Set(deletableIds)));
  }

  const impact = useDeletionImpact(confirmOpen, () => getBulkTaskDeletionImpact([...selected]));

  function renderNode(node: Node, depth: number): React.ReactNode {
    const overdue = isOverdue(node.dueDate, node.status, today);
    const isCollapsed = collapsed.has(node.id);
    const total = node.subtaskTotal ?? node.children.length;
    const done = node.subtaskDone ?? node.children.filter((c) => c.status === "COMPLETED").length;
    const where = [node.clientName, node.projectName].filter(Boolean).join(" · ");
    // News Desk workflow stages: headline only; it and the row open the shared workspace.
    const desk = newsDesk && node.headline ? node : null;
    const href = desk?.workspaceHref ?? `/tasks/${node.id}`;

    return (
      <li key={node.id}>
        <div
          className={cn(
            "grid grid-cols-[1fr_auto] items-center gap-x-3 gap-y-1.5 px-3 py-2 hover:bg-muted/40",
            grid,
            depth > 0 && "bg-muted/15",
            desk?.workspaceHref && "cursor-pointer",
          )}
          onClick={desk ? rowLink(desk.workspaceHref) : undefined}
        >
          {/* Task */}
          <div className="flex min-w-0 items-center gap-1.5" style={{ paddingLeft: `${depth * 1.25}rem` }}>
            {selectable ? (
              node.canDelete ? (
                <input
                  type="checkbox"
                  checked={selected.has(node.id)}
                  onChange={() => toggleOne(node.id)}
                  aria-label={`Select ${node.title}`}
                  className="size-3.5 shrink-0 rounded accent-primary"
                />
              ) : (
                <span className="size-3.5 shrink-0" />
              )
            ) : null}
            {node.children.length ? (
              <button
                type="button"
                onClick={() => toggle(node.id)}
                className="inline-flex size-5 shrink-0 items-center justify-center rounded text-muted-foreground hover:bg-muted"
                aria-label={isCollapsed ? `Expand ${node.title}` : `Collapse ${node.title}`}
                aria-expanded={!isCollapsed}
              >
                <ChevronRight className={cn("size-3.5 transition-transform", !isCollapsed && "rotate-90")} />
              </button>
            ) : depth > 0 ? (
              <CornerDownRight className="size-3.5 shrink-0 text-muted-foreground/60" aria-hidden="true" />
            ) : (
              <span className="w-5 shrink-0" />
            )}
            <div className="min-w-0">
              <Link
                href={href}
                title={desk ? desk.headline! : node.title}
                className={cn(
                  "line-clamp-2 text-sm font-medium break-words hover:underline",
                  !desk && "xl:block xl:truncate",
                  node.status === "COMPLETED" && "text-muted-foreground line-through",
                )}
              >
                {desk ? desk.headline : node.title}
              </Link>
              <span className="flex flex-wrap items-center gap-1">
                {newsDesk ? <NewsDeskTags contentType={node.contentType} stageLabel={node.stageLabel} /> : null}
                {total ? (
                  <span className="text-[11px] text-muted-foreground tabular-nums">
                    {done}/{total} subtasks done
                  </span>
                ) : null}
                {node.flags?.map((f) => (
                  <span key={f.label} className={cn("rounded px-1.5 py-px text-[11px] font-medium", TONES[f.tone])}>
                    {f.label}
                  </span>
                ))}
                {showProject && !newsDesk && where ? <span className="truncate text-[11px] text-muted-foreground xl:hidden">{where}</span> : null}
              </span>
            </div>
          </div>

          {/* Client / project (not for the News Desk) */}
          <div className={cn("hidden min-w-0", !newsDesk && "xl:block")}>
            {showProject ? (
              <>
                <span className="block truncate text-xs">{node.projectName ?? "—"}</span>
                <span className="block truncate text-[11px] text-muted-foreground">{node.clientName ?? "Internal"}</span>
              </>
            ) : (
              <span className="text-xs text-muted-foreground">—</span>
            )}
          </div>

          {/* Assignee */}
          <div className="col-start-1 row-start-2 pl-6 xl:col-auto xl:row-auto xl:pl-0">
            <AvatarStack people={node.assignees.map((a) => ({ id: a.userId, name: a.name }))} />
          </div>

          {/* Priority */}
          <div className="hidden xl:block">
            <PriorityBadge priority={node.priority} />
          </div>

          {/* Status */}
          <div className="col-start-2 row-start-1 justify-self-end xl:col-auto xl:row-auto xl:justify-self-start">
            <TaskStatusSelect taskId={node.id} status={node.status} disabled={!node.canUpdateStatus} allowComplete={node.canComplete ?? true} />
          </div>

          {/* Scheduled */}
          <div className="col-span-2 flex flex-wrap items-center gap-2 pl-6 xl:col-span-1 xl:pl-0">
            <span className="xl:hidden">
              <PriorityBadge priority={node.priority} />
            </span>
            {node.canUpdateStatus && node.status !== "COMPLETED" && node.status !== "CANCELLED" ? (
              <ScheduleInput taskId={node.id} value={node.scheduledDate ?? null} />
            ) : (
              <span className="text-xs text-muted-foreground">{node.scheduledDate ? formatDate(node.scheduledDate) : "—"}</span>
            )}
            {node.scheduledTime ? <span className="text-xs text-muted-foreground">{node.scheduledTime.slice(0, 5)}</span> : null}
            <span className={cn("text-xs xl:hidden", overdue ? "font-medium text-red-600" : "text-muted-foreground")}>
              {node.dueAt ? `Due ${formatDateTime(node.dueAt)}` : node.dueDate ? `Due ${formatDate(node.dueDate)}` : ""}
            </span>
          </div>

          {/* Due */}
          <div className={cn("hidden text-xs xl:block", overdue ? "font-medium text-red-600" : "text-muted-foreground")}>
            {node.dueAt ? formatDateTime(node.dueAt) : node.dueDate ? formatDate(node.dueDate) : "—"}
          </div>
        </div>
        {node.children.length && !isCollapsed ? (
          <ul className="border-t border-dashed">{node.children.map((c) => renderNode(c, depth + 1))}</ul>
        ) : null}
      </li>
    );
  }

  return (
    <div className="overflow-hidden rounded-xl border bg-card">
      {selectable && deletableIds.length ? (
        <div className="flex flex-wrap items-center gap-3 border-b bg-muted/20 px-3 py-2 text-xs">
          <label className="flex items-center gap-2">
            <input
              type="checkbox"
              checked={allSelected}
              onChange={toggleAll}
              aria-label="Select all deletable tasks"
              className="size-3.5 shrink-0 rounded accent-primary"
            />
            Select all ({deletableIds.length})
          </label>
          {selected.size ? (
            <span className="ml-auto flex items-center gap-2">
              <span className="text-muted-foreground">
                {selected.size} selected
              </span>
              <Button type="button" size="sm" variant="destructive" onClick={() => setConfirmOpen(true)}>
                <Trash2 aria-hidden="true" /> Delete selected
              </Button>
            </span>
          ) : null}
        </div>
      ) : null}
      <div
        className={cn(
          "hidden gap-x-3 border-b bg-muted/40 px-3 py-2 text-xs font-medium text-muted-foreground xl:grid",
          grid,
        )}
      >
        <span className="pl-6">{newsDesk ? "Headline / task" : "Task"}</span>
        {newsDesk ? null : <span>Client / project</span>}
        <span>Assignee</span>
        <span>Priority</span>
        <span>Status</span>
        <span>Scheduled</span>
        <span>Due</span>
      </div>
      <ul className="divide-y">{tree.map((n) => renderNode(n, 0))}</ul>

      {selectable ? (
        <ConfirmDialog
          open={confirmOpen}
          onOpenChange={setConfirmOpen}
          title={`Delete ${selected.size} task${selected.size === 1 ? "" : "s"}?`}
          description="These tasks will be permanently deleted. Assigned people are not affected."
          pending={pending}
          confirmDisabled={impact.status !== "ready"}
          onConfirm={() =>
            startTransition(async () => {
              const ids = [...selected];
              const result = await bulkDeleteTasks(ids);
              if (result.ok) {
                toast.success(`${result.data.deleted} task${result.data.deleted === 1 ? "" : "s"} deleted`);
                setSelected(new Set());
                setConfirmOpen(false);
              } else {
                toast.error(result.error);
              }
            })
          }
        >
          <ImpactSummary
            state={impact}
            lines={impact.status === "ready" ? describeImpact(impact.data) : []}
            empty="No subtasks, comments, attachments or time entries are attached."
          />
        </ConfirmDialog>
      ) : null}
    </div>
  );
}
