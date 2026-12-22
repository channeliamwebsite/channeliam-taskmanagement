import assert from "node:assert/strict";
import { test } from "node:test";

import { bearerMatches, isGoneStatus, isPushType, pushPayload, validSubscription } from "./push.ts";

const secret = "s".repeat(40);

test("push: only task, hand-off, deadline and completion notices are pushed", () => {
  for (const t of ["TASK_ASSIGNED", "TASK_STATUS_CHANGED", "TASK_COMPLETED", "TASK_DUE_SOON", "TASK_OVERDUE"]) assert.ok(isPushType(t), t);
  for (const t of ["TASK_COMMENT", "MENTION", "SYSTEM", "LEAVE_DECIDED", "MEETING_SCHEDULED", "TASK_UNASSIGNED"]) assert.ok(!isPushType(t), t);
});

test("push: a click opens the exact workflow item or task", () => {
  const base = { id: "n1", type: "TASK_COMPLETED", title: "Workflow completed", message: "Done", taskId: "t1" };
  assert.equal(pushPayload(base, true).url, "/workflow/t1");
  assert.equal(pushPayload(base, false).url, "/tasks/t1");
  assert.equal(pushPayload({ ...base, taskId: null }).url, "/my-day");
  assert.equal(pushPayload(base).tag, "n-n1", "tag = notification id, so duplicates replace");
});

test("push: text is clipped and a missing message is empty", () => {
  const p = pushPayload({ id: "n", type: "TASK_ASSIGNED", title: "x".repeat(300), message: null, taskId: null });
  assert.equal(p.title.length, 120);
  assert.equal(p.body, "");
});

test("push: webhook secret is compared exactly and needs 32+ characters", () => {
  assert.ok(bearerMatches(`Bearer ${secret}`, secret));
  assert.ok(!bearerMatches(`Bearer ${secret}x`, secret));
  assert.ok(!bearerMatches(secret, secret));
  assert.ok(!bearerMatches(null, secret));
  assert.ok(!bearerMatches("Bearer short", "short"), "short secrets are refused");
  assert.ok(!bearerMatches("Bearer ", undefined));
});

test("push: 404 and 410 mean the subscription is gone", () => {
  assert.ok(isGoneStatus(404) && isGoneStatus(410));
  assert.ok(!isGoneStatus(429) && !isGoneStatus(500) && !isGoneStatus(undefined));
});

test("push: only HTTPS subscriptions with keys are accepted", () => {
  const ok = { endpoint: "https://fcm.googleapis.com/fcm/send/abc", keys: { p256dh: "k", auth: "a" } };
  assert.ok(validSubscription(ok));
  assert.ok(!validSubscription({ ...ok, endpoint: "http://x.test" }));
  assert.ok(!validSubscription({ ...ok, keys: { p256dh: "", auth: "a" } }));
  assert.ok(!validSubscription({ endpoint: ok.endpoint }));
  assert.ok(!validSubscription(null));
});
