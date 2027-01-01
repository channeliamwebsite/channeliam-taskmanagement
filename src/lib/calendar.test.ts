import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { calendarDays, entriesByDay, shiftAnchor, type CalendarTask } from "./calendar.ts";

const task = (over: Partial<CalendarTask>): CalendarTask => ({
  id: "t", title: "T", status: "TODO", priority: null, scheduledDate: null, scheduledTime: null, dueDate: null, where: "", assignees: "", ...over,
});

describe("calendar days", () => {
  it("shows whole weeks from Monday, only as many as the month needs", () => {
    const jan = calendarDays("month", "2027-01-15"); // 1 Jan 2027 is a Friday
    assert.equal(jan[0], "2026-12-28");
    assert.equal(jan.at(-1), "2027-01-31");
    assert.equal(jan.length, 35);
    assert.equal(calendarDays("month", "2027-02-10").length, 28); // Mon 1 Feb – Sun 28 Feb
    assert.equal(calendarDays("month", "2027-05-10").length, 42); // Sat 1 May
  });
  it("starts a week on Monday, also from a Sunday", () => {
    assert.equal(calendarDays("week", "2027-01-03")[0], "2026-12-28");
    assert.deepEqual(calendarDays("day", "2027-01-01"), ["2027-01-01"]);
  });
  it("moves one period at a time without skipping short months or the year", () => {
    assert.equal(shiftAnchor("month", "2027-01-31", 1), "2027-02-01");
    assert.equal(shiftAnchor("month", "2027-01-31", -1), "2026-12-01");
    assert.equal(shiftAnchor("week", "2027-01-01", 1), "2027-01-04");
    assert.equal(shiftAnchor("day", "2026-12-31", 1), "2027-01-01");
  });
});

describe("calendar entries", () => {
  it("shows a task on its scheduled day and on its due day, once when they are the same", () => {
    const e = entriesByDay([task({ id: "a", scheduledDate: "2027-01-04", dueDate: "2027-01-06" }), task({ id: "b", scheduledDate: "2027-01-04", dueDate: "2027-01-04" })], "2027-01-01");
    assert.deepEqual(e["2027-01-04"].map((x) => [x.id, x.kind]), [["a", "scheduled"], ["b", "both"]]);
    assert.deepEqual(e["2027-01-06"].map((x) => [x.id, x.kind]), [["a", "due"]]);
  });
  it("leaves out tasks without any date and marks only open ones overdue", () => {
    const e = entriesByDay([task({}), task({ id: "late", dueDate: "2027-01-01" }), task({ id: "done", dueDate: "2027-01-01", status: "COMPLETED" })], "2027-01-02");
    assert.deepEqual(Object.keys(e), ["2027-01-01"]);
    assert.deepEqual(e["2027-01-01"].map((x) => [x.id, x.overdue]), [["late", true], ["done", false]]);
  });
  it("orders by time, then priority with no priority last", () => {
    const d = { scheduledDate: "2027-01-04" };
    const e = entriesByDay([task({ ...d, id: "none" }), task({ ...d, id: "low", priority: "LOW" }), task({ ...d, id: "nine", scheduledTime: "09:00:00" }), task({ ...d, id: "urgent", priority: "URGENT" })], "2027-01-01");
    assert.deepEqual(e["2027-01-04"].map((x) => x.id), ["nine", "urgent", "low", "none"]);
  });
});
