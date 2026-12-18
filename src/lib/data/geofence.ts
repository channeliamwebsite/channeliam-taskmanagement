import "server-only";

import { createClient } from "@/lib/supabase/server";
import type { CompanyWfhDay, GeofencePolicy, OfficeLocation, WorkArrangement } from "@/lib/hr/geofence";

import { loadError } from "./errors";

// Geofencing settings (069/070). RLS decides what each caller sees: the policy
// and company WFH days are readable by every active employee; offices by
// super admins only; arrangements by the employee concerned and super admins.

/** The company geofence policy (one row); the 069 defaults if it cannot be read. */
export async function getGeofencePolicy(): Promise<GeofencePolicy> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("hr_geofence_policy").select("enforcement_enabled, gps_accuracy_max_m, location_retention_days").maybeSingle();
  if (error) throw loadError("geofence policy", error);
  return {
    enforcementEnabled: data?.enforcement_enabled ?? false,
    gpsAccuracyMaxM: data?.gps_accuracy_max_m ?? 50,
    retentionDays: data?.location_retention_days ?? 90,
  };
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
