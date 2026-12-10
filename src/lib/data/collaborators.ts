import "server-only";

import { createClient } from "@/lib/supabase/server";
import { displayName } from "@/lib/domain";
import { loadError } from "./errors";

export type Collaborator = { userId: string; name: string; email: string | null; grantedAt: string };

/**
 * People from other workspaces with access to one project (030). RLS: super
 * admins, Operational Managers (065), admins of the project's workspace and
 * the person themselves.
 */
export async function listProjectCollaborators(projectId: string): Promise<Collaborator[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("project_collaborators")
    .select("user_id, granted_at")
    .eq("project_id", projectId)
    .order("granted_at");
  if (error) throw loadError("Failed to load project access", error);
  // Profiles are read separately (not embedded): the embed depends on PostgREST's
  // relationship cache, which failed with PGRST200 after the database move.
  // RLS applies as before; a profile the caller cannot see stays null.
  const userIds = [...new Set(data.map((c) => c.user_id))];
  const profiles = new Map<string, { full_name: string | null; email: string | null }>();
  if (userIds.length > 0) {
    const { data: rows, error: profileError } = await supabase.from("profiles").select("id, full_name, email").in("id", userIds);
    if (profileError) throw loadError("Failed to load project access", profileError);
    for (const p of rows) profiles.set(p.id, { full_name: p.full_name, email: p.email });
  }
  return data.map((c) => {
    const profile = profiles.get(c.user_id);
    return {
      userId: c.user_id,
      name: displayName({ full_name: profile?.full_name ?? null, email: profile?.email ?? null }),
      email: profile?.email ?? null,
      grantedAt: c.granted_at,
    };
  });
}

/** Active employees the caller can see (Operational Managers: department members, 048), for granting access (065). */
export async function listActiveEmployees(): Promise<{ userId: string; name: string }[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("profiles").select("id, full_name, email").eq("is_active", true).order("full_name");
  if (error) throw loadError("Failed to load employees", error);
  return data.map((p) => ({ userId: p.id, name: displayName({ full_name: p.full_name, email: p.email }) }));
}

/** Projects the caller collaborates on (030), with each project's workspace id. */
export async function listMyCollaborationProjectIds(userId: string): Promise<string[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("project_collaborators").select("project_id").eq("user_id", userId);
  if (error) throw loadError("Failed to load project access", error);
  return data.map((r) => r.project_id);
}
