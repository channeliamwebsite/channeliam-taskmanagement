// Pure calendar rules: which day a task appears on, and in which order.
// All dates are date-only strings (YYYY-MM-DD) in company time, never instants,
// so an entry cannot move to another day in a different browser timezone.

import { addDaysISO, isOverdue, priorityRank, weekdayOf, type Priority, type TaskStatus } from "./domain.ts";

export type CalendarView = "month" | "week" | "day";
export type CalendarTask = {
  id: string;
  title: string;
  status: TaskStatus;
  priority: Priority | null;
  scheduledDate: string | null;
  /** "HH:MM[:SS]" company time, recurring occurrences only. */
  scheduledTime: string | null;
  dueDate: string | null;
  where: string;
  assignees: string;
};
/** "both": scheduled and due on the same day, shown once. */
export type CalendarEntry = CalendarTask & { kind: "scheduled" | "due" | "both"; date: string; overdue: boolean };

/** Monday on or before the date. */
export function weekStart(date: string) {
  return addDaysISO(date, -((weekdayOf(date) + 6) % 7));
}

/** The days a view shows. A month has only the weeks it needs (4 to 6). */
export function calendarDays(view: CalendarView, anchor: string): string[] {
  if (view === "day") return [anchor];
  if (view === "week") return Array.from({ length: 7 }, (_, i) => addDaysISO(weekStart(anchor), i));
  const start = weekStart(`${anchor.slice(0, 7)}-01`);
  const days: string[] = [];
  for (let d = start; d <= start || d.slice(0, 7) === anchor.slice(0, 7) || days.length % 7 !== 0; d = addDaysISO(d, 1)) {
    days.push(d);
    if (days.length >= 42) break;
  }
  return days;
}

/** Previous / next period. Months step from the 1st, so 31 January never skips February. */
export function shiftAnchor(view: CalendarView, anchor: string, delta: 1 | -1) {
  if (view === "day") return addDaysISO(anchor, delta);
  if (view === "week") return addDaysISO(weekStart(anchor), 7 * delta);
  const [y, m] = anchor.split("-").map(Number);
  return new Date(Date.UTC(y!, m! - 1 + delta, 1)).toISOString().slice(0, 10);
}

/** Tasks grouped by day: open work first, then by time, priority and title. */
export function entriesByDay(tasks: CalendarTask[], today: string): Record<string, CalendarEntry[]> {
  const byDay: Record<string, CalendarEntry[]> = {};
  const add = (t: CalendarTask, kind: CalendarEntry["kind"], date: string) =>
    (byDay[date] ??= []).push({ ...t, kind, date, overdue: isOverdue(t.dueDate, t.status, today) });
  for (const t of tasks) {
    if (t.scheduledDate && t.scheduledDate === t.dueDate) add(t, "both", t.scheduledDate);
    else {
      if (t.scheduledDate) add(t, "scheduled", t.scheduledDate);
      if (t.dueDate) add(t, "due", t.dueDate);
    }
  }
  const closed = (e: CalendarEntry) => Number(e.status === "COMPLETED" || e.status === "CANCELLED");
  for (const list of Object.values(byDay))
    list.sort(
      (a, b) =>
        closed(a) - closed(b) ||
        (a.scheduledTime ?? "99").localeCompare(b.scheduledTime ?? "99") ||
        priorityRank(a.priority) - priorityRank(b.priority) ||
        a.title.localeCompare(b.title),
    );
  return byDay;
}
