"use server";

import { refresh } from "@/lib/refresh-all";
import { validateArrangementInput, validateEnforcementReason, validateOfficeInput, validateRemoteWeekdays, validateWfhDayInput, type ArrangementInput, type OfficeInput, type WfhDayInput } from "@/lib/hr/geofence";

import { dbError, fail, getActor, isUuid, ok, type ActionResult } from "./shared";

// Geofencing settings (069/070), super admins only. Every write goes through a
// SECURITY DEFINER RPC that checks the role again and audits the change; the
// tables themselves grant no direct writes. Only setGeofenceEnforcement
// (072) switches enforcement, and only when a super admin asks for it.

async function superAdmin() {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (actor.profile.role !== "SUPER_ADMIN") return fail("Only a super admin can change geofence settings.");
  return actor;
}

/** Adds an office (it replaces the active one) or edits one (id given). */
export async function saveOfficeLocation(input: Partial<Record<keyof OfficeInput, unknown>>, id?: string): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (id !== undefined && !isUuid(id)) return fail("Invalid office.");
  const parsed = validateOfficeInput(input);
  if (!parsed.ok) return fail(parsed.error);
  const v = parsed.value;
  const { error } = await actor.supabase.rpc("hr_save_office_location", {
    p_name: v.name,
    p_latitude: v.latitude,
    p_longitude: v.longitude,
    p_radius_m: v.radiusM,
    p_id: id,
  });
  if (error) return fail(dbError(error, "Could not save the office location."));
  refresh();
  return ok();
}

/** Activates (deactivating any other) or deactivates an office. */
export async function setOfficeLocationActive(id: string, active: boolean): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (!isUuid(id) || typeof active !== "boolean") return fail("Invalid office.");
  const { error } = await actor.supabase.rpc("hr_set_office_location_active", { p_id: id, p_active: active });
  if (error) return fail(dbError(error, "Could not change the office."));
  refresh();
  return ok();
}

/** Sets an employee's work arrangement from a date (same date again replaces it). */
export async function setWorkArrangement(userId: string, input: Partial<Record<keyof ArrangementInput, unknown>>): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (!isUuid(userId)) return fail("Invalid employee.");
  const parsed = validateArrangementInput(input);
  if (!parsed.ok) return fail(parsed.error);
  const { error } = await actor.supabase.rpc("hr_set_work_arrangement", {
    p_user_id: userId,
    p_work_mode: parsed.value.mode,
    p_effective_from: parsed.value.effectiveFrom,
  });
  if (error) return fail(dbError(error, "Could not save the work arrangement."));
  refresh();
  return ok();
}

/** Adds (no id) or edits a company-wide work-from-home day. */
export async function saveCompanyWfhDay(input: Partial<Record<keyof WfhDayInput, unknown>>, id?: string): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (id !== undefined && !isUuid(id)) return fail("Invalid day.");
  const parsed = validateWfhDayInput(input);
  if (!parsed.ok) return fail(parsed.error);
  const v = parsed.value;
  const { error } = await actor.supabase.rpc("hr_save_company_wfh_day", {
    p_name: v.name,
    p_date: v.date,
    p_description: v.description ?? undefined,
    p_id: id,
  });
  if (error) return fail(dbError(error, "Could not save the work-from-home day."));
  refresh();
  return ok();
}

/** Cancels a company-wide work-from-home day (kept in the history). */
export async function cancelCompanyWfhDay(id: string): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (!isUuid(id)) return fail("Invalid day.");
  const { error } = await actor.supabase.rpc("hr_cancel_company_wfh_day", { p_id: id });
  if (error) return fail(dbError(error, "Could not cancel the work-from-home day."));
  refresh();
  return ok();
}

/** Replaces a HYBRID employee's remote weekdays (0 = Sunday); other weekdays are office days. */
export async function setHybridRemoteDays(userId: string, weekdays: unknown): Promise<ActionResult> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  if (!isUuid(userId)) return fail("Invalid employee.");
  const parsed = validateRemoteWeekdays(weekdays);
  if (!parsed.ok) return fail(parsed.error);
  const { error } = await actor.supabase.rpc("hr_set_hybrid_remote_days", { p_user_id: userId, p_weekdays: parsed.value });
  if (error) return fail(dbError(error, "Could not save the hybrid schedule."));
  refresh();
  return ok();
}

/**
 * Turns geofence enforcement on (reason required) or off (reason optional:
 * the emergency switch). The database checks the role, the active office and
 * the reason again, and records the change in the enforcement history.
 */
export async function setGeofenceEnforcement(enabled: boolean, reason?: string): Promise<ActionResult<{ changed: boolean }>> {
  const actor = await superAdmin();
  if (!actor.ok) return actor;
  const parsed = validateEnforcementReason(enabled, reason);
  if (!parsed.ok) return fail(parsed.error);
  const { data, error } = await actor.supabase.rpc("hr_set_geofence_enforcement", {
    p_enabled: parsed.value.enabled,
    p_reason: parsed.value.reason ?? undefined,
  });
  if (error) return fail(dbError(error, enabled ? "Could not turn geofence enforcement on." : "Could not turn geofence enforcement off."));
  refresh();
  const changed = !!data && typeof data === "object" && (data as Record<string, unknown>).changed === true;
  return ok({ changed });
}
