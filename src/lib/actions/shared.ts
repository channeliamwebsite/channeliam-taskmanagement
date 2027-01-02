import "server-only";

import type { PostgrestError } from "@supabase/supabase-js";

import { getCurrentProfile, getCurrentUser, type CurrentProfile } from "@/lib/auth/dal";
import { createClient } from "@/lib/supabase/server";

export type ActionResult<T = undefined> =
  | { ok: true; data: T }
  | { ok: false; error: string; /** "CONFLICT": changed by someone else since it was loaded. */ code?: "CONFLICT" };

export function ok<T>(data: T): ActionResult<T>;
export function ok(): ActionResult<undefined>;
export function ok<T>(data?: T) {
  return { ok: true as const, data };
}

export function fail(error: string): { ok: false; error: string } {
  return { ok: false, error };
}

/** Authenticated, active caller for a server action (actions are public endpoints). */
export async function getActor(): Promise<
  { ok: true; userId: string; profile: CurrentProfile; supabase: Awaited<ReturnType<typeof createClient>> } | { ok: false; error: string }
> {
  const user = await getCurrentUser();
  if (!user) return fail("Your session has expired. Please sign in again.");
  const profile = await getCurrentProfile();
  if (!profile || !profile.isActive) return fail("Your account is not active.");
  // Developers only look: no action in the app is theirs to run (081).
  if (profile.role === "DEVELOPER") return fail("Developer accounts are read-only.");
  return { ok: true, userId: user.id, profile, supabase: await createClient() };
}

// Messages raised by our own database triggers are safe and meaningful to show.
const SAFE_DB_MESSAGES = [
  "Task hierarchy cannot contain cycles",
  "Parent task must belong to the same project",
  "Assignee must be an active member",
  "Assignees without manage rights may only update status and progress",
  "Project owner must be an active member",
  "Only a super admin can change",
  "Super Admin and Developer accounts are not employees",
  "Developer accounts cannot be added to a workspace or project",
  "workspace and project access before making it a Developer",
  "Super admins cannot change their own role",
  "At least one active super admin must remain",
  "You can only add subtasks to tasks you manage",
  "A task cannot be moved to another project",
  "Task dependencies cannot contain cycles",
  "Reporting lines cannot contain cycles",
  "Client must belong to the same workspace",
  "Assign at least one person",
  "Project not found",
  "permission to assign this task",
  "permission to remove some assignees",
  "The default General project cannot be deleted",
  "You are already checked in",
  "Only a super admin can turn geofence enforcement",
  "Give a reason (at least 5 characters)",
  "Keep the reason to 500 characters",
  "Add an active office location before turning geofence enforcement on",
  "The office radius must be between 25 and 1000 metres before turning",
  "Geofence enforcement is on, so",
  "You are not checked in",
  "You have already checked out today",
  "Check in before starting a break",
  "You are already on a break",
  "You are not on a break",
  "There are no working days in these dates",
  "A leave application must stay within one calendar year",
  "You already have a pending or approved application",
  "Not enough Casual Leave",
  "Only a super admin can approve or reject leave",
  "You cannot approve or reject your own leave application",
  "This application has already been decided or cancelled",
  "Only a pending application can be cancelled",
  "Give a reason for the rejection",
  "These dates no longer contain working days",
  "Leave application not found",
  "The end date is before the start date",
  "Employee IDs cannot be changed",
  "Only a super admin can change identity details",
  "Only a super admin can view a full PAN",
  "Give a reason for viewing the full PAN",
  "No PAN is recorded for this employee",
  "You can only record attendance in a workspace you belong to",
  "Archive it instead of deleting it",
  "Cancel it instead of deleting it",
  "Deactivate it instead of deleting it",
  "Participants must be active members of the meeting's workspace",
  "still has open assignments in the project",
  "already a member of the project's workspace",
  "Only active employees can be given project access",
  // TaskManagement 2.0 workflow / publishing (063, 064)
  "A workflow stage cannot have subtasks",
  "A stage must belong to a workflow item",
  "A workflow item must be a top-level task",
  "Workflow items cannot be created in a personal workspace",
  "Complete or cancel every stage before completing this item",
  "Remove the stages before turning off the workflow",
  "can approve a stage",
  "Only the task's manager can change its workflow, stage or department",
  "Every required publication must be verified before this item is completed",
  "Record the actual publishing time before completing this publishing task",
  "The person who published cannot verify their own publication",
  "Only an Operational Manager or an Admin of this workspace can verify publishing",
  "Record the publishing before verifying it",
  "This publication is already verified",
  "This publication is not available or already",
  "Only the publisher or the item's manager can record publishing",
  "Only the item's manager can change the plan",
  "You don't have permission to hand over this item",
  "Choose News, Creative or Digital",
  "Super Admin is read-only",
  // Geofencing settings (069, 070)
  "Office name must be 2 to 120 characters",
  "Enter a valid latitude",
  "The radius must be between 25 and 1000 metres",
  "Office location not found",
  "Only a super admin can change work arrangements",
  "Choose Office, Remote or Hybrid",
  "Choose a valid effective date",
  "Super admins do not check in, so they have no work arrangement",
  "Only a super admin can manage company work-from-home dates",
  "That date is a public holiday, so no attendance is needed",
  "That date is a weekly off, so no attendance is needed",
  "There is already a company work-from-home day on that date",
  "Company work-from-home day not found",
  // GPS check-in (071)
  "Super Admin oversees attendance and does not check in",
  "Choose weekdays from Sunday to Saturday",
  // Verification attachments + work item delete guard (073)
  "Only the people working on this task can attach files",
  "Attach between 1 and 20 items",
  "Invalid image path",
  "Uploaded image not found",
  "Images must be JPG, PNG or WebP and at most 10 MB",
  "Descriptions are limited to 500 characters",
  "Links must be valid https:// URLs",
  "has work history and cannot be deleted",
];

/**
 * A refused change is rolled back, so it leaves no activity_logs entry (017).
 * Refusals by the last-super-admin guard (015) are written to the server log
 * instead, with ids only.
 */
export function logGuardRefusal(action: string, actorId: string, targetId: string, error: PostgrestError | null) {
  if (error?.message?.includes("At least one active super admin must remain")) {
    console.warn("[audit] refused", JSON.stringify({ action, actorId, targetId, reason: "last_active_super_admin" }));
  }
}

/** Maps a database error to a user-facing message without leaking SQL details. */
export function dbError(error: PostgrestError | null, fallback = "Something went wrong. Please try again.") {
  if (!error) return fallback;
  const safe = SAFE_DB_MESSAGES.find((m) => error.message?.includes(m));
  if (safe) return error.message;
  if (error.code === "42501") return "You don't have permission to do that.";
  if (error.code === "23505") return "That already exists.";
  if (error.code === "23503") return "A referenced record no longer exists.";
  if (error.code === "23514" || error.code === "22P02" || error.code === "22007") return "Some of the values are invalid.";
  console.error("Database error", error.code, error.message);
  return fallback;
}

export const NOT_PERMITTED = "You don't have permission to do that, or the item no longer exists.";

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const TIME_RE = /^([01]\d|2[0-3]):([0-5]\d)(:([0-5]\d))?$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_RE.test(value);
}

/** Empty -> null; invalid -> undefined (caller reports an error). */
export function parseDate(value: unknown): string | null | undefined {
  if (value === null || value === undefined || value === "") return null;
  if (typeof value !== "string" || !DATE_RE.test(value)) return undefined;
  const d = new Date(`${value}T00:00:00Z`);
  return Number.isNaN(d.getTime()) ? undefined : value;
}

/** "HH:MM" or "HH:MM:SS", 24-hour. Invalid -> undefined (caller reports an error); this one has no "empty means null" case -- callers that need time-of-day always require it. */
export function parseTime(value: unknown): string | undefined {
  if (typeof value !== "string" || !TIME_RE.test(value)) return undefined;
  return value.length === 5 ? `${value}:00` : value;
}

export function cleanText(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed ? trimmed.slice(0, max) : null;
}

/**
 * Shared by tasks.ts's createTask and recurring-schedules.ts's
 * createRecurringSchedule: one or more valid, deduplicated assignees, a
 * primary among them. Lives here (not in tasks.ts, a "use server" module)
 * because every export of a "use server" file must itself be an async
 * server action -- this one is a plain synchronous helper, never called
 * directly from the client.
 */
export function validateAssignees(ids: unknown, primary: unknown): ActionResult<{ ids: string[]; primary: string | null }> {
  const list = Array.isArray(ids) ? [...new Set(ids)] : [];
  if (!list.every(isUuid)) return fail("Invalid assignee.");
  if (list.length > 50) return fail("Too many assignees.");
  const primaryId = primary && isUuid(primary) && list.includes(primary) ? primary : (list[0] ?? null);
  return ok({ ids: list as string[], primary: primaryId });
}

/** Shared by tasks.ts and recurring-schedules.ts: the workspace's default "General" project, same rule createTask uses when no project is given. */
export async function resolveDefaultProjectId(
  supabase: Awaited<ReturnType<typeof createClient>>,
  workspaceId: string,
): Promise<ActionResult<{ id: string }>> {
  const { data: general, error } = await supabase.from("projects").select("id").eq("workspace_id", workspaceId).eq("is_default", true).maybeSingle();
  if (error) return fail(dbError(error));
  if (!general) return fail("This workspace has no General project yet. Ask a super admin.");
  return ok(general);
}
