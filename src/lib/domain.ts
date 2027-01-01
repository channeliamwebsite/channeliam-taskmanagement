// Labels, ordering and styles for database enums. Client-safe.

import type { Database } from "@/types/database";

type Enums = Database["public"]["Enums"];
export type TaskStatus = Enums["task_status"];
export type Priority = Enums["priority_level"];
export type TaskType = Enums["task_type"];
export type ProjectStatus = Enums["project_status"];
export type RecurrenceType = Enums["recurrence_type"];
export type RecurringScheduleStatus = Enums["recurring_schedule_status"];

export const TASK_STATUSES: readonly TaskStatus[] = [
  "TODO",
  "IN_PROGRESS",
  "IN_REVIEW",
  "BLOCKED",
  "COMPLETED",
  "CANCELLED",
];

/** Kanban columns (cancelled tasks are listed, not boarded). */
export const BOARD_STATUSES: readonly TaskStatus[] = [
  "TODO",
  "IN_PROGRESS",
  "IN_REVIEW",
  "BLOCKED",
  "COMPLETED",
];

export const TASK_STATUS_LABELS: Record<TaskStatus, string> = {
  TODO: "To Do",
  IN_PROGRESS: "In Progress",
  IN_REVIEW: "In Review",
  BLOCKED: "Blocked",
  COMPLETED: "Completed",
  CANCELLED: "Cancelled",
};

export const TASK_STATUS_STYLES: Record<TaskStatus, string> = {
  TODO: "bg-slate-100 text-slate-700 ring-slate-200",
  IN_PROGRESS: "bg-blue-50 text-blue-700 ring-blue-200",
  IN_REVIEW: "bg-violet-50 text-violet-700 ring-violet-200",
  BLOCKED: "bg-red-50 text-red-700 ring-red-200",
  COMPLETED: "bg-emerald-50 text-emerald-700 ring-emerald-200",
  CANCELLED: "bg-zinc-100 text-zinc-500 ring-zinc-200",
};

export const TASK_STATUS_DOT: Record<TaskStatus, string> = {
  TODO: "bg-slate-400",
  IN_PROGRESS: "bg-blue-500",
  IN_REVIEW: "bg-violet-500",
  BLOCKED: "bg-red-500",
  COMPLETED: "bg-emerald-500",
  CANCELLED: "bg-zinc-400",
};

/** Ordered P1 (most urgent) to P4. Stored values are the existing enum. */
export const PRIORITIES: readonly Priority[] = ["URGENT", "HIGH", "MEDIUM", "LOW"];

export const PRIORITY_RANK: Record<Priority, number> = { URGENT: 1, HIGH: 2, MEDIUM: 3, LOW: 4 };

export const PRIORITY_LABELS: Record<Priority, string> = {
  URGENT: "P1 Critical",
  HIGH: "P2 High",
  MEDIUM: "P3 Normal",
  LOW: "P4 Low",
};

export const PRIORITY_STYLES: Record<Priority, string> = {
  LOW: "bg-zinc-50 text-zinc-600 ring-zinc-200",
  MEDIUM: "bg-amber-50 text-amber-700 ring-amber-200",
  HIGH: "bg-orange-50 text-orange-700 ring-orange-200",
  URGENT: "bg-red-50 text-red-700 ring-red-200",
};

export const TASK_TYPES: readonly TaskType[] = [
  "TASK",
  "BUG",
  "FEATURE",
  "CONTENT",
  "DESIGN",
  "DEVELOPMENT",
  "SEO",
  "MARKETING",
  "MEETING",
  "OTHER",
];

export const TASK_TYPE_LABELS: Record<TaskType, string> = {
  TASK: "Task",
  BUG: "Bug",
  FEATURE: "Feature",
  CONTENT: "Content",
  DESIGN: "Design",
  DEVELOPMENT: "Development",
  SEO: "SEO",
  MARKETING: "Marketing",
  MEETING: "Meeting",
  OTHER: "Other",
};

export const PROJECT_STATUSES: readonly ProjectStatus[] = [
  "PLANNING",
  "ACTIVE",
  "ON_HOLD",
  "COMPLETED",
  "ARCHIVED",
];

export const PROJECT_STATUS_LABELS: Record<ProjectStatus, string> = {
  PLANNING: "Planning",
  ACTIVE: "Active",
  ON_HOLD: "On Hold",
  COMPLETED: "Completed",
  ARCHIVED: "Archived",
};

export const PROJECT_STATUS_STYLES: Record<ProjectStatus, string> = {
  PLANNING: "bg-slate-100 text-slate-700 ring-slate-200",
  ACTIVE: "bg-blue-50 text-blue-700 ring-blue-200",
  ON_HOLD: "bg-amber-50 text-amber-700 ring-amber-200",
  COMPLETED: "bg-emerald-50 text-emerald-700 ring-emerald-200",
  ARCHIVED: "bg-zinc-100 text-zinc-500 ring-zinc-200",
};

export const RECURRENCE_TYPES: readonly RecurrenceType[] = ["ONE_TIME", "DAILY", "WEEKDAYS", "WEEKLY", "CUSTOM_WEEKDAYS", "MONTHLY"];

export const RECURRING_SCHEDULE_STATUSES: readonly RecurringScheduleStatus[] = ["ACTIVE", "PAUSED", "STOPPED"];

export const RECURRING_SCHEDULE_STATUS_LABELS: Record<RecurringScheduleStatus, string> = {
  ACTIVE: "Active",
  PAUSED: "Paused",
  STOPPED: "Stopped",
};

export function isTaskStatus(value: unknown): value is TaskStatus {
  return typeof value === "string" && (TASK_STATUSES as readonly string[]).includes(value);
}
export function isPriority(value: unknown): value is Priority {
  return typeof value === "string" && (PRIORITIES as readonly string[]).includes(value);
}
export function isTaskType(value: unknown): value is TaskType {
  return typeof value === "string" && (TASK_TYPES as readonly string[]).includes(value);
}
export function isProjectStatus(value: unknown): value is ProjectStatus {
  return typeof value === "string" && (PROJECT_STATUSES as readonly string[]).includes(value);
}
/** Sort position of an optional priority: P1 first, tasks without a priority last. */
export function priorityRank(priority: Priority | null | undefined) {
  return priority ? PRIORITY_RANK[priority] : 5;
}
export function isRecurrenceType(value: unknown): value is RecurrenceType {
  return typeof value === "string" && (RECURRENCE_TYPES as readonly string[]).includes(value);
}
export function isRecurringScheduleStatus(value: unknown): value is RecurringScheduleStatus {
  return typeof value === "string" && (RECURRING_SCHEDULE_STATUSES as readonly string[]).includes(value);
}

/** Business timezone: all "today", overdue and carry-forward logic uses it. */
export const BUSINESS_TIMEZONE = "Asia/Kolkata";

/** Working days (0 = Sunday … 6 = Saturday). Monday–Saturday by default. */
export const WORKING_DAYS: readonly number[] = [1, 2, 3, 4, 5, 6];

/** Date (YYYY-MM-DD) of an instant in a timezone (workspace timezone, default India). */
export function todayISO(date = new Date(), timeZone: string = BUSINESS_TIMEZONE) {
  let tz = timeZone;
  try {
    new Intl.DateTimeFormat("en-CA", { timeZone: tz });
  } catch {
    tz = BUSINESS_TIMEZONE;
  }
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: tz,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(date);
}

/** Adds calendar days to a YYYY-MM-DD date string. */
export function addDaysISO(iso: string, days: number) {
  const [y, m, d] = iso.split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + days));
  return dt.toISOString().slice(0, 10);
}

export function weekdayOf(iso: string) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay();
}

export function isWorkingDay(iso: string) {
  return WORKING_DAYS.includes(weekdayOf(iso));
}

/** The working day a date's unfinished work lands on (the date itself if it is a working day). */
export function nextWorkingDay(iso: string) {
  let day = iso;
  for (let i = 0; i < 7 && !isWorkingDay(day); i++) day = addDaysISO(day, 1);
  return day;
}

export function isOverdue(dueDate: string | null, status: TaskStatus, today = todayISO()) {
  return Boolean(dueDate) && dueDate! < today && status !== "COMPLETED" && status !== "CANCELLED";
}

export function formatDate(date: string | null | undefined) {
  if (!date) return "—";
  // Calendar dates have no timezone: built and printed in UTC, so they never shift.
  const [y, m, d] = date.slice(0, 10).split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric", timeZone: "UTC" });
}

/**
 * Timestamps (stored as timestamptz/UTC) shown in the business timezone (IST),
 * 12-hour: "Jan 4, 5:30 PM". The year is added when it is not the current one.
 */
export function formatDateTime(value: string | null | undefined, timeZone: string = BUSINESS_TIMEZONE, now: Date = new Date()) {
  if (!value) return "—";
  const at = new Date(value);
  if (Number.isNaN(at.getTime())) return "—";
  const sameYear = todayISO(at, timeZone).slice(0, 4) === todayISO(now, timeZone).slice(0, 4);
  return at.toLocaleString("en-US", {
    month: "short",
    day: "numeric",
    ...(sameYear ? {} : { year: "numeric" }),
    hour: "numeric",
    minute: "2-digit",
    timeZone,
  });
}

/** A timestamp's time of day in the business timezone, 12-hour: "5:30 PM". */
export function formatTimeOfDay(value: string | null | undefined, timeZone: string = BUSINESS_TIMEZONE) {
  if (!value) return "—";
  const at = new Date(value);
  return Number.isNaN(at.getTime()) ? "—" : at.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", timeZone });
}

/** A stored wall-clock time ("09:00" or "09:00:00") as "9:00 AM". No timezone conversion: it already is company time. */
export function formatClockTime(time: string | null | undefined) {
  const m = /^(\d{1,2}):(\d{2})/.exec(time ?? "");
  if (!m) return "—";
  const h = Number(m[1]);
  return `${h % 12 || 12}:${m[2]} ${h < 12 ? "AM" : "PM"}`;
}

/** The calendar day an instant falls on in the business timezone (never slice an ISO timestamp: that is the UTC day). */
export function dateOfInstant(value: string | Date, timeZone: string = BUSINESS_TIMEZONE) {
  return todayISO(new Date(value), timeZone);
}

/** Minutes the timezone is ahead of UTC at an instant. */
function zoneOffsetMinutes(at: Date, timeZone: string) {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat("en-US", {
      timeZone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
    }).formatToParts(at).map((p) => [p.type, Number(p.value)]),
  );
  const wall = Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute, parts.second);
  return Math.round((wall - Math.floor(at.getTime() / 1000) * 1000) / 60_000);
}

/**
 * The instant at which it is `time` on `date` in the company timezone. Used
 * for every date + time a person types, so the device's own timezone never
 * matters. Null when either part is not valid.
 */
export function companyInstant(date: string, time: string, timeZone: string = BUSINESS_TIMEZONE): Date | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}(:\d{2})?$/.test(time)) return null;
  const wall = Date.parse(`${date}T${time.length === 5 ? `${time}:00` : time}Z`);
  if (Number.isNaN(wall)) return null;
  // The offset is looked up at the resulting instant (twice covers a clock change in between).
  let at = wall - zoneOffsetMinutes(new Date(wall), timeZone) * 60_000;
  at = wall - zoneOffsetMinutes(new Date(at), timeZone) * 60_000;
  return new Date(at);
}

/** Value of <input type="datetime-local">, read as company time -> ISO instant (null when empty or invalid). */
export function fromDateTimeInput(value: string | null | undefined, timeZone: string = BUSINESS_TIMEZONE): string | null {
  const [date, time] = (value ?? "").split("T");
  return (date && time && companyInstant(date, time, timeZone)?.toISOString()) || null;
}

/** ISO instant -> value for <input type="datetime-local">, in company time. */
export function toDateTimeInput(iso: string | null | undefined, timeZone: string = BUSINESS_TIMEZONE): string {
  if (!iso) return "";
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return "";
  return new Date(at.getTime() + zoneOffsetMinutes(at, timeZone) * 60_000).toISOString().slice(0, 16);
}

/** Start of the working day: when a scheduled task without its own time becomes active. */
export const WORKDAY_START = "09:00";

/** Priority response targets, measured from when the task becomes active (see slaStart). P1→P4 = URGENT→LOW. */
export const PRIORITY_TARGET_HOURS: Record<Priority, number> = { URGENT: 2, HIGH: 6, MEDIUM: 48, LOW: 120 };

/**
 * When the priority clock starts: on the scheduled date (at the task's own
 * scheduled time, else the start of the working day), never when the task was
 * merely created in advance. A task added during its scheduled day, or after
 * it, starts when it was created. Without a scheduled date: creation.
 */
export function slaStart(
  t: { scheduledDate: string | null; scheduledTime?: string | null; createdAt: string | Date },
  timeZone: string = BUSINESS_TIMEZONE,
): Date {
  const created = new Date(t.createdAt);
  const scheduled = t.scheduledDate ? companyInstant(t.scheduledDate, t.scheduledTime ?? WORKDAY_START, timeZone) : null;
  return scheduled && scheduled > created ? scheduled : created;
}

/** Target completion time: the start instant + the priority's target hours; none without a priority. */
export function priorityTarget(anchor: string | Date | null | undefined, priority: Priority | null | undefined): Date | null {
  if (!anchor || !priority) return null;
  const start = new Date(anchor);
  if (Number.isNaN(start.getTime())) return null;
  return new Date(start.getTime() + PRIORITY_TARGET_HOURS[priority] * 3_600_000);
}

export function formatTargetHours(priority: Priority) {
  const h = PRIORITY_TARGET_HOURS[priority];
  return h >= 48 ? `${h / 24} days` : `${h} hours`;
}

export function displayName(profile: { full_name?: string | null; email?: string | null } | null | undefined) {
  return profile?.full_name?.trim() || profile?.email || "Unknown user";
}

export function initials(name: string) {
  return name
    .split(/[\s@.]+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((part) => part[0]!.toUpperCase())
    .join("");
}

/**
 * Channeliam operational areas ("departments"), stored in profiles.team and
 * meeting_links.team. Free text is still accepted for other teams.
 */
export const TEAM_OPTIONS: readonly string[] = ["News Desk", "Creatives", "Digital Marketing & Website"];

export const BUG_STATUSES = ["OPEN", "IN_PROGRESS", "RESOLVED", "CLOSED"] as const;
export type BugStatus = (typeof BUG_STATUSES)[number];
export const BUG_STATUS_LABELS: Record<BugStatus, string> = {
  OPEN: "Open",
  IN_PROGRESS: "In progress",
  RESOLVED: "Resolved",
  CLOSED: "Closed",
};
