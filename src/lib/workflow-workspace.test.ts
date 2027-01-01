import { describe, it } from "node:test";
import assert from "node:assert/strict";

import { WRITING_PREFIX, approvedSubmission, cleanWriting, decodeWriting, encodeWriting, workspacePhases, writingForClipboard, withRevisions } from "./workflow-workspace.ts";

describe("writing submissions", () => {
  it("round-trips through a comment", () => {
    const w = { headline: "Launch", caption: "Our new reel 🎉\n#launch", body: "" };
    const c = encodeWriting(w);
    assert.ok(c.startsWith(WRITING_PREFIX));
    assert.deepEqual(decodeWriting(c), w);
  });
  it("rejects empty and oversized writing", () => {
    assert.equal(cleanWriting({ headline: " ", caption: "", body: "" }).ok, false);
    assert.equal(cleanWriting({ caption: "x".repeat(2201) }).ok, false);
    assert.equal(cleanWriting(null).ok, false);
  });
  it("ignores ordinary and malformed comments", () => {
    assert.equal(decodeWriting("Looks good"), null);
    assert.equal(decodeWriting(WRITING_PREFIX + "{not json"), null);
    assert.equal(decodeWriting(WRITING_PREFIX + JSON.stringify({ caption: 5 })), null);
  });
  it("copies the caption, else headline and description", () => {
    assert.equal(writingForClipboard({ headline: "H", caption: "C", body: "B" }), "C");
    assert.equal(writingForClipboard({ headline: "H", caption: "", body: "B" }), "H\n\nB");
  });
});

describe("approvedSubmission", () => {
  const e = (type: string, at: string) => ({ type, at });
  it("is the submission before the latest approval", () => {
    const list = [e("APPROVED", "5"), e("SUBMITTED", "4"), e("CHANGES", "3"), e("SUBMITTED", "2")];
    assert.equal(approvedSubmission(list)?.at, "4");
  });
  it("hand-off: a stage sent back after completion has no final version until resubmitted", () => {
    const sentBack = [e("CHANGES", "3"), e("APPROVED", "2"), e("SUBMITTED", "1")];
    assert.equal(approvedSubmission(sentBack), null);
    assert.equal(approvedSubmission([e("APPROVED", "5"), e("SUBMITTED", "4"), ...sentBack])?.at, "4");
  });
  it("is null before approval or after a reopen", () => {
    assert.equal(approvedSubmission([e("SUBMITTED", "1")]), null);
    assert.equal(approvedSubmission([e("SUBMITTED", "3"), e("APPROVED", "2"), e("SUBMITTED", "1")]), null);
  });
});

describe("workspacePhases", () => {
  it("moves writing → creative → posting → completed", () => {
    const at = (writing: string[], creative: string[], pubs: { publishedAt: string | null; verifiedAt: string | null }[], completed = false) =>
      workspacePhases({ writing, creative, publications: pubs, completed }).map((p) => p.state).join(",");
    assert.equal(at(["IN_PROGRESS"], ["TODO"], []), "active,waiting,waiting,waiting");
    assert.equal(at(["COMPLETED"], ["IN_REVIEW"], []), "done,active,waiting,waiting");
    assert.equal(at(["COMPLETED"], ["COMPLETED"], [{ publishedAt: null, verifiedAt: null }]), "done,done,active,waiting");
    assert.equal(at(["COMPLETED"], ["COMPLETED"], [{ publishedAt: "x", verifiedAt: "y" }], true), "done,done,done,done");
    assert.equal(at(["COMPLETED"], ["COMPLETED"], [{ publishedAt: "x", verifiedAt: null }]), "done,done,done,waiting", "published is enough (075)");
  });
});

describe("withRevisions (editing after submitting)", () => {
  const w = (headline: string) => ({ headline, caption: "", body: "" });
  const approved = { type: "SUBMITTED", at: "1", attachments: ["a"], writing: w("first") };
  it("keeps the submission when nothing was edited", () => {
    assert.equal(withRevisions(approved, []), approved);
    assert.equal(withRevisions(null, [{ attachments: ["b"], writing: null }]), null);
  });
  it("uses the newest text and adds later files after the original ones", () => {
    const r = withRevisions(approved, [
      { attachments: ["c"], writing: null },
      { attachments: [], writing: w("third") },
      { attachments: ["b"], writing: w("second") },
    ])!;
    assert.equal(r.writing?.headline, "third");
    assert.deepEqual(r.attachments, ["a", "b", "c"]);
  });
});
