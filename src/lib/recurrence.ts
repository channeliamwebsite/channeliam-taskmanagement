// Recurrence rules for the task form and the schedules list: labels, and the
// next date a schedule falls on. Pure (unit-tested). The database generator
// (migration 077) creates the tasks; nextOccurrence mirrors its rules.

import { addDaysISO, formatDate, weekdayOf, type RecurrenceType } from "./domain.ts";

export type RecurrenceRule = {
  recurrenceType: RecurrenceType;
  /** ISO day-of-week, 1=Monday..7=Sunday (WEEKLY / CUSTOM_WEEKDAYS). */
  daysOfWeek: number[] | null;
  /** 1-31 (MONTHLY). A month without that date uses its last day. */
  dayOfMonth: number | null;
  startDate: string;
};

export const WEEKDAYS: readonly { value: number; short: string; long: string }[] = [
  { value: 1, short: "Mon", long: "Monday" },
  { value: 2, short: "Tue", long: "Tuesday" },
  { value: 3, short: "Wed", long: "Wednesday" },
  { value: 4, short: "Thu", long: "Thursday" },
  { value: 5, short: "Fri", long: "Friday" },
  { value: 6, short: "Sat", long: "Saturday" },
  { value: 7, short: "Sun", long: "Sunday" },
];

/** ISO day-of-week (1=Monday..7=Sunday) of a YYYY-MM-DD date. */
export function isoWeekday(iso: string): number {
  return weekdayOf(iso) || 7;
}

export function ordinal(n: number): string {
  const suffix = n % 100 >= 11 && n % 100 <= 13 ? "th" : (["th", "st", "nd", "rd"][n % 10] ?? "th");
  return `${n}${suffix}`;
}

/** The day a "day 1-31 of each month" schedule falls on in the month of `iso`. */
function monthlyDay(iso: string, dayOfMonth: number): number {
  const [y, m] = iso.split("-").map(Number);
  return Math.min(dayOfMonth, new Date(Date.UTC(y!, m!, 0)).getUTCDate());
}

export function occursOn(rule: RecurrenceRule, iso: string): boolean {
  if (iso < rule.startDate) return false;
  switch (rule.recurrenceType) {
    case "ONE_TIME":
      return iso === rule.startDate;
    case "DAILY":
      return true;
    case "WEEKDAYS":
      return isoWeekday(iso) <= 5;
    case "MONTHLY":
      return rule.dayOfMonth !== null && Number(iso.slice(8, 10)) === monthlyDay(iso, rule.dayOfMonth);
    default:
      return (rule.daysOfWeek ?? []).includes(isoWeekday(iso));
  }
}

/** First occurrence on or after `today` (and the start date); null when there is none. */
export function nextOccurrence(rule: RecurrenceRule, today: string): string | null {
  let day = rule.startDate > today ? rule.startDate : today;
  // Every repeating rule comes round within 31 days.
  for (let i = 0; i <= 31; i++) {
    if (occursOn(rule, day)) return day;
    day = addDaysISO(day, 1);
  }
  return null;
}

/** "Every day", "Every Monday", "Every Mon, Wed", "Monthly on the 29th". */
export function describeRecurrence(rule: Pick<RecurrenceRule, "recurrenceType" | "daysOfWeek" | "dayOfMonth">): string {
  switch (rule.recurrenceType) {
    case "ONE_TIME":
      return "Once";
    case "DAILY":
      return "Every day";
    case "WEEKDAYS":
      return "Every weekday (Mon–Fri)";
    case "MONTHLY":
      return `Monthly on the ${ordinal(rule.dayOfMonth ?? 1)}`;
    default: {
      const days = WEEKDAYS.filter((d) => rule.daysOfWeek?.includes(d.value));
      return `Every ${days.length === 1 ? days[0]!.long : days.map((d) => d.short).join(", ")}`;
    }
  }
}

/** Confirmation after saving, so a task that starts later is not looked for today. */
export function recurrenceSavedMessage(rule: RecurrenceRule, today: string): string {
  const next = nextOccurrence(rule, today);
  return `${describeRecurrence(rule)}. First task: ${next === today ? "today" : formatDate(next)}`;
}
