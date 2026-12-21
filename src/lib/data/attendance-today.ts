import "server-only";

import { summarizeDay } from "@/lib/attendance";
import { getWorkPolicy, listMyAttendance } from "@/lib/data/attendance";
import { getCheckInRequirement } from "@/lib/data/geofence";
import { listHolidays, listLeaveForUser } from "@/lib/data/hr";
import { getMyWorkspaces, type Workspace } from "@/lib/data/workspace";
import { BUSINESS_TIMEZONE, addDaysISO, todayISO } from "@/lib/domain";
import { approvedLeaveByDate, holidaysByDate } from "@/lib/hr/leave";

/**
 * Today's check-in state for the homepage card: the same queries and the
 * same day summary as the Attendance page, limited to a short window (an
 * unclosed session from an earlier day is still found). No new rules.
 */
export async function loadTodayAttendance(userId: string, workspace: Workspace) {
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
  return { timeZone, today, now, policy, requirement, todaySessions: todays.sessions, open, openWorkspaceName };
}
