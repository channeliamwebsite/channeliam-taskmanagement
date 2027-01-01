import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  addDaysISO,
  dateOfInstant,
  formatClockTime,
  formatDateTime,
  fromDateTimeInput,
  isOverdue,
  isPriority,
  isTaskStatus,
  isWorkingDay,
  nextWorkingDay,
  PRIORITIES,
  PRIORITY_LABELS,
  PRIORITY_TARGET_HOURS,
  priorityRank,
  priorityTarget,
  slaStart,
  toDateTimeInput,
  todayISO,
  weekdayOf,
} from "./domain.ts";

describe("todayISO (timezone-aware)", () => {
  // 2026-10-11T20:00:00Z is 2026-10-12 01:30 in India but still the 11th in UTC / New York.
  const instant = new Date("2026-10-11T20:00:00Z");

  it("defaults to Asia/Kolkata", () => {
    assert.equal(todayISO(instant), "2026-10-12");
  });

  it("respects an explicit workspace timezone", () => {
    assert.equal(todayISO(instant, "UTC"), "2026-10-11");
    assert.equal(todayISO(instant, "America/New_York"), "2026-10-11");
  });

  it("falls back to India for an invalid timezone instead of throwing", () => {
    assert.equal(todayISO(instant, "Not/A_Zone"), "2026-10-12");
  });
});

describe("date arithmetic", () => {
  it("adds days across month and year boundaries", () => {
    assert.equal(addDaysISO("2026-10-31", 1), "2026-11-01");
    assert.equal(addDaysISO("2026-12-31", 1), "2027-01-01");
    assert.equal(addDaysISO("2026-03-01", -1), "2026-02-28");
  });

  it("computes weekdays and working days (Mon–Sat)", () => {
    assert.equal(weekdayOf("2026-10-12"), 1); // Monday
    assert.equal(isWorkingDay("2026-10-17"), true); // Saturday
    assert.equal(isWorkingDay("2026-10-18"), false); // Sunday
    assert.equal(nextWorkingDay("2026-10-18"), "2026-10-19");
    assert.equal(nextWorkingDay("2026-10-14"), "2026-10-14");
  });
});

describe("isOverdue", () => {
  it("flags only open tasks past their due date", () => {
    assert.equal(isOverdue("2026-10-11", "TODO", "2026-10-12"), true);
    assert.equal(isOverdue("2026-10-12", "TODO", "2026-10-12"), false);
    assert.equal(isOverdue("2026-10-11", "COMPLETED", "2026-10-12"), false);
    assert.equal(isOverdue("2026-10-11", "CANCELLED", "2026-10-12"), false);
    assert.equal(isOverdue(null, "TODO", "2026-10-12"), false);
  });
});

describe("priorityTarget (hours counted from the start instant, see slaStart)", () => {
  const createdAt = "2026-11-20T10:15:00.000Z";

  it("adds each priority's target hours to the start, for all four priorities", () => {
    assert.equal(PRIORITY_TARGET_HOURS.URGENT, 2);
    assert.equal(PRIORITY_TARGET_HOURS.HIGH, 6);
    assert.equal(PRIORITY_TARGET_HOURS.MEDIUM, 48);
    assert.equal(PRIORITY_TARGET_HOURS.LOW, 120);

    assert.equal(priorityTarget(createdAt, "URGENT")!.toISOString(), "2026-11-20T12:15:00.000Z");
    assert.equal(priorityTarget(createdAt, "HIGH")!.toISOString(), "2026-11-20T16:15:00.000Z");
    assert.equal(priorityTarget(createdAt, "MEDIUM")!.toISOString(), "2026-11-22T10:15:00.000Z");
    assert.equal(priorityTarget(createdAt, "LOW")!.toISOString(), "2026-11-25T10:15:00.000Z");
  });

  it("displays in IST regardless of the priority (timezone-aware display preserved)", () => {
    // created_at 10:15 UTC = 3:45 PM IST; +2h (URGENT) = 5:45 PM IST.
    const ist = (d: Date) => d.toLocaleString("en-US", { timeZone: "Asia/Kolkata", hour12: true, hour: "numeric", minute: "2-digit", month: "short", day: "numeric" });
    assert.equal(ist(new Date(createdAt)), "Nov 20, 3:45 PM");
    assert.equal(ist(priorityTarget(createdAt, "URGENT")!), "Nov 20, 5:45 PM");
  });

  it("works for a task created far in the future, not just today", () => {
    const future = "2027-06-15T08:00:00.000Z";
    assert.equal(priorityTarget(future, "URGENT")!.toISOString(), "2027-06-15T10:00:00.000Z");
    assert.equal(priorityTarget(future, "LOW")!.toISOString(), "2027-06-20T08:00:00.000Z");
  });

  it("recalculates when the priority changes for the same created_at", () => {
    const urgent = priorityTarget(createdAt, "URGENT")!;
    const low = priorityTarget(createdAt, "LOW")!;
    assert.ok(low.getTime() > urgent.getTime());
    assert.equal(low.getTime() - urgent.getTime(), (120 - 2) * 3_600_000);
  });

  it("two tasks created at different times get different targets for the same priority", () => {
    const earlier = priorityTarget("2026-11-20T10:15:00.000Z", "HIGH")!;
    const later = priorityTarget("2026-11-23T10:15:00.000Z", "HIGH")!;
    assert.equal(later.getTime() - earlier.getTime(), 3 * 24 * 3_600_000);
  });

  it("returns null with no anchor at all (a task that doesn't exist yet)", () => {
    assert.equal(priorityTarget(null, "URGENT"), null);
    assert.equal(priorityTarget(undefined, "LOW"), null);
  });
});

describe("slaStart (the priority clock starts on the scheduled day)", () => {
  const createdAt = "2026-12-20T10:15:00.000Z";
  const iso = (t: Parameters<typeof slaStart>[0]) => slaStart(t).toISOString();

  it("a task created in advance starts at 9:00 AM IST on its scheduled day, not at creation", () => {
    assert.equal(iso({ scheduledDate: "2027-01-04", createdAt }), "2027-01-04T03:30:00.000Z");
    assert.equal(priorityTarget(slaStart({ scheduledDate: "2027-01-04", createdAt }), "URGENT")!.toISOString(), "2027-01-04T05:30:00.000Z");
  });
  it("uses the task's own scheduled time when it has one", () => {
    assert.equal(iso({ scheduledDate: "2027-01-04", scheduledTime: "14:00:00", createdAt }), "2027-01-04T08:30:00.000Z");
  });
  it("a task added during or after its scheduled day starts when it was added", () => {
    assert.equal(iso({ scheduledDate: "2026-12-20", createdAt }), createdAt);
    assert.equal(iso({ scheduledDate: "2026-12-01", createdAt }), createdAt);
  });
  it("without a scheduled date it starts at creation", () => {
    assert.equal(iso({ scheduledDate: null, createdAt }), createdAt);
  });
  it("without a priority there is no target at all", () => {
    assert.equal(priorityTarget(slaStart({ scheduledDate: "2027-01-04", createdAt }), null), null);
  });
  it("sorts tasks without a priority after every priority", () => {
    assert.deepEqual([null, "LOW", "URGENT"].sort((a, b) => priorityRank(a as never) - priorityRank(b as never)), ["URGENT", "LOW", null]);
  });
});

describe("company time (IST) everywhere", () => {
  const now = new Date("2027-01-02T06:00:00Z");
  it("shows a 12-hour clock, and the year only when it is another year", () => {
    assert.equal(formatDateTime("2027-01-01T03:35:00Z", undefined, now).replace(/\u202f/g, " "), "Jan 1, 9:05 AM");
    assert.match(formatDateTime("2026-12-31T03:35:00Z", undefined, now), /2026/);
    assert.equal(formatClockTime("00:05"), "12:05 AM");
    assert.equal(formatClockTime("12:00:00"), "12:00 PM");
    assert.equal(formatClockTime("17:30"), "5:30 PM");
  });
  it("between midnight and 5:30 AM IST the day is already the new one, although UTC is still yesterday", () => {
    assert.equal(dateOfInstant("2026-12-31T18:30:00Z"), "2027-01-01");
    assert.equal(dateOfInstant("2026-12-31T18:29:59Z"), "2026-12-31");
  });
  it("a typed date and time means company time, whatever the browser's timezone, and comes back unchanged", () => {
    assert.equal(fromDateTimeInput("2027-01-01T09:00"), "2027-01-01T03:30:00.000Z");
    assert.equal(toDateTimeInput("2027-01-01T03:30:00.000Z"), "2027-01-01T09:00");
    assert.equal(toDateTimeInput(fromDateTimeInput("2027-01-01T00:15")), "2027-01-01T00:15");
    assert.equal(fromDateTimeInput(""), null);
    assert.equal(fromDateTimeInput("not a date"), null);
  });
});

describe("enums and labels", () => {
  it("orders priorities P1→P4 with business labels", () => {
    assert.deepEqual(
      PRIORITIES.map((p) => PRIORITY_LABELS[p]),
      ["P1 Critical", "P2 High", "P3 Normal", "P4 Low"],
    );
  });

  it("validates enum input coming from forms and URLs", () => {
    assert.equal(isPriority("URGENT"), true);
    assert.equal(isPriority("P1"), false);
    assert.equal(isTaskStatus("IN_REVIEW"), true);
    assert.equal(isTaskStatus("in_review"), false);
    assert.equal(isTaskStatus(undefined), false);
  });
});
