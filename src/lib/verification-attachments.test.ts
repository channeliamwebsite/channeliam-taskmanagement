import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { cleanHttpsUrl, imagePath, imageProblem, isExpired, pathBelongsToTask, retentionHours, validateSubmission } from "./verification-attachments.ts";

const TASK = "11111111-1111-4111-8111-111111111111";
const OTHER = "22222222-2222-4222-8222-222222222222";

describe("imageProblem", () => {
  it("accepts JPG, PNG and WebP up to 10 MB", () => {
    for (const type of ["image/jpeg", "image/png", "image/webp"]) assert.equal(imageProblem({ type, size: 10 * 1024 * 1024 }), null);
  });
  it("rejects other types, empty and oversized files", () => {
    assert.match(imageProblem({ type: "text/html", size: 10 })!, /Only JPG/);
    assert.match(imageProblem({ type: "image/svg+xml", size: 10 })!, /Only JPG/);
    assert.match(imageProblem({ type: "image/png", size: 0 })!, /empty/);
    assert.match(imageProblem({ type: "image/png", size: 10 * 1024 * 1024 + 1 })!, /10 MB/);
  });
});

describe("cleanHttpsUrl", () => {
  it("accepts https only", () => {
    assert.equal(cleanHttpsUrl(" https://example.com/a?b=1 "), "https://example.com/a?b=1");
    assert.equal(cleanHttpsUrl("http://example.com"), null);
    assert.equal(cleanHttpsUrl("javascript:alert(1)"), null);
    assert.equal(cleanHttpsUrl("https://localhost"), null);
    assert.equal(cleanHttpsUrl("not a url"), null);
  });
});

describe("paths", () => {
  it("builds task-scoped paths and checks ownership by task", () => {
    const p = imagePath(TASK, "image/png");
    assert.ok(pathBelongsToTask(p, TASK));
    assert.ok(!pathBelongsToTask(p, OTHER));
    assert.ok(!pathBelongsToTask(`${TASK}/../${OTHER}/x.png`, TASK));
    assert.ok(!pathBelongsToTask(`${TASK}/${TASK}.html`, TASK));
  });
});

describe("validateSubmission", () => {
  it("allows an empty submission (attachments are optional)", () => {
    assert.deepEqual(validateSubmission(TASK, []), { ok: true, items: [] });
  });
  it("keeps valid images and links", () => {
    const r = validateSubmission(TASK, [
      { kind: "IMAGE", path: imagePath(TASK, "image/webp"), name: " poster.webp ", description: " final " },
      { kind: "LINK", url: "https://drive.example.com/x", name: "Drive" },
    ]);
    assert.ok(r.ok);
    assert.equal(r.items.length, 2);
    assert.equal(r.items[0].kind === "IMAGE" && r.items[0].name, "poster.webp");
    assert.equal(r.items[0].description, "final");
  });
  it("rejects images of another task, http links and too many items", () => {
    assert.equal(validateSubmission(TASK, [{ kind: "IMAGE", path: imagePath(OTHER, "image/png"), name: "x" }]).ok, false);
    assert.equal(validateSubmission(TASK, [{ kind: "LINK", url: "http://a.com" }]).ok, false);
    assert.equal(validateSubmission(TASK, Array.from({ length: 21 }, () => ({ kind: "LINK", url: "https://a.com" }))).ok, false);
  });
});

describe("retention and expiry", () => {
  it("defaults to 12 hours and bounds the setting", () => {
    assert.equal(retentionHours(undefined), 12);
    assert.equal(retentionHours("24"), 24);
    assert.equal(retentionHours("0"), 12);
    assert.equal(retentionHours("1000"), 12);
    assert.equal(retentionHours("abc"), 12);
  });
  it("treats an attachment as expired once past its expiry or cleaned", () => {
    const now = Date.parse("2026-12-22T10:00:00Z");
    assert.equal(isExpired({ expiresAt: "2026-12-22T10:00:01Z", expiredAt: null }, now), false);
    assert.equal(isExpired({ expiresAt: "2026-12-22T10:00:00Z", expiredAt: null }, now), true);
    assert.equal(isExpired({ expiresAt: "2026-12-23T10:00:00Z", expiredAt: "2026-12-22T09:00:00Z" }, now), true);
    assert.equal(isExpired({ expiresAt: null, expiredAt: null }, now), false);
  });
});

describe("videos and kept deliverables (074)", () => {
  it("accepts videos only where allowed, up to 50 MB", async () => {
    const { mediaProblem } = await import("./verification-attachments.ts");
    assert.equal(mediaProblem({ type: "video/mp4", size: 50 * 1024 * 1024 }, true), null);
    assert.match(mediaProblem({ type: "video/mp4", size: 50 * 1024 * 1024 + 1 }, true)!, /50 MB/);
    assert.match(mediaProblem({ type: "video/mp4", size: 10 }, false)!, /Only JPG/);
    assert.equal(mediaProblem({ type: "image/png", size: 10 }, true), null);
  });
  it("matches the kind to the file type", () => {
    const vid = `${TASK}/${OTHER}.mp4`;
    assert.equal(validateSubmission(TASK, [{ kind: "VIDEO", path: vid }]).ok, true);
    assert.equal(validateSubmission(TASK, [{ kind: "IMAGE", path: vid }]).ok, false);
    assert.equal(validateSubmission(TASK, [{ kind: "VIDEO", path: `${TASK}/${OTHER}.png` }]).ok, false);
    assert.equal(imagePath(TASK, "video/quicktime", OTHER), `${TASK}/${OTHER}.mov`);
  });
  it("never expires a kept ('infinity') deliverable", () => {
    assert.equal(isExpired({ expiresAt: "infinity", expiredAt: null }), false);
    assert.equal(isExpired({ expiresAt: "infinity", expiredAt: "2026-01-01" }), true);
  });
});
