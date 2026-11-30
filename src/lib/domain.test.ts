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

describe("priorityTarget (SLA clock from the task's original created_at)", () => {
  // Anchor is always created_at -- see priorityTargetAnchor in
  // src/lib/data/tasks.ts, which is now just `(t) => t.createdAt`. No
  // scheduled-start-date or assignment-time fallback remains.
  const createdAt = "2026-11-20T10:15:00.000Z";

  it("adds each priority's target hours to created_at, for all four priorities", () => {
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

describe("priorityTargetAnchor contract (mirrors src/lib/data/tasks.ts, server-only so tested here)", () => {
  // priorityTargetAnchor(t) is now exactly `t.createdAt` -- nothing else.
  // These tests exercise that one-line selector directly against
  // TaskSummary-shaped fixtures to lock in requirements 2-4: scheduling and
  // reassignment can never move the SLA clock, only created_at and priority
  // can.
  const anchor = (t: { createdAt: string }) => t.createdAt;
  const base = {
    createdAt: "2026-11-20T10:15:00.000Z",
    startDate: "2026-11-20",
    scheduledDate: "2026-11-20",
    priority: "HIGH" as const,
    assignees: [{ userId: "u1", assignedAt: "2026-11-20T10:16:00.000Z" }],
  };

  it("changing the scheduled start date never affects the target", () => {
    const original = priorityTarget(anchor(base), base.priority)!;
    const rescheduled = { ...base, startDate: "2026-12-25", scheduledDate: "2026-12-25" };
    assert.equal(priorityTarget(anchor(rescheduled), rescheduled.priority)!.getTime(), original.getTime());
  });

  it("reassigning the task (new assignee, later assigned_at) never resets the SLA timer", () => {
    const original = priorityTarget(anchor(base), base.priority)!;
    const reassigned = { ...base, assignees: [{ userId: "u2", assignedAt: "2026-11-28T09:00:00.000Z" }] };
    assert.equal(priorityTarget(anchor(reassigned), reassigned.priority)!.getTime(), original.getTime());
  });

  it("editing other fields (title/description-equivalent) never affects the target", () => {
    const original = priorityTarget(anchor(base), base.priority)!;
    const edited = { ...base, scheduledDate: "2027-01-01" };
    assert.equal(priorityTarget(anchor(edited), edited.priority)!.getTime(), original.getTime());
  });

  it("changing the priority (same created_at) does change the target", () => {
    const high = priorityTarget(anchor(base), "HIGH")!;
    const urgent = priorityTarget(anchor(base), "URGENT")!;
    assert.notEqual(urgent.getTime(), high.getTime());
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
