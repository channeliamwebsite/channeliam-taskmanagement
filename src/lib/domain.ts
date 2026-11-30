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

export const RECURRENCE_TYPES: readonly RecurrenceType[] = ["ONE_TIME", "DAILY", "WEEKDAYS", "WEEKLY", "CUSTOM_WEEKDAYS"];

export const RECURRENCE_TYPE_LABELS: Record<RecurrenceType, string> = {
  ONE_TIME: "One-time",
  DAILY: "Daily",
  WEEKDAYS: "Weekdays (Mon-Fri)",
  WEEKLY: "Weekly",
  CUSTOM_WEEKDAYS: "Custom weekdays",
};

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
  // Date-only strings are parsed as local dates to avoid timezone shifts.
  const [y, m, d] = date.slice(0, 10).split("-").map(Number);
  return new Date(y, m - 1, d).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" });
}

/** Timestamps (stored as timestamptz/UTC) shown in the business timezone (IST). */
export function formatDateTime(value: string | null | undefined, timeZone: string = BUSINESS_TIMEZONE) {
  if (!value) return "—";
  return new Date(value).toLocaleString("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
    timeZone,
  });
}

/**
 * The instant 00:00:00 of a YYYY-MM-DD date falls at in a given IANA
 * timezone, as a UTC Date. Needed because a date-only string has no time
 * component of its own: "December 2" only means a specific instant once you
 * pick which timezone's midnight it refers to (the business timezone, IST,
 * by default -- never the server's or the browser's local zone, and never a
 * naive UTC-midnight read of the string, which silently drifts by the
 * zone's offset).
 */
export function startOfDayInTimeZone(dateISO: string, timeZone: string = BUSINESS_TIMEZONE): Date | null {
  const naiveUtc = new Date(`${dateISO}T00:00:00Z`);
  if (Number.isNaN(naiveUtc.getTime())) return null;
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  }).formatToParts(naiveUtc);
  const get = (type: string) => Number(parts.find((p) => p.type === type)!.value);
  // The wall-clock time `naiveUtc` reads as in `timeZone` tells us that
  // zone's current offset from UTC; subtracting it from the naive instant
  // yields the true UTC instant for that date's midnight in `timeZone`.
  const asIfUtc = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"), get("second"));
  return new Date(naiveUtc.getTime() - (asIfUtc - naiveUtc.getTime()));
}

/** Priority response targets, measured from the task's scheduled start date (business timezone), falling back to assignment time. P1→P4 = URGENT→LOW. */
export const PRIORITY_TARGET_HOURS: Record<Priority, number> = { URGENT: 2, HIGH: 6, MEDIUM: 48, LOW: 120 };

/** Target completion time: the anchor instant + the priority's target hours. */
export function priorityTarget(anchor: string | Date | null | undefined, priority: Priority): Date | null {
  if (!anchor) return null;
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
