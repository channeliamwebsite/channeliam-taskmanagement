import { CheckSquare } from "lucide-react";
import type { Metadata } from "next";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { NewTaskButton } from "@/components/tasks/new-task-button";
import { TaskBoard } from "@/components/tasks/task-board";
import { TaskFilters } from "@/components/tasks/task-filters";
import { TaskList } from "@/components/tasks/task-list";
import { listClientOptions } from "@/lib/data/clients";
import { listMyCollaborationProjectIds } from "@/lib/data/collaborators";
import { listProjectOptions } from "@/lib/data/projects";
import { TaskPager } from "@/components/tasks/task-pager";
import { isNewsDesk, newsDeskInfo } from "@/lib/data/news-desk";
import { listTasks, listTasksPage, toTaskRows, type TaskSummary } from "@/lib/data/tasks";
import { withNewsDesk } from "@/lib/news-desk";
import { createClient } from "@/lib/supabase/server";
import { departmentWorkspacesOf, getCompanyWideMembers, getMyWorkspaces, getWorkspaceMembers, workspaceToday } from "@/lib/data/workspace";
import { displayName, isPriority, isTaskStatus } from "@/lib/domain";

import { NoWorkspace, getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "Tasks" };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const SORTS = ["updated", "due", "start", "priority"] as const;

export default async function TasksPage({ searchParams }: PageProps<"/tasks">) {
  const { session, workspace } = await getPageContext();
  if (!workspace) return <NoWorkspace session={session} />;

  const params = await searchParams;
  const get = (k: string) => (typeof params[k] === "string" ? (params[k] as string) : undefined);
  const scope = get("scope") ?? "mine";
  const project = get("project");
  const client = get("client");
  const assignee = get("assignee");
  const status = get("status");
  const priority = get("priority");
  const department = get("dept");
  const date = (k: string) => {
    const v = get(k);
    return v && ISO_DATE.test(v) ? v : undefined;
  };
  const sort = SORTS.find((s) => s === get("sort"));
  // Super admins have no task board (oversight happens on the dashboard): a
  // direct ?view=board link shows the list instead.
  const view = get("view") === "board" && session.profile.role !== "SUPER_ADMIN" ? "board" : "list";
  const userId = session.user.id;
  const today = workspaceToday(workspace);
  const isSuperAdmin = session.profile.role === "SUPER_ADMIN";
  const isOperationalManager = session.profile.role === "OPERATIONAL_MANAGER";
  // Super Admin and Operational Manager: tasks and members are company-wide,
  // across every department (non-personal) workspace -- same
  // getCompanyWideMembers()/departmentWorkspacesOf() as the Employees, Team
  // Today and Dashboard pages. workspaceIds (tasks.ts) runs this as a single
  // correctly-paginated/sorted/counted query instead of merging several
  // paginated results in JS, which would not sort or count correctly across
  // workspaces. Operational Manager, unlike Super Admin, does create and
  // assign tasks here, so the member list company-wide is also what makes
  // the assignee picker below able to assign across departments. Admin and
  // Individual are unchanged.
  const isCompanyWideReader = isSuperAdmin || isOperationalManager;
  const allWorkspaces = isCompanyWideReader ? await getMyWorkspaces() : [];
  const departmentWorkspaceIds = departmentWorkspacesOf(allWorkspaces).map((w) => w.id);
  const workspaceNameById = new Map(allWorkspaces.map((w) => [w.id, w.name]));

  // "My tasks" (scope=mine, no other assignee chosen): everything assigned to
  // me in every workspace I belong to -- all clients in one place (2.0).
  // RLS still scopes every row; other scopes are unchanged.
  const mineEverywhere = scope === "mine" && !(assignee && UUID.test(assignee));
  const myWorkspaceIds = mineEverywhere ? (await getMyWorkspaces()).map((w) => w.id) : [];
  // Started now so it runs alongside the queries below instead of after them.
  const externalPromise = scope === "mine" && view !== "board" ? collaborationTasks(userId, workspace.id) : Promise.resolve([]);

  const optionsPromise = Promise.all([
    // Project/client filter options, company-wide for Super Admin and
    // Operational Manager too -- so the filters (and, for Operational
    // Manager, the New task dialog's project list) work across every
    // department, not just whichever one is active.
    listProjectOptions(workspace.id, { workspaceIds: isCompanyWideReader ? departmentWorkspaceIds : undefined }),
    isCompanyWideReader ? getCompanyWideMembers() : getWorkspaceMembers(workspace.id),
    // Every client for the New task dialog (assigners only).
    session.permissions.assignTasks ? listClientOptions(workspace.id) : Promise.resolve([]),
  ]);

  // Open tasks by default; "Any status" (status=all) or a chosen status searches history.
  const statusFilter = isTaskStatus(status) ? status : undefined;
  const page = Number(get("page") ?? "1");
  // The task query only waits for the project/member lists when the client or
  // department filter needs them; otherwise both load at the same time.
  const tasksPromise = (async () => {
    let clientProjectIds: string[] | undefined;
    let departmentIds: string[] | undefined;
    if (client || department) {
      const [projects, members] = await optionsPromise;
      clientProjectIds =
        client === "none"
          ? projects.filter((p) => !p.clientId).map((p) => p.id)
          : client && UUID.test(client)
            ? projects.filter((p) => p.clientId === client).map((p) => p.id)
            : undefined;
      // Department = the assignee's team (profiles.team); "none" = people with no department.
      departmentIds = department
        ? members
            .filter((m) => (department === "none" ? !m.team?.trim() : m.team?.trim().toLowerCase() === department.toLowerCase()))
            .map((m) => m.userId)
        : undefined;
    }
    return listTasksPage({
      workspaceId: workspace.id,
      workspaceIds: mineEverywhere && myWorkspaceIds.length ? myWorkspaceIds : isCompanyWideReader ? departmentWorkspaceIds : undefined,
      projectId: project && UUID.test(project) ? project : undefined,
      projectIds: clientProjectIds,
      assigneeId: assignee && UUID.test(assignee) ? assignee : scope === "mine" ? userId : undefined,
      createdBy: scope === "created" ? userId : undefined,
      status: statusFilter,
      openOnly: !statusFilter && status !== "all",
      priority: isPriority(priority) ? priority : undefined,
      search: get("q"),
      assigneeIds: departmentIds,
      startFrom: date("startFrom"),
      startTo: date("startTo"),
      dueFrom: date("dueFrom"),
      dueTo: date("dueTo"),
      sort,
    }, page);
  })();
  const [[projects, members, clientOptions], { tasks, total, page: currentPage, pageCount }, externalTasks] = await Promise.all([
    optionsPromise,
    tasksPromise,
    externalPromise,
  ]);

  // News Desk employees: headline, content type and stage instead of client / project.
  const newsDesk = await isNewsDesk(session);
  const deskInfo = newsDesk ? await newsDeskInfo([...tasks, ...externalTasks]) : new Map();
  const rows = withNewsDesk(toTaskRows(tasks, session, today), deskInfo);
  const canAssign = session.permissions.assignTasks;
  const memberOptions = members.map((m) => ({
    userId: m.userId,
    name: displayName({ full_name: m.fullName, email: m.email }),
    role: m.role,
    isActive: m.isActive,
    team: m.team,
  }));
  const clients = [
    ...new Map(projects.filter((p) => p.clientId && p.clientName).map((p) => [p.clientId!, p.clientName!])).entries(),
  ]
    .map(([id, name]) => ({ id, name }))
    .sort((a, b) => a.name.localeCompare(b.name));
  // Department-labelled project options for the filter dropdown only (never
  // the New task dialog's own project list), so same-named projects in
  // different departments are never shown as indistinguishable.
  const filterProjects = isCompanyWideReader
    ? projects.map((p) => ({ ...p, name: `${p.name} — ${workspaceNameById.get(p.workspaceId) ?? "—"}` }))
    : projects;
  const filterClients = isCompanyWideReader
    ? clients.map((c) => {
        const p = projects.find((pr) => pr.clientId === c.id);
        return { ...c, name: p ? `${c.name} — ${workspaceNameById.get(p.workspaceId) ?? "—"}` : c.name };
      })
    : clients;
  const title = view === "board" ? "Task Board" : scope === "mine" ? "My Tasks" : "Tasks";
  const external = externalTasks.length ? withNewsDesk(toTaskRows(externalTasks, session), deskInfo) : [];

  return (
    <>
      <PageHeader
        title={title}
        description={`${total} task${total === 1 ? "" : "s"}${isCompanyWideReader ? " across all departments" : ` in ${workspace.name}`}`}
        actions={
          <div className="flex flex-wrap items-center gap-2">
            {session.permissions.createTasks ? (
              <NewTaskButton
                projects={projects}
                clients={clientOptions}
                members={memberOptions}
                workspaceId={workspace.id}
                selfOnly={canAssign ? null : { userId }}
                allowRecurring={canAssign}
              />
            ) : null}
          </div>
        }
      />
      <TaskFilters projects={filterProjects} members={memberOptions} clients={filterClients} openByDefault showBoard={session.profile.role !== "SUPER_ADMIN"} />
      {rows.length === 0 ? (
        <EmptyState
          icon={CheckSquare}
          title={scope === "mine" ? "No tasks assigned to you" : "No tasks found"}
          description={
            canAssign
              ? projects.length
                ? "Create a task or adjust the filters."
                : "Create a project first, then add tasks to it."
              : "Tasks assigned to you will appear here."
          }
        />
      ) : view === "board" ? (
        <TaskBoard tasks={rows} today={today} />
      ) : (
        <TaskList tasks={rows} today={today} selectable newsDesk={newsDesk} />
      )}
      <TaskPager page={currentPage} pageCount={pageCount} total={total} />
      {external.length ? (
        <Section title={`From other workspaces (${external.length})`} className="mt-6">
          <p className="mb-2 text-xs text-muted-foreground">Tasks assigned to you in projects you were given access to.</p>
          <TaskList tasks={external} today={today} newsDesk={newsDesk} />
        </Section>
      ) : null}
    </>
  );
}

/**
 * Tasks assigned to the user in projects of other workspaces they were given
 * access to (030). RLS returns only those tasks; one query per workspace.
 */
async function collaborationTasks(userId: string, activeWorkspaceId: string): Promise<TaskSummary[]> {
  const projectIds = await listMyCollaborationProjectIds(userId);
  if (!projectIds.length) return [];
  const supabase = await createClient();
  const { data } = await supabase.from("projects").select("id, workspace_id").in("id", projectIds);
  const byWorkspace = new Map<string, string[]>();
  for (const p of data ?? []) {
    if (p.workspace_id === activeWorkspaceId) continue;
    byWorkspace.set(p.workspace_id, [...(byWorkspace.get(p.workspace_id) ?? []), p.id]);
  }
  const lists = await Promise.all(
    [...byWorkspace].map(([workspaceId, ids]) => listTasks({ workspaceId, projectIds: ids, assigneeId: userId })),
  );
  return lists.flat();
}
