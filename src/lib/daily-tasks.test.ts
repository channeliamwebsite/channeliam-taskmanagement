import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  computeDailySubmissionStats,
  groupSubmissionsByAssignee,
  occurrenceDateRange,
  type OccurrenceLike,
} from "./daily-tasks.ts";

const TODAY = "2026-11-26";

const occ = (o: Partial<OccurrenceLike> & Pick<OccurrenceLike, "id" | "status">): OccurrenceLike => ({
  dueDate: null,
  assignees: [{ userId: "u1", fullName: "Asha", email: null }],
  ...o,
});

describe("occurrenceDateRange", () => {
  it("today is exactly today, never including tomorrow", () => {
    assert.deepEqual(occurrenceDateRange("today", TODAY), { from: TODAY, to: TODAY });
  });
  it("upcoming starts the day after today, so it is never part of today's requirement", () => {
    const r = occurrenceDateRange("upcoming", TODAY);
    assert.equal(r.from, "2026-11-27");
    assert.ok(r.from > TODAY);
  });
  it("previous ends the day before today, so it never includes today or the future", () => {
    const r = occurrenceDateRange("previous", TODAY);
    assert.equal(r.to, "2026-11-25");
    assert.ok(r.to < TODAY);
  });
});

describe("computeDailySubmissionStats", () => {
  it("buckets each status once: pending (TODO/IN_PROGRESS/BLOCKED), submitted, verified", () => {
    const stats = computeDailySubmissionStats(
      [
        occ({ id: "1", status: "TODO" }),
        occ({ id: "2", status: "IN_PROGRESS" }),
        occ({ id: "3", status: "BLOCKED" }),
        occ({ id: "4", status: "IN_REVIEW" }),
        occ({ id: "5", status: "COMPLETED" }),
      ],
      TODAY,
    );
    assert.equal(stats.total, 5);
    assert.equal(stats.pending, 3);
    assert.equal(stats.submittedForReview, 1);
    assert.equal(stats.awaitingVerification, 1);
    assert.equal(stats.verified, 1);
  });
  it("cancelled occurrences are not scheduled work and are excluded entirely", () => {
    const stats = computeDailySubmissionStats([occ({ id: "1", status: "TODO" }), occ({ id: "2", status: "CANCELLED" })], TODAY);
    assert.equal(stats.total, 1);
  });
  it("overdue: open and past due only -- a completed task due in the past is not overdue", () => {
    const stats = computeDailySubmissionStats(
      [
        occ({ id: "1", status: "TODO", dueDate: "2026-11-20" }),
        occ({ id: "2", status: "COMPLETED", dueDate: "2026-11-20" }),
        occ({ id: "3", status: "TODO", dueDate: "2026-11-27" }),
      ],
      TODAY,
    );
    assert.equal(stats.overdue, 1);
  });
});

describe("groupSubmissionsByAssignee", () => {
  it("one row per employee, sorted by name, counting a shared occurrence for every assignee", () => {
    const rows = groupSubmissionsByAssignee(
      [
        occ({ id: "1", status: "TODO", assignees: [{ userId: "u2", fullName: "Bala", email: null }] }),
        occ({ id: "2", status: "IN_REVIEW", assignees: [{ userId: "u1", fullName: "Asha", email: null }] }),
        occ({
          id: "3",
          status: "COMPLETED",
          assignees: [
            { userId: "u1", fullName: "Asha", email: null },
            { userId: "u2", fullName: "Bala", email: null },
          ],
        }),
      ],
      TODAY,
    );
    assert.deepEqual(
      rows.map((r) => r.name),
      ["Asha", "Bala"],
    );
    const asha = rows.find((r) => r.name === "Asha")!;
    assert.equal(asha.total, 2);
    assert.equal(asha.submittedForReview, 1);
    assert.equal(asha.verified, 1);
    const bala = rows.find((r) => r.name === "Bala")!;
    assert.equal(bala.total, 2);
    assert.equal(bala.pending, 1);
    assert.equal(bala.verified, 1);
  });
});
