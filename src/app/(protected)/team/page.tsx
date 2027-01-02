import { Users } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { UserAvatar } from "@/components/app/user-avatar";
import { AddEmployeeButton, MemberActions } from "@/components/team/member-controls";
import { EMPLOYEE_ROLES, ROLE_LABELS, ROUTE_ROLES, isEmployeeRole } from "@/lib/auth/roles";
import { listCompanyManagers } from "@/lib/data/employee-admin";
import { getAccountStatuses, type AccountStatus } from "@/lib/data/employees";
import { listTasks } from "@/lib/data/tasks";
import { departmentWorkspacesOf, getCompanyWideMembers, getMyWorkspaces, getWorkspaceMembers, workspaceToday } from "@/lib/data/workspace";
import { TEAM_OPTIONS, displayName, isOverdue } from "@/lib/domain";
import { cn } from "@/lib/utils";

import { NoWorkspace, getPageContext } from "../_components/context";

export const metadata: Metadata = { title: "Employees" };

const selectClass = "h-9 rounded-lg border border-input bg-background px-2 text-sm text-foreground";

export default async function TeamPage({ searchParams }: PageProps<"/team">) {
  const { session, workspace } = await getPageContext(ROUTE_ROLES["/team"]);
  if (!workspace) return <NoWorkspace session={session} />;

  const params = await searchParams;
  const get = (k: string) => (typeof params[k] === "string" ? (params[k] as string).trim() : "");
  const q = get("q").slice(0, 100);
  const dept = get("dept");
  const role = get("role");
  const active = get("active");

  const isSuperAdmin = session.profile.role === "SUPER_ADMIN";
  // Super Admin sees every department workspace's employees and task counts,
  // company-wide (previously scoped to just the active workspace); Admin and
  // Individual are unchanged.
  const departmentWorkspaces = isSuperAdmin ? departmentWorkspacesOf(await getMyWorkspaces()) : [];
  const [members, tasks, companyManagers, accountStatus] = await Promise.all([
    isSuperAdmin
      ? getCompanyWideMembers()
      : getWorkspaceMembers(workspace.id).then((ms) => ms.filter((m) => isEmployeeRole(m.role)).map((m) => ({ ...m, workspaceId: workspace.id }))),
    // Open/overdue/blocked counts below only involve unfinished tasks.
    isSuperAdmin
      ? Promise.all(departmentWorkspaces.map((w) => listTasks({ workspaceId: w.id, openOnly: true }))).then((lists) => lists.flat())
      : listTasks({ workspaceId: workspace.id, openOnly: true }),
    // Reporting-manager options: only super admins add or edit employees here.
    isSuperAdmin ? listCompanyManagers() : Promise.resolve([]),
    // Super admin only: invitation / sign-in status from Supabase Auth (server-side
    // lookup), started with the queries above instead of after them; only the
    // listed members' entries are ever read. Workspace access is edited on /hr/employees/[id].
    isSuperAdmin ? getAccountStatuses(null) : Promise.resolve(new Map<string, AccountStatus>()),
  ]);
  const me = session.user.id;

  const today = workspaceToday(workspace);
  const nameOf = new Map(members.map((m) => [m.userId, displayName({ full_name: m.fullName, email: m.email })]));

  const stats = new Map<string, { open: number; overdue: number; blocked: number }>();
  for (const t of tasks) {
    for (const a of t.assignees) {
      const s = stats.get(a.userId) ?? { open: 0, overdue: 0, blocked: 0 };
      if (t.status !== "COMPLETED" && t.status !== "CANCELLED") s.open += 1;
      if (t.status === "BLOCKED") s.blocked += 1;
      if (isOverdue(t.dueDate, t.status, today)) s.overdue += 1;
      stats.set(a.userId, s);
    }
  }

  const myTeam = members.filter((m) => m.managerId === me && m.isActive);
  const departments = [...new Set(members.map((m) => m.team?.trim()).filter((t): t is string => Boolean(t)))].sort((a, b) => a.localeCompare(b));
  const departmentOptions = [...new Set([...TEAM_OPTIONS, ...departments])].sort((a, b) => a.localeCompare(b));
  const filtered = members.filter((m) => {
    const name = nameOf.get(m.userId)!.toLowerCase();
    const needle = q.toLowerCase();
    if (q && ![name, m.email ?? "", m.jobTitle ?? ""].some((v) => v.toLowerCase().includes(needle))) return false;
    if (dept && (dept === "__none__" ? Boolean(m.team?.trim()) : m.team?.trim().toLowerCase() !== dept.toLowerCase())) return false;
    if (role && m.role !== role) return false;
    if (active === "active" && !m.isActive) return false;
    if (active === "inactive" && m.isActive) return false;
    return true;
  });
  // Reporting managers: active Super Admins, anyone who already is a reporting
  // manager, and this workspace's active Admins. Each person once.
  const workspaceAdmins = members
    .filter((m) => m.isActive && m.role === "ADMIN")
    .map((m) => ({ userId: m.userId, name: `${nameOf.get(m.userId)!}${m.jobTitle?.trim() ? ` · ${m.jobTitle.trim()}` : " · Admin"}` }))
    .sort((a, b) => a.name.localeCompare(b.name));
  const managers = [...companyManagers, ...workspaceAdmins].filter((m, i, all) => all.findIndex((o) => o.userId === m.userId) === i);

  return (
    <>
      <PageHeader
        title="Employees"
        description={`${members.length} employee${members.length === 1 ? "" : "s"}${
          isSuperAdmin ? " across all departments" : ` in ${workspace.name} · counts reflect tasks you can see`
        }`}
        actions={isSuperAdmin ? <AddEmployeeButton workspaceId={workspace.id} managers={managers} departments={departmentOptions} /> : null}
      />

      <Section title={`My team (${myTeam.length} direct report${myTeam.length === 1 ? "" : "s"})`} className="mb-6">
        {myTeam.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            Nobody reports to you yet.{isSuperAdmin ? " Set “Reports to” for members below." : " A super admin sets reporting lines."}
          </p>
        ) : (
          <ul className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
            {myTeam.map((m) => {
              const s = stats.get(m.userId) ?? { open: 0, overdue: 0, blocked: 0 };
              return (
                <li key={m.userId} className="flex items-center gap-3 rounded-lg border p-3">
                  <UserAvatar name={nameOf.get(m.userId)!} seed={m.userId} />
                  <div className="min-w-0 flex-1">
                    <Link href={`/tasks?scope=all&assignee=${m.userId}`} className="block truncate text-sm font-medium hover:underline">
                      {nameOf.get(m.userId)}
                    </Link>
                    <p className="text-xs text-muted-foreground">
                      {s.open} open ·{" "}
                      <span className={cn(s.overdue && "font-medium text-red-600")}>{s.overdue} overdue</span> ·{" "}
                      <span className={cn(s.blocked && "font-medium text-red-600")}>{s.blocked} blocked</span>
                    </p>
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </Section>

      <form action="/team" className="mb-3 flex flex-wrap items-end gap-2">
        <label className="grid gap-1 text-xs text-muted-foreground">
          Search
          <input type="search" name="q" defaultValue={q} placeholder="Name, email or designation" className={cn(selectClass, "w-56 px-2.5")} />
        </label>
        <label className="grid gap-1 text-xs text-muted-foreground">
          Department
          <select name="dept" defaultValue={dept} className={selectClass}>
            <option value="">All departments</option>
            {departments.map((d) => (
              <option key={d} value={d}>
                {d}
              </option>
            ))}
            <option value="__none__">No department</option>
          </select>
        </label>
        <label className="grid gap-1 text-xs text-muted-foreground">
          Role
          <select name="role" defaultValue={role} className={selectClass}>
            <option value="">All roles</option>
            {EMPLOYEE_ROLES.map((r) => (
              <option key={r} value={r}>
                {ROLE_LABELS[r]}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-xs text-muted-foreground">
          Status
          <select name="active" defaultValue={active} className={selectClass}>
            <option value="">Active and inactive</option>
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
          </select>
        </label>
        <button type="submit" className="h-9 rounded-lg border px-3 text-sm hover:bg-muted">
          Apply
        </button>
        <Link href="/team" className="h-9 px-2 text-sm leading-9 text-muted-foreground hover:underline">
          Clear
        </Link>
        <span className="ml-auto self-center text-xs text-muted-foreground">
          Showing {filtered.length} of {members.length}
        </span>
      </form>

      {filtered.length === 0 ? (
        <EmptyState icon={Users} title={members.length ? "No members match these filters" : "No members yet"} />
      ) : (
        <>
          {/* Desktop / tablet: table. */}
          <div className="hidden overflow-x-auto rounded-xl border bg-card md:block">
            <table className="w-full min-w-[48rem] text-sm">
              <thead className="border-b bg-muted/40 text-left text-xs text-muted-foreground">
                <tr>
                  <th className="px-4 py-2 font-medium">Employee</th>
                  <th className="px-3 py-2 font-medium">Role</th>
                  <th className="px-3 py-2 font-medium">Department</th>
                  <th className="px-3 py-2 font-medium">Reports to</th>
                  <th className="px-3 py-2 text-right font-medium">Open</th>
                  <th className="px-3 py-2 text-right font-medium">Overdue</th>
                  <th className="px-3 py-2 text-right font-medium">Blocked</th>
                  <th className="px-3 py-2 font-medium">Status</th>
                  {isSuperAdmin ? <th className="w-12 px-3 py-2"><span className="sr-only">Actions</span></th> : null}
                </tr>
              </thead>
              <tbody className="divide-y">
                {filtered.map((m) => {
                  const name = nameOf.get(m.userId)!;
                  const s = stats.get(m.userId) ?? { open: 0, overdue: 0, blocked: 0 };
                  return (
                    <tr key={m.userId} className={cn(!m.isActive && "opacity-60")}>
                      <td className="px-4 py-2.5">
                        <span className="flex items-center gap-2.5">
                          <UserAvatar name={name} seed={m.userId} />
                          <span className="min-w-0">
                            <span className="block truncate font-medium">
                              {name}
                              {m.userId === me ? <span className="ml-1 text-xs text-muted-foreground">(you)</span> : null}
                            </span>
                            <span className="block truncate text-xs text-muted-foreground">{[m.jobTitle, m.email].filter(Boolean).join(" · ")}</span>
                          </span>
                        </span>
                      </td>
                      <td className="px-3 py-2.5 whitespace-nowrap">{ROLE_LABELS[m.role]}</td>
                      <td className="px-3 py-2.5 text-muted-foreground">{m.team || "—"}</td>
                      <td className="px-3 py-2.5 text-muted-foreground">{m.managerId ? nameOf.get(m.managerId) ?? "—" : "—"}</td>
                      <td className="px-3 py-2.5 text-right tabular-nums">{s.open}</td>
                      <td className={cn("px-3 py-2.5 text-right tabular-nums", s.overdue && "font-medium text-red-600")}>{s.overdue}</td>
                      <td className={cn("px-3 py-2.5 text-right tabular-nums", s.blocked && "font-medium text-red-600")}>{s.blocked}</td>
                      <td className="px-3 py-2.5">
                        <span className="flex flex-wrap gap-1">
                          <span className={cn("rounded-md px-2 py-0.5 text-xs font-medium", m.isActive ? "bg-emerald-50 text-emerald-700" : "bg-zinc-100 text-zinc-600")}>
                            {m.isActive ? "Active" : "Inactive"}
                          </span>
                          {accountStatus.get(m.userId)?.pendingInvite ? (
                            <span className="rounded-md bg-blue-50 px-2 py-0.5 text-xs font-medium text-blue-700">Invite pending</span>
                          ) : null}
                          {m.isActive && accountStatus.get(m.userId)?.signInBlocked ? (
                            <span className="rounded-md bg-amber-50 px-2 py-0.5 text-xs font-medium text-amber-800">Sign-in blocked</span>
                          ) : null}
                        </span>
                      </td>
                      {isSuperAdmin ? (
                        <td className="px-3 py-2.5 text-right">
                          <MemberActions
                            workspaceId={m.workspaceId}
                            isSelf={m.userId === me}
                            member={{
                              userId: m.userId,
                              name,
                              fullName: m.fullName,
                              email: m.email,
                              role: m.role,
                              isActive: m.isActive,
                              canCreateProjects: m.canCreateProjects,
                              canCreateClientsProjects: m.canCreateClientsProjects,
                              jobTitle: m.jobTitle,
                              managerId: m.managerId,
                              team: m.team,
                              pendingInvite: Boolean(accountStatus.get(m.userId)?.pendingInvite),
                            }}
                          />
                        </td>
                      ) : null}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>

          {/* Mobile: cards. */}
          <ul className="grid gap-2 md:hidden">
            {filtered.map((m) => {
              const name = nameOf.get(m.userId)!;
              const s = stats.get(m.userId) ?? { open: 0, overdue: 0, blocked: 0 };
              return (
                <li key={m.userId} className={cn("rounded-xl border bg-card p-3", !m.isActive && "opacity-60")}>
                  <div className="flex items-start justify-between gap-2">
                    <span className="flex min-w-0 items-center gap-2.5">
                      <UserAvatar name={name} seed={m.userId} />
                      <span className="min-w-0">
                        <span className="block truncate font-medium">
                          {name}
                          {m.userId === me ? <span className="ml-1 text-xs text-muted-foreground">(you)</span> : null}
                        </span>
                        <span className="block truncate text-xs text-muted-foreground">{[ROLE_LABELS[m.role], m.team || null].filter(Boolean).join(" · ")}</span>
                      </span>
                    </span>
                    {isSuperAdmin ? (
                      <MemberActions
                        workspaceId={m.workspaceId}
                        isSelf={m.userId === me}
                        member={{
                          userId: m.userId,
                          name,
                          fullName: m.fullName,
                          email: m.email,
                          role: m.role,
                          isActive: m.isActive,
                          canCreateProjects: m.canCreateProjects,
                          canCreateClientsProjects: m.canCreateClientsProjects,
                          jobTitle: m.jobTitle,
                          managerId: m.managerId,
                          team: m.team,
                          pendingInvite: Boolean(accountStatus.get(m.userId)?.pendingInvite),
                        }}
                      />
                    ) : null}
                  </div>
                  <div className="mt-2 flex flex-wrap items-center gap-1.5 text-xs">
                    <span className="rounded-md bg-muted px-2 py-0.5 text-muted-foreground">{s.open} open</span>
                    <span className={cn("rounded-md px-2 py-0.5", s.overdue ? "bg-red-50 font-medium text-red-700" : "bg-muted text-muted-foreground")}>
                      {s.overdue} overdue
                    </span>
                    <span className={cn("rounded-md px-2 py-0.5", s.blocked ? "bg-red-50 font-medium text-red-700" : "bg-muted text-muted-foreground")}>
                      {s.blocked} blocked
                    </span>
                    <span className={cn("rounded-md px-2 py-0.5 font-medium", m.isActive ? "bg-emerald-50 text-emerald-700" : "bg-zinc-100 text-zinc-600")}>
                      {m.isActive ? "Active" : "Inactive"}
                    </span>
                    {accountStatus.get(m.userId)?.pendingInvite ? (
                      <span className="rounded-md bg-blue-50 px-2 py-0.5 font-medium text-blue-700">Invite pending</span>
                    ) : null}
                    {m.isActive && accountStatus.get(m.userId)?.signInBlocked ? (
                      <span className="rounded-md bg-amber-50 px-2 py-0.5 font-medium text-amber-800">Sign-in blocked</span>
                    ) : null}
                  </div>
                </li>
              );
            })}
          </ul>
        </>
      )}
    </>
  );
}
