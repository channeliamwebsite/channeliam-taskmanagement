import assert from "node:assert/strict";
import { describe, it, test } from "node:test";

import { DESTINATIONS, DESTINATION_LABELS, canCompleteDirectly, changesRequested, formatDuration, isDestination, itemPhases, pipelineStage, stageMetrics, sumMetrics, publicationState } from "./workflow.ts";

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

// The staging scenario (scripts/staging/workflow-scenario.sql) with its known
// timeline, end to end through the same functions the Turnaround page uses.
test("known News and Creative timelines: request-to-publishing, phases, waiting, approval, revisions", () => {
  const ist = (day: number, hhmm: string) => new Date(`2026-12-0${day}T${hhmm}:00+05:30`).toISOString();
  const h = (rows: [string | null, string, string][]) =>
    rows.map(([fromStatus, toStatus, changedAt]) => ({ fromStatus, toStatus, changedAt }) as Parameters<typeof stageMetrics>[0]["history"][number]);
  const M = 60_000;

  // NEWS, received 2 Dec 10:00
  const write = stageMetrics({
    createdAt: ist(2, "10:00"), assignedAt: ist(2, "10:30"), completedAt: ist(2, "14:00"),
    history: h([[null, "TODO", ist(2, "10:00")], ["TODO", "IN_PROGRESS", ist(2, "11:00")], ["IN_PROGRESS", "IN_REVIEW", ist(2, "13:00")], ["IN_REVIEW", "COMPLETED", ist(2, "14:00")]]),
    timeEntries: [{ startedAt: ist(2, "11:00"), endedAt: ist(2, "12:30"), durationMinutes: 90 }],
  });
  const creative = stageMetrics({
    createdAt: ist(2, "10:00"), assignedAt: ist(2, "10:00"), completedAt: ist(2, "14:30"),
    history: h([[null, "TODO", ist(2, "10:00")], ["TODO", "IN_PROGRESS", ist(2, "12:00")], ["IN_PROGRESS", "IN_REVIEW", ist(2, "14:00")], ["IN_REVIEW", "COMPLETED", ist(2, "14:30")]]),
  });
  const pub = (created: string, done: string) =>
    stageMetrics({ createdAt: created, assignedAt: created, completedAt: done, history: h([[null, "TODO", created], ["TODO", "COMPLETED", done]]) });
  const web = pub(ist(2, "14:30"), ist(2, "15:00"));
  const ig = pub(ist(2, "14:30"), ist(2, "16:00"));
  assert.deepEqual([write.waitingMs, write.productionMs, write.approvalMs, write.revisions, write.activeMs], [30 * M, 120 * M, 60 * M, 0, 90 * M]);
  assert.deepEqual([creative.waitingMs, creative.productionMs, creative.approvalMs], [120 * M, 120 * M, 30 * M]);
  assert.deepEqual([web.waitingMs, ig.waitingMs], [30 * M, 90 * M]);
  const news = itemPhases({
    createdAt: ist(2, "10:00"), completedAt: ist(2, "16:30"), productionDoneAt: ist(2, "14:30"),
    publishedAts: [ist(2, "15:00"), ist(2, "16:00")], verifiedAts: [ist(2, "15:30"), ist(2, "16:30")],
  });
  assert.deepEqual(news, { productionMs: 270 * M, publishingMs: 90 * M, verificationMs: 30 * M, totalMs: 390 * M });
  assert.equal(news.productionMs + news.publishingMs, 6 * 60 * M, "request -> last post live = 6h");
  assert.equal(write.approvalMs + creative.approvalMs, 90 * M, "approval delay 1h 30m");

  // CREATIVE, requested 3 Dec 10:00, one revision
  const design = stageMetrics({
    createdAt: ist(3, "10:00"), assignedAt: ist(3, "11:00"), completedAt: ist(3, "18:00"),
    history: h([[null, "TODO", ist(3, "10:00")], ["TODO", "IN_PROGRESS", ist(3, "11:30")], ["IN_PROGRESS", "IN_REVIEW", ist(3, "14:30")],
      ["IN_REVIEW", "IN_PROGRESS", ist(3, "15:30")], ["IN_PROGRESS", "IN_REVIEW", ist(3, "17:30")], ["IN_REVIEW", "COMPLETED", ist(3, "18:00")]]),
  });
  assert.deepEqual([design.waitingMs, design.productionMs, design.revisionMs, design.approvalMs, design.revisions], [30 * M, 180 * M, 120 * M, 90 * M, 1]);
  const cre = itemPhases({
    createdAt: ist(3, "10:00"), completedAt: ist(3, "19:30"), productionDoneAt: ist(3, "18:00"),
    publishedAts: [ist(3, "19:00"), ist(3, "18:45")], verifiedAts: [ist(3, "19:30"), ist(3, "19:15")],
  });
  assert.deepEqual(cre, { productionMs: 480 * M, publishingMs: 60 * M, verificationMs: 30 * M, totalMs: 570 * M });
  assert.equal(cre.productionMs + cre.publishingMs, 9 * 60 * M, "request -> last post live = 9h");

  // Employee / department sums (what the Turnaround tables aggregate)
  const fb = pub(ist(3, "18:00"), ist(3, "18:45"));
  const ig2 = pub(ist(3, "18:00"), ist(3, "19:00"));
  const individual = sumMetrics([write, web, design, fb]);
  assert.deepEqual([individual.waitingMs, individual.productionMs, individual.revisionMs, individual.approvalMs, individual.revisions, individual.count],
    [135 * M, 300 * M, 120 * M, 150 * M, 1, 4]);
  const staff2 = sumMetrics([creative, ig, ig2]);
  assert.deepEqual([staff2.waitingMs, staff2.productionMs, staff2.approvalMs], [270 * M, 120 * M, 30 * M]);
  const newsDept = sumMetrics([write, creative, web, ig]);
  assert.deepEqual([newsDept.waitingMs / newsDept.count, newsDept.productionMs / newsDept.count], [67.5 * M, 60 * M]);
  assert.equal(formatDuration(news.totalMs), "6h 30m");
  assert.equal(formatDuration(cre.totalMs), "9h 30m");
});

test("canCompleteDirectly: a stage's owner or a managing Admin/OM completes it; ordinary tasks unchanged (067)", () => {
  for (const role of ["INDIVIDUAL", "ADMIN", "OPERATIONAL_MANAGER", "SUPER_ADMIN"]) {
    assert.equal(canCompleteDirectly(null, role, false), true, `${role}: ordinary task`);
    assert.equal(canCompleteDirectly("PUBLISHING", role, true, true), false, `${role}: publishing completes via Mark published`);
  }
  for (const kind of ["WRITING", "CREATIVE", "REVIEW", "OTHER"] as const) {
    assert.equal(canCompleteDirectly(kind, "INDIVIDUAL", false, true), true, `owner completes own ${kind}`);
    assert.equal(canCompleteDirectly(kind, "INDIVIDUAL", true, false), false, `Individual cannot complete someone else's ${kind}`);
    assert.equal(canCompleteDirectly(kind, "INDIVIDUAL", false), false, `ownership defaults to false (${kind})`);
    assert.equal(canCompleteDirectly(kind, "SUPER_ADMIN", true, true), false, `Super Admin is read-only (${kind})`);
    assert.equal(canCompleteDirectly(kind, "ADMIN", true), true, `managing Admin completes ${kind}`);
    assert.equal(canCompleteDirectly(kind, "ADMIN", false), false, `non-managing, non-owner Admin does not complete ${kind}`);
    assert.equal(canCompleteDirectly(kind, "ADMIN", false, true), true, `Admin owning the stage completes ${kind}`);
    assert.equal(canCompleteDirectly(kind, "OPERATIONAL_MANAGER", true), true, `Operational Manager completes ${kind}`);
  }
});

test("publishing destinations: YouTube, LinkedIn and X added, existing ones kept (068)", () => {
  assert.deepEqual([...DESTINATIONS], ["WEBSITE", "INSTAGRAM", "FACEBOOK", "YOUTUBE", "LINKEDIN", "TWITTER"]);
  assert.equal(DESTINATION_LABELS.YOUTUBE, "YouTube");
  assert.equal(DESTINATION_LABELS.LINKEDIN, "LinkedIn");
  assert.equal(DESTINATION_LABELS.TWITTER, "X (Twitter)");
  for (const d of ["WEBSITE", "INSTAGRAM", "FACEBOOK", "YOUTUBE", "LINKEDIN", "TWITTER"]) assert.ok(isDestination(d), d);
  assert.ok(!isDestination("TIKTOK"));
  assert.ok(!isDestination("youtube"));
});

describe("publicationState (pending, in progress, published)", () => {
  const p = { publishedAt: null, taskId: "t", taskStatus: "TODO" as const, scheduledAt: null };
  const now = Date.parse("2027-01-04T10:00:00Z");
  it("says plainly where a platform stands", () => {
    assert.equal(publicationState(p, now).label, "Pending");
    assert.equal(publicationState({ ...p, taskStatus: "IN_PROGRESS" }, now).label, "In progress");
    assert.equal(publicationState({ ...p, publishedAt: "2027-01-04T09:00:00Z", taskStatus: "COMPLETED" }, now).label, "Published");
  });
  it("explains a pending platform and never calls a published one late", () => {
    assert.equal(publicationState({ ...p, taskId: null, taskStatus: null }, now).note, "content not ready yet");
    assert.equal(publicationState({ ...p, scheduledAt: "2027-01-04T09:00:00Z" }, now).late, true);
    assert.equal(publicationState({ ...p, scheduledAt: "2027-01-04T09:00:00Z", publishedAt: "2027-01-04T09:30:00Z" }, now).late, false);
  });
});
