// Pure helpers for the recurring-task occurrence views (Step 2): which date
// range each "Today / Previous / Upcoming" filter covers, and the
// stat/employee-wise breakdown for the Admin/Operational Manager daily
// submission overview. Client-safe, no database access -- unit-tested.

import { addDaysISO, type TaskStatus } from "./domain.ts";

export type DailyTaskFilter = "today" | "previous" | "upcoming";

/** How far back "Previous" looks and how far ahead "Upcoming" looks, in days. */
const PREVIOUS_WINDOW_DAYS = 30;
const UPCOMING_WINDOW_DAYS = 14;

/**
 * The occurrence_date range a filter covers, relative to `today`. "Today"
 * never includes tomorrow's occurrences -- upcoming work is never part of
 * today's submission requirement.
 */
export function occurrenceDateRange(filter: DailyTaskFilter, today: string): { from: string; to: string } {
  if (filter === "today") return { from: today, to: today };
  if (filter === "previous") return { from: addDaysISO(today, -PREVIOUS_WINDOW_DAYS), to: addDaysISO(today, -1) };
  return { from: addDaysISO(today, 1), to: addDaysISO(today, UPCOMING_WINDOW_DAYS) };
}

export type OccurrenceLike = {
  id: string;
  status: TaskStatus;
  dueDate: string | null;
  assignees: { userId: string; fullName: string | null; email: string | null }[];
};

export type DailySubmissionStats = {
  total: number;
  /** Not yet submitted for review: TODO, IN_PROGRESS or BLOCKED. */
  pending: number;
  submittedForReview: number;
  awaitingVerification: number;
  verified: number;
  /** Open (not completed/cancelled) and past its due date. */
  overdue: number;
};

/** Company/workspace-wide counts for today's scheduled occurrences (Admin/OM daily overview). */
export function computeDailySubmissionStats(occurrences: OccurrenceLike[], today: string): DailySubmissionStats {
  const stats: DailySubmissionStats = { total: 0, pending: 0, submittedForReview: 0, awaitingVerification: 0, verified: 0, overdue: 0 };
  for (const o of occurrences) {
    if (o.status === "CANCELLED") continue;
    stats.total += 1;
    if (o.status === "COMPLETED") stats.verified += 1;
    else if (o.status === "IN_REVIEW") {
      stats.submittedForReview += 1;
      stats.awaitingVerification += 1;
    } else {
      stats.pending += 1;
    }
    if (o.status !== "COMPLETED" && o.dueDate && o.dueDate < today) stats.overdue += 1;
  }
  return stats;
}

export type EmployeeSubmissionRow = {
  userId: string;
  name: string;
  total: number;
  pending: number;
  submittedForReview: number;
  verified: number;
  overdue: number;
};

/** Per-employee breakdown of the same occurrences, sorted by name. */
export function groupSubmissionsByAssignee(occurrences: OccurrenceLike[], today: string): EmployeeSubmissionRow[] {
  const rows = new Map<string, EmployeeSubmissionRow>();
  for (const o of occurrences) {
    if (o.status === "CANCELLED") continue;
    for (const a of o.assignees) {
      const name = a.fullName || a.email || "Unknown user";
      const row = rows.get(a.userId) ?? { userId: a.userId, name, total: 0, pending: 0, submittedForReview: 0, verified: 0, overdue: 0 };
      row.total += 1;
      if (o.status === "COMPLETED") row.verified += 1;
      else if (o.status === "IN_REVIEW") row.submittedForReview += 1;
      else row.pending += 1;
      if (o.status !== "COMPLETED" && o.dueDate && o.dueDate < today) row.overdue += 1;
      rows.set(a.userId, row);
    }
  }
  return [...rows.values()].sort((a, b) => a.name.localeCompare(b.name));
}
