"use server";

import { refresh } from "@/lib/refresh-all";

import { parseCheckInLocation, parseCheckInResult, type CheckInRefusal, type CheckInResult } from "@/lib/hr/geofence";

import { dbError, fail, getActor, isUuid, ok, type ActionResult } from "./shared";

/**
 * Checks the caller in to a workspace they belong to, with what the device
 * reported about its location (071). The time, the local work date, the work
 * arrangement, WFH, the distance to the office and every other rule come from
 * public.attendance_check_in_with_location; the browser sends only the raw
 * reading (or why there is none), never an "inside the office" answer.
 */
export type CheckInOutcome =
  | { checkedIn: true; result: Extract<CheckInResult, { ok: true }> }
  /** Enforcement refused the location (072): nothing was created; the attempt is recorded. */
  | { checkedIn: false; refusal: CheckInRefusal };

export async function checkIn(workspaceId: string, location?: unknown): Promise<ActionResult<CheckInOutcome>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(workspaceId)) return fail("Invalid workspace.");
  const loc = parseCheckInLocation(location);

  const { data, error } = await actor.supabase.rpc("attendance_check_in_with_location", {
    p_workspace_id: workspaceId,
    p_latitude: loc && "latitude" in loc ? loc.latitude : null,
    p_longitude: loc && "longitude" in loc ? loc.longitude : null,
    p_accuracy_m: loc && "accuracyM" in loc ? loc.accuracyM : null,
    p_location_error: loc && "error" in loc ? loc.error : null,
  });
  if (error) return fail(dbError(error, "Could not check in. Please try again."));
  const result = parseCheckInResult(data);
  if (!result.ok) {
    // A refused attempt is already recorded by the database; refresh so the page shows its state.
    refresh();
    if (result.refusal) return ok({ checkedIn: false, refusal: result.refusal });
    return fail(result.message);
  }
  refresh();
  return ok({ checkedIn: true, result });
}

/** Starts a break in the caller's open session (database time; one break at a time). */
export async function startBreak(): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const { error } = await actor.supabase.rpc("attendance_start_break");
  if (error) return fail(dbError(error, "Could not start the break. Please try again."));
  refresh();
  return ok();
}

/** Ends the caller's running break at the database's current time. */
export async function endBreak(): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const { error } = await actor.supabase.rpc("attendance_end_break");
  if (error) return fail(dbError(error, "Could not end the break. Please try again."));
  refresh();
  return ok();
}

/** Closes the caller's open session at the database's current time (and any running break). */
export async function checkOut(): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;

  const { error } = await actor.supabase.rpc("attendance_check_out");
  if (error) return fail(dbError(error, "Could not check out. Please try again."));
  refresh();
  return ok();
}
