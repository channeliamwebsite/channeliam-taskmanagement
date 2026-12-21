import "server-only";

import { summarizeDay } from "@/lib/attendance";
import { getWorkPolicy, listMyAttendance } from "@/lib/data/attendance";
import { getCheckInRequirement } from "@/lib/data/geofence";
import { listHolidays, listLeaveForUser } from "@/lib/data/hr";
import { getMyWorkspaces, type Workspace } from "@/lib/data/workspace";
import { BUSINESS_TIMEZONE, addDaysISO, todayISO } from "@/lib/domain";
import { approvedLeaveByDate, holidaysByDate } from "@/lib/hr/leave";
import { createClient } from "@/lib/supabase/server";
import { loadError } from "@/lib/data/errors";

/**
 * Today's check-in state for the homepage card: the same queries and the
 * same day summary as the Attendance page, limited to a short window (an
 * unclosed session from an earlier day is still found). No new rules.
 */
/**
 * Where the caller checks in. Attendance is recorded only in a workspace the
 * caller is a member of (071 refuses others), but managers may be viewing a
 * workspace they only oversee. Prefer the viewed workspace when it is one of
 * theirs, else their first department workspace, else any of theirs.
 */
export async function getCheckInWorkspace(userId: string, viewed: Workspace): Promise<Workspace | null> {
  const supabase = await createClient();
  const [{ data, error }, workspaces] = await Promise.all([
    supabase.from("workspace_members").select("workspace_id").eq("user_id", userId),
    getMyWorkspaces(),
  ]);
  if (error) throw loadError("workspace memberships", error);
  const mine = new Set((data ?? []).map((m) => m.workspace_id));
  if (mine.has(viewed.id)) return viewed;
  const member = workspaces.filter((w) => mine.has(w.id));
  return member.find((w) => !w.isPersonal) ?? member[0] ?? null;
}

export async function loadTodayAttendance(userId: string, viewed: Workspace) {
  const workspace = await getCheckInWorkspace(userId, viewed);
  if (!workspace) return null;
  const timeZone = workspace.timezone || BUSINESS_TIMEZONE;
  const now = new Date();
  const today = todayISO(now, timeZone);
  const from = addDaysISO(today, -31);
  const [sessions, workspaces, policy, leave, holidays, requirement] = await Promise.all([
    listMyAttendance(userId, from, today),
    getMyWorkspaces(),
    getWorkPolicy(),
    listLeaveForUser(userId, today, today),
    listHolidays(today, today),
    getCheckInRequirement(workspace.id),
  ]);
  const context = { leave: approvedLeaveByDate(leave), holidays: holidaysByDate(holidays), weeklyOffDays: policy.weeklyOffDays };
  const todays = summarizeDay(today, sessions, today, now, policy, context);
  const open = sessions.find((s) => !s.checkOutAt) ?? null;
  const openWorkspaceName = open ? (workspaces.find((w) => w.id === open.workspaceId)?.name ?? null) : null;
  return { workspace, timeZone, today, now, policy, requirement, todaySessions: todays.sessions, open, openWorkspaceName };
}
