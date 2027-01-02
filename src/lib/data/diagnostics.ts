import "server-only";

import { createClient } from "@/lib/supabase/server";

import { loadError } from "./errors";

export type Diagnostics = {
  migration: string | null;
  database_bytes: number;
  connections: number;
  max_connections: number;
  tables: { name: string; rows: number; bytes: number }[];
  checks: Record<string, number>;
};

/** Technical state of the database (081; developers and super admins). */
export async function getDiagnostics(): Promise<Diagnostics> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("system_diagnostics");
  if (error) throw loadError("Failed to load system diagnostics", error);
  return data as unknown as Diagnostics;
}

export async function listAppErrors() {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("app_error_log")
    .select("id, route, kind, code, message, digest, occurrences, last_seen_at")
    .order("last_seen_at", { ascending: false })
    .limit(50);
  if (error) throw loadError("Failed to load the error log", error);
  return data;
}

/** Open bug reports. The reporter is not shown: developers cannot read profiles. */
export async function listOpenBugs() {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("bug_reports")
    .select("id, title, description, steps, page, status, created_at")
    .in("status", ["OPEN", "IN_PROGRESS"])
    .order("created_at", { ascending: false })
    .limit(50);
  if (error) throw loadError("Failed to load bug reports", error);
  return data;
}
