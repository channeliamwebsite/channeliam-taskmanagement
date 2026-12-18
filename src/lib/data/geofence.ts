import "server-only";

import { createClient } from "@/lib/supabase/server";
import { isWorkMode, type CheckInRequirement, type CompanyWfhDay, type EnforcementChange, type GeofencePolicy, type OfficeLocation, type WorkArrangement } from "@/lib/hr/geofence";

import { loadError } from "./errors";

// Geofencing settings (069/070). RLS decides what each caller sees: the policy
// and company WFH days are readable by every active employee; offices by
// super admins only; arrangements by the employee concerned and super admins.

/** Display names for profile ids (super admins read every profile; others get what RLS allows). */
async function profileNames(ids: (string | null)[]): Promise<Map<string, string>> {
  const unique = [...new Set(ids.filter((id): id is string => typeof id === "string"))];
  if (unique.length === 0) return new Map();
  const supabase = await createClient();
  const { data, error } = await supabase.from("profiles").select("id, full_name, email").in("id", unique);
  if (error) throw loadError("profile names", error);
  return new Map((data ?? []).map((p) => [p.id, p.full_name?.trim() || p.email || "Unknown"]));
}

/** The company geofence policy (one row); the 069 defaults if it cannot be read. */
export async function getGeofencePolicy(): Promise<GeofencePolicy> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("hr_geofence_policy")
    .select("enforcement_enabled, gps_accuracy_max_m, location_retention_days, enforcement_changed_at, enforcement_changed_by, enforcement_reason")
    .maybeSingle();
  if (error) throw loadError("geofence policy", error);
  const names = await profileNames([data?.enforcement_changed_by ?? null]);
  return {
    enforcementEnabled: data?.enforcement_enabled ?? false,
    gpsAccuracyMaxM: data?.gps_accuracy_max_m ?? 50,
    retentionDays: data?.location_retention_days ?? 90,
    enforcementChangedAt: data?.enforcement_changed_at ?? null,
    enforcementChangedBy: data?.enforcement_changed_by ? (names.get(data.enforcement_changed_by) ?? "Unknown") : null,
    enforcementReason: data?.enforcement_reason ?? null,
  };
}

/** The most recent enforcement changes, newest first (super admins only; empty for others). */
export async function listEnforcementChanges(limit = 20): Promise<EnforcementChange[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("hr_geofence_enforcement_changes")
    .select("id, enabled, reason, changed_at, changed_by, office_name, radius_m, accuracy_max_m")
    .order("changed_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(limit);
  if (error) throw loadError("geofence enforcement history", error);
  const names = await profileNames((data ?? []).map((c) => c.changed_by));
  return (data ?? []).map((c) => ({
    id: c.id,
    enabled: c.enabled,
    reason: c.reason,
    changedAt: c.changed_at,
    changedBy: c.changed_by ? (names.get(c.changed_by) ?? "Unknown") : null,
    officeName: c.office_name,
    radiusM: c.radius_m,
    accuracyMaxM: c.accuracy_max_m,
  }));
}

/** Every office, active first, then the most recently changed. */
export async function listOfficeLocations(): Promise<OfficeLocation[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("hr_office_locations")
    .select("id, name, latitude, longitude, radius_m, is_active, updated_at")
    .order("is_active", { ascending: false })
    .order("updated_at", { ascending: false });
  if (error) throw loadError("office locations", error);
  return (data ?? []).map((o) => ({
    id: o.id,
    name: o.name,
    latitude: Number(o.latitude),
    longitude: Number(o.longitude),
    radiusM: o.radius_m,
    isActive: o.is_active,
    updatedAt: o.updated_at,
  }));
}

/** One employee's arrangements, newest effective date first. */
export async function listWorkArrangements(userId: string): Promise<WorkArrangement[]> {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("hr_work_arrangements")
    .select("id, user_id, work_mode, effective_from, updated_at")
    .eq("user_id", userId)
    .order("effective_from", { ascending: false });
  if (error) throw loadError("work arrangements", error);
  return (data ?? []).map((a) => ({ id: a.id, userId: a.user_id, mode: a.work_mode, effectiveFrom: a.effective_from, updatedAt: a.updated_at }));
}

/** Company WFH days in [from, to]; cancelled ones only when asked. */
export async function listCompanyWfhDays(from: string, to: string, includeCancelled = false): Promise<CompanyWfhDay[]> {
  const supabase = await createClient();
  let query = supabase.from("hr_company_wfh_days").select("id, name, wfh_date, description, is_active").gte("wfh_date", from).lte("wfh_date", to).order("wfh_date");
  if (!includeCancelled) query = query.eq("is_active", true);
  const { data, error } = await query;
  if (error) throw loadError("company work-from-home days", error);
  return (data ?? []).map((d) => ({ id: d.id, name: d.name, date: d.wfh_date, description: d.description, isActive: d.is_active }));
}

/** A HYBRID employee's remote weekdays (0 = Sunday), sorted. */
export async function listHybridRemoteDays(userId: string): Promise<number[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("hr_hybrid_remote_days").select("weekday").eq("user_id", userId).order("weekday");
  if (error) throw loadError("hybrid schedule", error);
  return (data ?? []).map((d) => d.weekday);
}

/**
 * What the check-in screen should ask for today (071): whether a location is
 * needed and why not. The check-in itself decides again on the server.
 */
export async function getCheckInRequirement(workspaceId: string): Promise<CheckInRequirement> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("attendance_check_in_requirement", { p_workspace_id: workspaceId });
  if (error) throw loadError("check-in requirement", error);
  const r = (data && typeof data === "object" ? data : {}) as Record<string, unknown>;
  if (r.can_check_in !== true) return { canCheckIn: false, reason: "SUPER_ADMIN" };
  return {
    canCheckIn: true,
    workMode: isWorkMode(r.work_mode) ? r.work_mode : "OFFICE",
    // Ask for a location unless the server clearly said it is not needed.
    locationRequired: r.location_required !== false,
    bypass: typeof r.bypass === "string" ? r.bypass : null,
    enforced: r.enforced === true,
    accuracyMaxM: typeof r.accuracy_max_m === "number" ? r.accuracy_max_m : 50,
    officeConfigured: r.office_configured === true,
  };
}
