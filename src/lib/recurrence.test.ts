import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { addDaysISO, type RecurrenceType } from "./domain.ts";
import { describeRecurrence, nextOccurrence, occursOn, ordinal, recurrenceSavedMessage, type RecurrenceRule } from "./recurrence.ts";

const rule = (recurrenceType: RecurrenceType, extra: Partial<RecurrenceRule> = {}): RecurrenceRule => ({
  recurrenceType,
  daysOfWeek: null,
  dayOfMonth: null,
  startDate: "2030-01-01",
  ...extra,
});

function datesIn(r: RecurrenceRule, from: string, to: string) {
  const out: string[] = [];
  for (let d = from; d <= to; d = addDaysISO(d, 1)) if (occursOn(r, d)) out.push(d);
  return out;
}

// The same dates as supabase/tests/database/recurring_tasks_my_day.test.sql.
describe("recurrence rules (mirror of migration 077)", () => {
  it("daily starts on the start date", () => {
    assert.deepEqual(datesIn(rule("DAILY", { startDate: "2030-07-01" }), "2030-06-29", "2030-07-03"), ["2030-07-01", "2030-07-02", "2030-07-03"]);
  });
  it("every Monday", () => {
    assert.deepEqual(datesIn(rule("WEEKLY", { daysOfWeek: [1] }), "2030-07-01", "2030-07-21"), ["2030-07-01", "2030-07-08", "2030-07-15"]);
  });
  it("several weekdays, Sunday included", () => {
    assert.deepEqual(datesIn(rule("WEEKLY", { daysOfWeek: [1, 3, 7], startDate: "2030-07-02" }), "2030-07-01", "2030-07-10"), [
      "2030-07-03",
      "2030-07-07",
      "2030-07-08",
      "2030-07-10",
    ]);
  });
  it("monthly on the 29th uses the last day of a shorter February", () => {
    assert.deepEqual(datesIn(rule("MONTHLY", { dayOfMonth: 29 }), "2030-01-01", "2030-04-30"), ["2030-01-29", "2030-02-28", "2030-03-29", "2030-04-29"]);
    assert.deepEqual(datesIn(rule("MONTHLY", { dayOfMonth: 29 }), "2032-02-01", "2032-02-29"), ["2032-02-29"]);
  });
  it("monthly on the 31st uses the 30th in 30-day months", () => {
    assert.deepEqual(datesIn(rule("MONTHLY", { dayOfMonth: 31 }), "2030-03-01", "2030-06-30"), ["2030-03-31", "2030-04-30", "2030-05-31", "2030-06-30"]);
  });
});

describe("nextOccurrence", () => {
  it("is today when today matches, otherwise the next matching day", () => {
    assert.equal(nextOccurrence(rule("WEEKLY", { daysOfWeek: [1] }), "2030-07-01"), "2030-07-01");
    assert.equal(nextOccurrence(rule("WEEKLY", { daysOfWeek: [1] }), "2030-07-02"), "2030-07-08");
  });
  it("never falls before the start date, and crosses months and years", () => {
    assert.equal(nextOccurrence(rule("DAILY", { startDate: "2030-07-10" }), "2030-07-01"), "2030-07-10");
    assert.equal(nextOccurrence(rule("MONTHLY", { dayOfMonth: 1 }), "2030-12-02"), "2031-01-01");
    assert.equal(nextOccurrence(rule("MONTHLY", { dayOfMonth: 31 }), "2030-02-01"), "2030-02-28");
  });
  it("is null for a one-time schedule already past", () => {
    assert.equal(nextOccurrence(rule("ONE_TIME"), "2030-07-01"), null);
  });
});

describe("wording", () => {
  it("describes each rule", () => {
    assert.equal(describeRecurrence(rule("DAILY")), "Every day");
    assert.equal(describeRecurrence(rule("WEEKLY", { daysOfWeek: [1] })), "Every Monday");
    assert.equal(describeRecurrence(rule("CUSTOM_WEEKDAYS", { daysOfWeek: [5, 1] })), "Every Mon, Fri");
    assert.equal(describeRecurrence(rule("MONTHLY", { dayOfMonth: 29 })), "Monthly on the 29th");
  });
  it("uses the right ordinal suffix", () => {
    assert.deepEqual([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 30, 31].map(ordinal), [
      "1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "23rd", "30th", "31st",
    ]);
  });
  it("tells when the first task comes", () => {
    assert.equal(recurrenceSavedMessage(rule("DAILY"), "2030-07-01"), "Every day. First task: today");
    assert.equal(recurrenceSavedMessage(rule("WEEKLY", { daysOfWeek: [1] }), "2030-07-02"), "Every Monday. First task: Jul 8, 2030");
  });
});
