import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  PRIORITIES,
  PRIORITY_LABELS,
  PRIORITY_TARGET_HOURS,
  addDaysISO,
  isOverdue,
  isPriority,
  isTaskStatus,
  isWorkingDay,
  nextWorkingDay,
  priorityTarget,
  startOfDayInTimeZone,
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

describe("startOfDayInTimeZone", () => {
  it("returns the UTC instant for IST midnight, not a naive UTC-midnight read of the date string", () => {
    // Dec 2 00:00 IST is Dec 1 18:30 UTC (IST = UTC+5:30, no DST) -- not
    // "2026-12-02T00:00:00Z", which would be Dec 2, 5:30 AM IST instead.
    assert.equal(startOfDayInTimeZone("2026-12-02")!.toISOString(), "2026-12-01T18:30:00.000Z");
  });

  it("is consistent year-round (IST has no DST)", () => {
    assert.equal(startOfDayInTimeZone("2027-06-15")!.toISOString(), "2027-06-14T18:30:00.000Z");
  });

  it("accepts another IANA timezone explicitly", () => {
    assert.equal(startOfDayInTimeZone("2026-12-02", "UTC")!.toISOString(), "2026-12-02T00:00:00.000Z");
  });

  it("returns null for an invalid date string", () => {
    assert.equal(startOfDayInTimeZone("not-a-date"), null);
  });
});

describe("priorityTarget (SLA clock from the scheduled start date, IST)", () => {
  // Callers anchor on the start of the scheduled start date in the business
  // timezone (IST), not "now" and not a naive UTC midnight -- see
  // priorityTargetAnchor in src/lib/data/tasks.ts and startOfDayInTimeZone.

  it("adds each priority's target hours to the anchor, for all four priorities", () => {
    assert.equal(PRIORITY_TARGET_HOURS.URGENT, 2);
    assert.equal(PRIORITY_TARGET_HOURS.HIGH, 6);
    assert.equal(PRIORITY_TARGET_HOURS.MEDIUM, 48);
    assert.equal(PRIORITY_TARGET_HOURS.LOW, 120);

    // December 2, 00:00 IST + each priority's hours, read back in IST:
    //   URGENT  -> Dec 2, 2:00 AM IST
    //   HIGH    -> Dec 2, 6:00 AM IST
    //   MEDIUM  -> Dec 4, 12:00 AM IST (+2 days)
    //   LOW     -> Dec 7, 12:00 AM IST (+5 days)
    const anchor = startOfDayInTimeZone("2026-12-02")!;
    assert.equal(priorityTarget(anchor, "URGENT")!.toISOString(), "2026-12-01T20:30:00.000Z");
    assert.equal(priorityTarget(anchor, "HIGH")!.toISOString(), "2026-12-02T00:30:00.000Z");
    assert.equal(priorityTarget(anchor, "MEDIUM")!.toISOString(), "2026-12-03T18:30:00.000Z");
    assert.equal(priorityTarget(anchor, "LOW")!.toISOString(), "2026-12-06T18:30:00.000Z");

    // Same instants, confirmed in India's own wall-clock time.
    const ist = (d: Date) => d.toLocaleString("en-US", { timeZone: "Asia/Kolkata", hour12: true, hour: "numeric", minute: "2-digit", month: "short", day: "numeric" });
    assert.equal(ist(priorityTarget(anchor, "URGENT")!), "Dec 2, 2:00 AM");
    assert.equal(ist(priorityTarget(anchor, "HIGH")!), "Dec 2, 6:00 AM");
  });

  it("works for a start date far in the future, not just today", () => {
    const anchor = startOfDayInTimeZone("2027-06-15")!;
    assert.equal(priorityTarget(anchor, "URGENT")!.toISOString(), "2027-06-14T20:30:00.000Z");
    assert.equal(priorityTarget(anchor, "LOW")!.toISOString(), "2027-06-19T18:30:00.000Z");
  });

  it("recalculates when the anchor date changes", () => {
    const before = priorityTarget(startOfDayInTimeZone("2026-12-02"), "HIGH")!;
    const after = priorityTarget(startOfDayInTimeZone("2026-12-05"), "HIGH")!;
    assert.equal(after.getTime() - before.getTime(), 3 * 24 * 3_600_000);
  });

  it("recalculates when the priority changes for the same anchor", () => {
    const anchor = startOfDayInTimeZone("2026-12-02");
    const urgent = priorityTarget(anchor, "URGENT")!;
    const low = priorityTarget(anchor, "LOW")!;
    assert.ok(low.getTime() > urgent.getTime());
    assert.equal(low.getTime() - urgent.getTime(), (120 - 2) * 3_600_000);
  });

  it("returns null with no anchor at all (existing fallback: nothing to show)", () => {
    assert.equal(priorityTarget(null, "URGENT"), null);
    assert.equal(priorityTarget(undefined, "LOW"), null);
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
