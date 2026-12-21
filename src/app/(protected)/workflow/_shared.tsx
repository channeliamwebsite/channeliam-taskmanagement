import Link from "next/link";

import { Badge } from "@/components/ui/badge";
import type { DepartmentOption, MemberOption, ProjectOption } from "@/components/workflow/new-work-item-button";
import type { Session } from "@/lib/auth/dal";
import { listProjects } from "@/lib/data/projects";
import { listDepartments, type WorkItem } from "@/lib/data/workflow";
import { departmentWorkspacesOf, getMyWorkspaces } from "@/lib/data/workspace";
import { listWorkflowAssignableEmployees } from "@/lib/data/workflow";
import { cn } from "@/lib/utils";
import { DESTINATION_LABELS, PIPELINE_LABELS, STAGE_LABELS, type PipelineStage } from "@/lib/workflow";

export const canCoordinate = (session: Session) => session.profile.role === "ADMIN" || session.profile.role === "OPERATIONAL_MANAGER";

/**
 * Options for the New item form: projects of the department workspaces the
 * caller works in, and every active employee (066: an employee from another
 * department is given access to the chosen project only, by the database,
 * when they are made a coordinator, stage owner or publisher).
 */
export async function loadFormOptions(): Promise<{ members: MemberOption[]; projects: ProjectOption[]; departments: DepartmentOption[] }> {
  const [workspaces, departments, employees] = await Promise.all([getMyWorkspaces(), listDepartments(), listWorkflowAssignableEmployees()]);
  const deptWs = departmentWorkspacesOf(workspaces);
  const projects = await listProjects(deptWs[0]?.id ?? "", { workspaceIds: deptWs.map((w) => w.id) });
  const wsName = new Map(deptWs.map((w) => [w.id, w.name]));
  const deptName = new Map(departments.map((d) => [d.id, d.name]));
  return {
    members: employees.map((e) => ({ userId: e.id, name: e.name, departmentId: e.departmentId, departmentName: e.departmentId ? deptName.get(e.departmentId) ?? null : null })),
    projects: projects
      .filter((p) => p.status !== "ARCHIVED" && p.status !== "COMPLETED")
      .map((p) => ({ id: p.id, name: p.name, clientName: p.clientName, workspaceId: p.workspaceId, workspaceName: wsName.get(p.workspaceId) ?? "" }))
      .sort((a, b) => (a.clientName ?? "~").localeCompare(b.clientName ?? "~") || a.name.localeCompare(b.name)),
    departments: departments as DepartmentOption[],
  };
}

const PIPELINE_TONE: Record<PipelineStage, "neutral" | "info" | "warning" | "violet" | "success" | "danger" | "default"> = {
  RECEIVED: "neutral",
  PRODUCTION: "info",
  APPROVAL: "warning",
  PUBLISHING: "violet",
  VERIFICATION: "warning",
  DONE: "success",
  CANCELLED: "neutral",
};

export function PipelineBadge({ stage }: { stage: PipelineStage }) {
  return <Badge variant={PIPELINE_TONE[stage]}>{PIPELINE_LABELS[stage]}</Badge>;
}

const STATUS_WORD: Record<string, string> = { TODO: "assigned", IN_PROGRESS: "in progress", IN_REVIEW: "submitted", BLOCKED: "blocked", COMPLETED: "approved", CANCELLED: "cancelled" };

export function pubState(p: WorkItem["publications"][number]) {
  if (p.verifiedAt) return { label: "Verified", tone: "success" as const };
  if (p.publishedAt) return { label: "Published · awaiting verification", tone: "warning" as const };
  if (!p.taskId) return { label: p.scheduledAt ? "Planned" : "Waiting for approval", tone: "neutral" as const };
  if (p.scheduledAt && Date.parse(p.scheduledAt) < Date.now()) return { label: "Overdue", tone: "danger" as const };
  return { label: p.scheduledAt ? "Scheduled" : "Pending", tone: "violet" as const };
}

/** Compact row used on every department list. */
export function WorkItemRow({ item, references = 0, submissions = 0 }: { item: WorkItem; references?: number; submissions?: number }) {
  const required = item.publications.filter((p) => p.isRequired);
  const verified = required.filter((p) => p.verifiedAt).length;
  return (
    <li>
      <Link href={`/workflow/${item.id}`} className="grid gap-1.5 px-4 py-3 transition-colors hover:bg-accent/50 sm:px-5">
        <span className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
          {item.clientName ? <span className="font-medium text-foreground/80">{item.clientName}</span> : <span>Internal</span>}
          <span>· {item.projectName}</span>
          <span>· received {new Date(item.createdAt).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" })}</span>
          {item.priority === "URGENT" || item.priority === "HIGH" ? <Badge variant={item.priority === "URGENT" ? "danger" : "warning"}>{item.priority === "URGENT" ? "Urgent" : "High"}</Badge> : null}
        </span>
        <span className="flex flex-wrap items-center justify-between gap-2">
          <span className="font-medium">{item.title}</span>
          <PipelineBadge stage={item.pipeline} />
        </span>
        {item.description ? <span className="line-clamp-2 text-sm text-muted-foreground whitespace-pre-line">{item.description}</span> : null}
        {references || submissions ? (
          <span className="flex flex-wrap gap-1.5">
            {references ? <Badge variant="info">{references} reference{references === 1 ? "" : "s"}</Badge> : null}
            {submissions ? <Badge variant="neutral">{submissions} submitted file{submissions === 1 ? "" : "s"}</Badge> : null}
          </span>
        ) : null}
        <span className="flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted-foreground">
          {item.stages.filter((s) => s.stageKind !== "PUBLISHING").map((s) => (
            <span key={s.id} className={cn(s.changesRequested && "text-warning-foreground")}>
              {STAGE_LABELS[s.stageKind]} · {s.title}: <span className="text-foreground/80">{s.changesRequested ? "changes requested" : STATUS_WORD[s.status]}</span>
              {s.ownerName ? ` · ${s.ownerName}` : ""}
            </span>
          ))}
          {item.publications.length ? (
            <span>
              Posting {verified}/{required.length} verified
              {" · "}
              {item.publications.map((p) => `${DESTINATION_LABELS[p.destination]}: ${pubState(p).label.toLowerCase()}`).join(", ")}
            </span>
          ) : null}
        </span>
      </Link>
    </li>
  );
}
