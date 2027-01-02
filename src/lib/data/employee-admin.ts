import "server-only";

import type { EmployeeMember, ManagerOption, WorkspaceOption } from "@/components/team/member-controls";
import { ROLE_LABELS, type UserRole } from "@/lib/auth/roles";
import { TEAM_OPTIONS, displayName } from "@/lib/domain";
import { createClient } from "@/lib/supabase/server";

import { getAccountStatuses } from "./employees";
import { loadError } from "./errors";
import { getMyWorkspaces } from "./workspace";

type Person = { id: string; full_name: string | null; email: string | null; role: UserRole; job_title: string | null; is_active: boolean; manager_id: string | null };

/**
 * Active people who may be chosen as a reporting manager anywhere in the
 * company: Super Admins, and everyone who already is somebody's reporting
 * manager whatever their role (so editing an employee never drops the manager
 * they have).
 */
function companyManagers(people: readonly Person[]) {
  const managing = new Set(people.map((p) => p.manager_id));
  return people.filter((p) => p.is_active && p.role !== "DEVELOPER" && (p.role === "SUPER_ADMIN" || managing.has(p.id)));
}

const PERSON = "id, full_name, email, role, team, job_title, is_active, manager_id";

/** Company-wide reporting managers for pickers. RLS returns rows to super admins only. */
export async function listCompanyManagers(): Promise<ManagerOption[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("profiles").select(PERSON);
  if (error) throw loadError("Failed to load reporting managers", error);
  return companyManagers(data ?? [])
    .map((p) => ({ userId: p.id, name: `${displayName({ full_name: p.full_name, email: p.email })} · ${p.job_title?.trim() || ROLE_LABELS[p.role]}` }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

export type AdministrativeAccount = { userId: string; name: string; email: string | null; role: UserRole; isActive: boolean };

/** Super Admin and Developer accounts: kept out of every employee list, managed from Settings. */
export async function listAdministrativeAccounts(): Promise<AdministrativeAccount[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("profiles").select("id, full_name, email, role, is_active").in("role", ["SUPER_ADMIN", "DEVELOPER"]).order("full_name");
  if (error) throw loadError("Failed to load administrative accounts", error);
  return (data ?? []).map((p) => ({ userId: p.id, name: displayName({ full_name: p.full_name, email: p.email }), email: p.email, role: p.role, isActive: p.is_active }));
}

/**
 * What /hr/employees/[id] needs for the Employment and Account sections (super
 * admins; RLS lets them read every profile and membership). Null when the
 * profile is not visible.
 */
export async function getEmployeeAdmin(userId: string): Promise<{
  member: EmployeeMember;
  managers: ManagerOption[];
  departments: string[];
  workspaces: (WorkspaceOption & { member: boolean })[];
  /** A workspace the employee belongs to, for the invite / reset actions. */
  memberWorkspaceId: string | null;
} | null> {
  const supabase = await createClient();
  const [profileRes, peopleRes, membershipRes, workspaces, statuses] = await Promise.all([
    supabase.from("profiles").select("id, full_name, email, role, team, job_title, manager_id, is_active").eq("id", userId).maybeSingle(),
    supabase.from("profiles").select(PERSON),
    supabase.from("workspace_members").select("workspace_id").eq("user_id", userId),
    getMyWorkspaces(),
    getAccountStatuses([userId]),
  ]);
  if (profileRes.error) throw loadError("Failed to load the employee", profileRes.error);
  if (peopleRes.error) throw loadError("Failed to load employees", peopleRes.error);
  if (membershipRes.error) throw loadError("Failed to load workspace access", membershipRes.error);
  const p = profileRes.data;
  if (!p) return null;

  const memberOf = new Set(membershipRes.data.map((m) => m.workspace_id));
  const people = peopleRes.data;
  // Same lists as /team: managers are active Admins, Operational Managers, Super Admins and current reporting managers; departments are the presets plus those in use.
  const eligible = new Set(companyManagers(people).map((m) => m.id));
  const managers = people
    .filter((m) => eligible.has(m.id) || (m.is_active && (m.role === "ADMIN" || m.role === "OPERATIONAL_MANAGER")))
    .map((m) => ({ userId: m.id, name: displayName({ full_name: m.full_name, email: m.email }) }))
    .sort((a, b) => a.name.localeCompare(b.name));
  const used = people.map((m) => m.team?.trim()).filter((t): t is string => Boolean(t));
  const departments = [...new Set([...TEAM_OPTIONS, ...used])].sort((a, b) => a.localeCompare(b));

  return {
    member: {
      userId: p.id,
      name: displayName({ full_name: p.full_name, email: p.email }),
      fullName: p.full_name,
      email: p.email,
      role: p.role,
      isActive: p.is_active,
      jobTitle: p.job_title,
      managerId: p.manager_id,
      team: p.team,
      pendingInvite: Boolean(statuses.get(userId)?.pendingInvite),
    },
    managers,
    departments,
    workspaces: workspaces.map((w) => ({ id: w.id, name: w.name, member: memberOf.has(w.id) })),
    memberWorkspaceId: workspaces.find((w) => memberOf.has(w.id))?.id ?? null,
  };
}
