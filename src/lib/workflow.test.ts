import assert from "node:assert/strict";
import { test } from "node:test";

import { changesRequested, formatDuration, itemPhases, pipelineStage, stageMetrics } from "./workflow.ts";

const t = (min: number) => new Date(Date.UTC(2026, 11, 1, 9, 0) + min * 60_000).toISOString();

test("stageMetrics splits waiting, production, approval and revision time", () => {
  const m = stageMetrics({
    createdAt: t(0),
    assignedAt: t(0),
    completedAt: t(200),
    history: [
      { fromStatus: null, toStatus: "TODO", changedAt: t(0) },
      { fromStatus: "TODO", toStatus: "IN_PROGRESS", changedAt: t(30) }, // waited 30
      { fromStatus: "IN_PROGRESS", toStatus: "IN_REVIEW", changedAt: t(90) }, // produced 60
      { fromStatus: "IN_REVIEW", toStatus: "IN_PROGRESS", changedAt: t(120) }, // approval 30, revision starts
      { fromStatus: "IN_PROGRESS", toStatus: "IN_REVIEW", changedAt: t(150) }, // revision 30
      { fromStatus: "IN_REVIEW", toStatus: "COMPLETED", changedAt: t(200) }, // approval 50
    ],
    timeEntries: [{ startedAt: t(30), endedAt: t(80), durationMinutes: 50 }],
  });
  assert.equal(m.waitingMs, 30 * 60_000);
  assert.equal(m.productionMs, 60 * 60_000);
  assert.equal(m.revisionMs, 30 * 60_000);
  assert.equal(m.approvalMs, 80 * 60_000);
  assert.equal(m.revisions, 1);
  assert.equal(m.activeMs, 50 * 60_000);
  assert.equal(m.totalMs, 200 * 60_000);
  assert.equal(m.completed, true);
});

test("open stage measures up to now; waiting starts at assignment", () => {
  const m = stageMetrics({
    createdAt: t(0),
    assignedAt: t(10),
    completedAt: null,
    history: [{ fromStatus: null, toStatus: "TODO", changedAt: t(0) }],
    now: Date.parse(t(70)),
  });
  assert.equal(m.waitingMs, 60 * 60_000);
  assert.equal(m.totalMs, 70 * 60_000);
  assert.equal(m.completed, false);
});

test("pipelineStage follows production -> approval -> publishing -> verification", () => {
  const pub = (p: string | null, v: string | null) => ({ isRequired: true, taskId: "x", publishedAt: p, verifiedAt: v });
  assert.equal(pipelineStage("TODO", [{ stageKind: "WRITING", status: "TODO" }], []), "RECEIVED");
  assert.equal(pipelineStage("TODO", [{ stageKind: "WRITING", status: "IN_PROGRESS" }], []), "PRODUCTION");
  assert.equal(pipelineStage("TODO", [{ stageKind: "WRITING", status: "IN_REVIEW" }, { stageKind: "CREATIVE", status: "COMPLETED" }], []), "APPROVAL");
  assert.equal(pipelineStage("TODO", [{ stageKind: "WRITING", status: "COMPLETED" }], [pub(null, null)]), "PUBLISHING");
  assert.equal(pipelineStage("TODO", [{ stageKind: "WRITING", status: "COMPLETED" }], [pub(t(1), null)]), "VERIFICATION");
  assert.equal(pipelineStage("COMPLETED", [], []), "DONE");
});

test("changesRequested is true only while the last change was a send-back", () => {
  assert.equal(changesRequested([{ fromStatus: "IN_REVIEW", toStatus: "IN_PROGRESS", changedAt: t(5) }, { fromStatus: "TODO", toStatus: "IN_PROGRESS", changedAt: t(1) }]), true);
  assert.equal(changesRequested([{ fromStatus: "IN_REVIEW", toStatus: "IN_PROGRESS", changedAt: t(1) }, { fromStatus: "IN_PROGRESS", toStatus: "IN_REVIEW", changedAt: t(5) }]), false);
});

test("itemPhases and formatDuration", () => {
  const p = itemPhases({ createdAt: t(0), completedAt: t(300), productionDoneAt: t(100), publishedAts: [t(150), t(180)], verifiedAts: [t(200), t(290)] });
  assert.deepEqual(p, { productionMs: 100 * 60_000, publishingMs: 80 * 60_000, verificationMs: 110 * 60_000, totalMs: 300 * 60_000 });
  assert.equal(formatDuration(0), "—");
  assert.equal(formatDuration(45 * 60_000), "45m");
  assert.equal(formatDuration(200 * 60_000), "3h 20m");
  assert.equal(formatDuration(52 * 3600_000), "2d 4h");
});
